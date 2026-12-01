import Foundation
import ZIPFoundation

/// Creates OpenTune backup archives (`OpenTune-Backup-{date}.zip`).
///
/// This is the first use of ZIP creation in the repo — `Archive(url:accessMode: .create)`
/// is new code here; extraction already exists in `ZipAudioArchive` (audio-only)
/// and restore needs the manifest-aware extractor the Import slice owns.
///
/// Archive layout:
/// ```
/// manifest.json                  — BackupManifest (table of contents + playlist/settings payload)
/// settings.json                  — BackupSettingsSnapshot (same data as manifest.settings)
/// library.json                   — whole-library document from LibraryStore.exportBackup()
/// artwork/<sourcePlaylistId>.jpg — custom playlist artwork JPEGs
/// audio/<videoId>.<ext>          — Imported/ audio files, ONLY when the caller requests audio
/// ```
///
/// Streaming: entries are written incrementally to disk by ZIPFoundation —
/// the archive itself is never buffered in memory. In-memory `Data` entries
/// (manifest/settings/library) are already owned by the caller; file entries
/// (artwork/audio) stream from disk via `addEntry(with:fileURL:)`. JSON
/// entries use `.deflate`; artwork and audio are already compressed media
/// and are stored with `.none`.
///
/// Enforced creation limits (`Limits`): per-entry size cap, total payload
/// cap, entry-count cap, and a free-disk-space check (payload + headroom)
/// before anything is written. A failed write removes the partial archive.
///
/// Audio rule: only files from `Imported/` may be bundled. Downloaded
/// streamed audio is never included — it re-downloads by `videoId` on
/// import. The caller enforces the source; the writer cross-checks every
/// audio file against `manifest.audio` (archive path + byte size) and
/// refuses to write a file the manifest does not describe.
public enum BackupArchiveWriter {

    public static let manifestEntryPath = "manifest.json"
    public static let settingsEntryPath = "settings.json"
    public static let libraryEntryPath = "library.json"
    public static let artworkEntryDirectory = "artwork"
    public static let audioEntryDirectory = "audio"

    /// Creation limits. Defaults are generous for a metadata-only backup
    /// (JSON + artwork) while still bounding an audio-included export.
    public struct Limits: Sendable {
        /// Maximum number of entries in one archive.
        public var maxEntries: Int
        /// Maximum expanded size of a single entry.
        public var maxEntryBytes: Int64
        /// Maximum total expanded size of all entries.
        public var maxTotalBytes: Int64
        /// Free-space headroom required on top of the payload.
        public var requiredFreeBytesHeadroom: Int64

        public init(
            maxEntries: Int = 10_000,
            maxEntryBytes: Int64 = 512 * 1024 * 1024,
            maxTotalBytes: Int64 = 4 * 1024 * 1024 * 1024,
            requiredFreeBytesHeadroom: Int64 = 256 * 1024 * 1024
        ) {
            self.maxEntries = maxEntries
            self.maxEntryBytes = maxEntryBytes
            self.maxTotalBytes = maxTotalBytes
            self.requiredFreeBytesHeadroom = requiredFreeBytesHeadroom
        }

        public static let `default` = Limits()
    }

    /// A custom playlist artwork JPEG on disk.
    public struct ArtworkFile: Sendable {
        /// Archive path, e.g. `artwork/<sourcePlaylistId>.jpg`.
        public var archivePath: String
        public var fileURL: URL

        public init(archivePath: String, fileURL: URL) {
            self.archivePath = archivePath
            self.fileURL = fileURL
        }
    }

    /// An `Imported/` audio file on disk, bundled only when the caller
    /// requested audio. Must have a matching entry in `manifest.audio`.
    public struct AudioFile: Sendable {
        /// Archive path, e.g. `audio/<videoId>.mp3`.
        public var archivePath: String
        public var fileURL: URL
        public var videoId: String

        public init(archivePath: String, fileURL: URL, videoId: String) {
            self.archivePath = archivePath
            self.fileURL = fileURL
            self.videoId = videoId
        }
    }

    public struct Input: Sendable {
        public var manifest: BackupManifest
        /// Whole-library JSON from `LibraryStore.exportBackup()`, written
        /// verbatim as `library.json`.
        public var libraryData: Data
        public var artworkFiles: [ArtworkFile]
        /// Empty for a metadata-only backup.
        public var audioFiles: [AudioFile]

        public init(
            manifest: BackupManifest,
            libraryData: Data,
            artworkFiles: [ArtworkFile] = [],
            audioFiles: [AudioFile] = []
        ) {
            self.manifest = manifest
            self.libraryData = libraryData
            self.artworkFiles = artworkFiles
            self.audioFiles = audioFiles
        }
    }

    public enum BackupArchiveError: Error, Sendable {
        case invalidManifest(String)
        case destinationExists(URL)
        case archiveCreationFailed(URL, reason: String)
        case entryTooLarge(String, bytes: Int64)
        case totalTooLarge(Int64)
        case tooManyEntries(Int)
        case insufficientDiskSpace(required: Int64, available: Int64)
        case sourceFileMissing(URL)
        case audioNotDescribedInManifest(String)
        case audioSizeMismatch(String, manifestBytes: Int64, fileBytes: Int64)
        case unsafeEntryPath(String)
        case writeFailed(String, reason: String)
    }

    /// Archive file name for an export date.
    ///
    /// Exact format: `OpenTune-Backup-YYYY-MM-DD-HHmm.zip`, e.g.
    /// `OpenTune-Backup-2026-12-01-0851.zip`. The date is UTC
    /// (`en_US_POSIX`, Gregorian) so the name is stable regardless of the
    /// device locale; the time component (hour+minute) avoids collisions
    /// between two exports on the same day.
    public static func fileName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "OpenTune-Backup-\(formatter.string(from: date)).zip"
    }

    /// Writes the backup archive into `directory` and returns its URL.
    /// The destination file must not already exist.
    @discardableResult
    public static func write(
        _ input: Input,
        to directory: URL,
        fileName: String? = nil,
        limits: Limits = .default
    ) throws -> URL {
        do {
            try input.manifest.validated()
        } catch {
            throw BackupArchiveError.invalidManifest(String(describing: error))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData: Data
        let settingsData: Data
        do {
            manifestData = try encoder.encode(input.manifest)
            settingsData = try encoder.encode(input.manifest.settings)
        } catch {
            throw BackupArchiveError.invalidManifest("manifest encoding failed: \(error)")
        }

        // Resolve and measure every file entry before creating the archive,
        // so a cap violation fails before any bytes are written.
        var fileEntries: [(archivePath: String, fileURL: URL, byteSize: Int64, compression: CompressionMethod)] = []
        for artwork in input.artworkFiles {
            let size = try measuredSize(of: artwork.fileURL)
            try checkEntryPath(artwork.archivePath, expectedDirectory: artworkEntryDirectory)
            fileEntries.append((artwork.archivePath, artwork.fileURL, size, .none))
        }
        var manifestAudioByPath: [String: BackupAudioEntry] = [:]
        for entry in input.manifest.audio { manifestAudioByPath[entry.archivePath] = entry }
        for audio in input.audioFiles {
            let size = try measuredSize(of: audio.fileURL)
            try checkEntryPath(audio.archivePath, expectedDirectory: audioEntryDirectory)
            guard let described = manifestAudioByPath[audio.archivePath] else {
                throw BackupArchiveError.audioNotDescribedInManifest(audio.archivePath)
            }
            guard described.videoId == audio.videoId else {
                throw BackupArchiveError.audioNotDescribedInManifest(
                    "\(audio.archivePath) describes videoId \(described.videoId) but the file is for \(audio.videoId)")
            }
            guard described.byteSize == size else {
                throw BackupArchiveError.audioSizeMismatch(audio.archivePath, manifestBytes: described.byteSize, fileBytes: size)
            }
            fileEntries.append((audio.archivePath, audio.fileURL, size, .none))
        }

        let dataEntries: [(path: String, data: Data)] = [
            (manifestEntryPath, manifestData),
            (settingsEntryPath, settingsData),
            (libraryEntryPath, input.libraryData),
        ]
        let entryCount = dataEntries.count + fileEntries.count
        guard entryCount <= limits.maxEntries else {
            throw BackupArchiveError.tooManyEntries(entryCount)
        }
        for entry in dataEntries where Int64(entry.data.count) > limits.maxEntryBytes {
            throw BackupArchiveError.entryTooLarge(entry.path, bytes: Int64(entry.data.count))
        }
        for entry in fileEntries where entry.byteSize > limits.maxEntryBytes {
            throw BackupArchiveError.entryTooLarge(entry.archivePath, bytes: entry.byteSize)
        }
        let totalBytes = dataEntries.reduce(Int64(0)) { $0 + Int64($1.data.count) }
            + fileEntries.reduce(Int64(0)) { $0 + $1.byteSize }
        guard totalBytes <= limits.maxTotalBytes else {
            throw BackupArchiveError.totalTooLarge(totalBytes)
        }
        if let freeBytes = freeDiskSpaceBytes(at: directory) {
            let required = totalBytes + limits.requiredFreeBytesHeadroom
            guard freeBytes >= required else {
                throw BackupArchiveError.insufficientDiskSpace(required: required, available: freeBytes)
            }
        }

        let archiveName = fileName ?? self.fileName()
        let archiveURL = directory.appendingPathComponent(archiveName)
        guard !FileManager.default.fileExists(atPath: archiveURL.path) else {
            throw BackupArchiveError.destinationExists(archiveURL)
        }

        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .create)
        } catch {
            throw BackupArchiveError.archiveCreationFailed(archiveURL, reason: String(describing: error))
        }
        do {
            for entry in dataEntries {
                // Provider variant: ZIPFoundation 0.9.21 has no
                // addEntry(with:data:) convenience. The provider slices the
                // already-owned Data in chunks; the archive itself is never
                // buffered in memory.
                let data = entry.data
                try archive.addEntry(
                    with: entry.path,
                    type: .file,
                    uncompressedSize: Int64(data.count),
                    compressionMethod: .deflate
                ) { position, size in
                    let start = Int(position)
                    let end = min(start + size, data.count)
                    guard start < end else { return Data() }
                    return data.subdata(in: start..<end)
                }
            }
            for entry in fileEntries {
                try archive.addEntry(with: entry.archivePath, fileURL: entry.fileURL, compressionMethod: entry.compression)
            }
        } catch {
            // Never leave a partial archive behind for the importer to find.
            try? FileManager.default.removeItem(at: archiveURL)
            throw BackupArchiveError.writeFailed(archiveURL.lastPathComponent, reason: String(describing: error))
        }
        return archiveURL
    }

    // MARK: - Helpers

    private static func measuredSize(of fileURL: URL) throws -> Int64 {
        guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else {
            throw BackupArchiveError.sourceFileMissing(fileURL)
        }
        return Int64(size)
    }

    /// Entry paths are built by this engine, but the check stays explicit:
    /// a path must live directly under its expected directory, with no
    /// absolute prefix, `..` component or backslash.
    private static func checkEntryPath(_ path: String, expectedDirectory: String) throws {
        let isSafe = path.hasPrefix(expectedDirectory + "/")
            && !path.contains("..")
            && !path.contains("\\")
            && !path.hasPrefix("/")
            && path.dropFirst(expectedDirectory.count + 1).allSatisfy { $0 != "/" }
        guard isSafe else { throw BackupArchiveError.unsafeEntryPath(path) }
    }

    private static func freeDiskSpaceBytes(at directory: URL) -> Int64? {
        guard let values = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
              let free = values[.systemFreeSize] as? NSNumber
        else { return nil }
        return free.int64Value
    }
}
