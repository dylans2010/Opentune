import Foundation
import ZIPFoundation

/// The extracted form of a backup archive. Nested in
/// ``BackupArchiveReader``; this alias keeps call sites short.
public typealias ExtractedBackup = BackupArchiveReader.ExtractedBackup

/// Manifest-aware, secure extraction of an OpenTune backup ZIP.
///
/// Do NOT route a backup ZIP through ``ZipAudioArchive``: it is audio-only
/// and skips `manifest.json` / `settings.json` as unsupported. This reader
/// extracts exactly the backup layout — `manifest.json`, `settings.json`
/// (optional), `library.json`, `artwork/…` and `audio/…` — and nothing else.
///
/// It reuses ``ZipAudioArchive/Limits`` and its security rules verbatim:
/// - absolute paths, `..` components and NUL bytes are rejected;
/// - symlinks are never followed or extracted;
/// - at most `maxEntries` central-directory entries are inspected;
/// - per-entry expanded size, total expanded size and compression-ratio caps
///   (decompression-bomb defence);
/// - enough free disk space for the whole expanded payload plus headroom must
///   exist before anything is written;
/// - CRC validation happens in ZIPFoundation during extraction: a corrupt
///   entry fails on its own and does not abort the remaining entries.
///
/// Unlike ``ZipAudioArchive``, the archive's directory structure *is*
/// recreated under the temp dir (`artwork/…`, `audio/…`), because the
/// importer maps payload files back to tracks by path. Every destination is
/// containment-checked against the standardized temp directory before the
/// write, so a hostile path can never escape it.
///
/// The caller owns `directory` and must delete it when the import finishes
/// (success, failure or cancellation). Files already extracted stay in place
/// when extraction is cancelled or fails part-way.
public enum BackupArchiveReader {

    /// One extracted payload file.
    public struct ExtractedEntry: Sendable {
        /// The entry's path inside the archive, as stored.
        public var archivePath: String
        /// The extracted file, inside the caller-supplied temp directory.
        public var fileURL: URL
        /// Expanded byte count, verified against the file on disk.
        public var byteCount: Int64
    }

    /// Everything extracted from a backup archive.
    public struct ExtractedBackup: Sendable {
        /// Caller-owned temp directory holding the extracted files.
        public var directory: URL
        /// The decoded manifest (nil when `manifest.json` didn't decode —
        /// the importer treats that as already-invalidated input).
        public var manifest: BackupManifest?
        /// `<directory>/manifest.json`.
        public var manifestURL: URL
        /// `<directory>/settings.json`, when the archive had one.
        public var settingsURL: URL?
        /// `<directory>/library.json`.
        public var libraryURL: URL
        /// `<directory>/artwork`, when the archive had artwork entries.
        public var artworkDirectory: URL?
        /// Extracted `audio/…` payload files, in archive order.
        public var audioFiles: [ExtractedEntry]
        /// Extracted `artwork/…` payload files, in archive order.
        public var artworkFiles: [ExtractedEntry]
        /// Backup entries found (extracted + failed + oversize).
        public var backupEntriesFound: Int
        /// Entries ignored because they are not part of the backup layout
        /// (directories, unrelated files, empty payload files).
        public var skippedUnsupported: Int
        /// Entries ignored because they are unsafe
        /// (symlinks, absolute paths, `..` components, NUL bytes).
        public var skippedUnsafe: Int
        /// Backup entries skipped for exceeding a size/ratio limit.
        public var skippedOversize: Int
        /// Archive paths of entries that failed extraction
        /// (corrupt data, CRC mismatch, I/O error), capped at 10.
        public var failedEntries: [String]
        /// Total expanded bytes of the extracted files.
        public var totalExpandedBytes: Int64
    }

    public enum Failure: Error, LocalizedError {
        case unreadableArchive
        case missingManifest
        case missingLibrary
        case tooManyEntries(Int)
        case totalSizeExceeded(Int64)
        case insufficientDiskSpace(required: Int64, available: Int64)
        case cancelled

        public var errorDescription: String? {
            switch self {
            case .unreadableArchive:
                return "That file isn't a readable ZIP archive."
            case .missingManifest:
                return "The archive has no manifest.json, so it can't be verified as an OpenTune backup."
            case .missingLibrary:
                return "The archive has no library.json."
            case .tooManyEntries(let count):
                return "The archive has too many entries (\(count))."
            case .totalSizeExceeded(let bytes):
                return "The archive would expand to more than \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))."
            case .insufficientDiskSpace(let required, let available):
                return "Not enough free space to extract this backup (needs \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)), \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) available)."
            case .cancelled:
                return "Import cancelled."
            }
        }
    }

    /// Extracts the backup files from `archiveURL` into `directory`
    /// (created if needed), returning the extracted backup plus a full
    /// accounting of everything found, skipped or failed.
    ///
    /// - Parameters:
    ///   - archiveURL: The backup ZIP. Opened read-only, never modified.
    ///   - directory: Temp directory receiving the extracted files.
    ///   - limits: Security limits, shared with ``ZipAudioArchive``.
    ///   - shouldCancel: Checked between entries; a `true` answer aborts
    ///     with ``Failure/cancelled``. Files already extracted stay in
    ///     `directory` for the caller to keep or delete.
    public static func extract(
        from archiveURL: URL,
        into directory: URL,
        limits: ZipAudioArchive.Limits = .default,
        shouldCancel: @Sendable () -> Bool = { false }
    ) throws -> ExtractedBackup {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let archive = try? Archive(url: archiveURL, accessMode: .read, pathEncoding: nil) else {
            throw Failure.unreadableArchive
        }

        // Pass 1 — inspect only. No bytes are written until every candidate
        // has passed the size/ratio checks and the disk-space check below.
        var candidates: [Entry] = []
        var backupFound = 0
        var skippedUnsupported = 0
        var skippedUnsafe = 0
        var skippedOversize = 0
        var inspected = 0
        var totalExpanded: Int64 = 0
        var hasManifest = false
        var hasLibrary = false
        for entry in archive {
            inspected += 1
            if inspected > limits.maxEntries { throw Failure.tooManyEntries(inspected) }
            guard isSafePath(entry.path) else {
                skippedUnsafe += 1
                continue
            }
            guard entry.type == .file else {
                // Directories and symlinks: symlinks are unsafe by
                // construction (their target is attacker-controlled);
                // directories carry no backup content.
                if entry.type == .symlink { skippedUnsafe += 1 } else { skippedUnsupported += 1 }
                continue
            }
            guard isBackupPath(entry.path) else {
                skippedUnsupported += 1
                continue
            }
            backupFound += 1
            if entry.path == BackupManifestValidator.manifestEntryPath { hasManifest = true }
            if entry.path == BackupManifestValidator.libraryEntryPath { hasLibrary = true }
            let uncompressed = entry.uncompressedSize
            guard uncompressed > 0, uncompressed <= UInt64(limits.maxEntryBytes) else {
                skippedOversize += 1
                continue
            }
            if uncompressed >= 1_024 * 1_024, entry.compressedSize > 0,
               Double(uncompressed) / Double(entry.compressedSize) > limits.maxCompressionRatio {
                skippedOversize += 1
                continue
            }
            // Saturating add: a lying header must not wrap the total.
            totalExpanded = totalExpanded.addingReportingOverflow(Int64(uncompressed)).partialValue
            candidates.append(entry)
        }
        guard hasManifest else { throw Failure.missingManifest }
        guard hasLibrary else { throw Failure.missingLibrary }
        guard totalExpanded <= limits.maxTotalExpandedBytes else {
            throw Failure.totalSizeExceeded(totalExpanded)
        }
        if let free = availableBytes(at: directory) {
            let required = totalExpanded + limits.requiredFreeBytesHeadroom
            guard free >= required else {
                throw Failure.insufficientDiskSpace(required: required, available: free)
            }
        }

        // Pass 2 — extract the validated candidates, one at a time, keeping
        // their relative paths under the temp directory. A failure here
        // (corrupt entry, CRC mismatch, I/O error) is recorded and the rest
        // of the archive still extracts.
        let containedDirectory = directory.standardizedFileURL
        var audioFiles: [ExtractedEntry] = []
        var artworkFiles: [ExtractedEntry] = []
        var failedEntries: [String] = []
        var extractedBytes: Int64 = 0
        var manifestURL: URL?
        var settingsURL: URL?
        var libraryURL: URL?
        for entry in candidates {
            if shouldCancel() { throw Failure.cancelled }
            guard let destURL = containedDestination(for: entry.path, under: containedDirectory) else {
                skippedUnsafe += 1
                continue
            }
            do {
                try FileManager.default.createDirectory(
                    at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                _ = try archive.extract(entry, to: destURL)
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
                guard size == Int64(entry.uncompressedSize), size <= limits.maxEntryBytes else {
                    try? FileManager.default.removeItem(at: destURL)
                    recordFailed(entry.path, in: &failedEntries)
                    continue
                }
                extractedBytes += size
                let extracted = ExtractedEntry(archivePath: entry.path, fileURL: destURL, byteCount: size)
                switch entry.path {
                case BackupManifestValidator.manifestEntryPath:
                    manifestURL = destURL
                case BackupManifestValidator.settingsEntryPath:
                    settingsURL = destURL
                case BackupManifestValidator.libraryEntryPath:
                    libraryURL = destURL
                default:
                    if entry.path.hasPrefix(BackupManifestValidator.audioEntryPrefix) {
                        audioFiles.append(extracted)
                    } else if entry.path.hasPrefix(BackupManifestValidator.artworkEntryPrefix) {
                        artworkFiles.append(extracted)
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                recordFailed(entry.path, in: &failedEntries)
            }
        }
        guard let manifestURL else { throw Failure.missingManifest }
        guard let libraryURL else { throw Failure.missingLibrary }
        let manifest = (try? Data(contentsOf: manifestURL)).flatMap(BackupManifestValidator.decodeManifest(from:))
        let artworkDirectory = artworkFiles.isEmpty ? nil : containedDirectory
            .appendingPathComponent("artwork", isDirectory: true)
        return ExtractedBackup(
            directory: directory,
            manifest: manifest,
            manifestURL: manifestURL,
            settingsURL: settingsURL,
            libraryURL: libraryURL,
            artworkDirectory: artworkDirectory,
            audioFiles: audioFiles,
            artworkFiles: artworkFiles,
            backupEntriesFound: backupFound,
            skippedUnsupported: skippedUnsupported,
            skippedUnsafe: skippedUnsafe,
            skippedOversize: skippedOversize,
            failedEntries: failedEntries,
            totalExpandedBytes: extractedBytes
        )
    }

    /// Records a failed archive path (capped at 10 entries for display).
    private static func recordFailed(_ path: String, in list: inout [String]) {
        if list.count < 10 { list.append(path) }
    }

    /// Whether the path is part of the backup layout. Anything else is
    /// ignored, never executed and never copied onward.
    static func isBackupPath(_ path: String) -> Bool {
        path == BackupManifestValidator.manifestEntryPath
            || path == BackupManifestValidator.settingsEntryPath
            || path == BackupManifestValidator.libraryEntryPath
            || path.hasPrefix(BackupManifestValidator.artworkEntryPrefix)
            || path.hasPrefix(BackupManifestValidator.audioEntryPrefix)
    }

    /// The destination for `path` inside `directory`, or nil when the
    /// resolved path would escape it. Splits on both `/` and `\` so a
    /// Windows-authored archive cannot smuggle a separator through.
    static func containedDestination(for path: String, under directory: URL) -> URL? {
        let components = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        guard !components.isEmpty, !components.contains("..") else { return nil }
        var dest = directory
        for component in components {
            dest = dest.appendingPathComponent(component)
        }
        let standardized = dest.standardizedFileURL
        guard standardized.path.hasPrefix(directory.path + "/") else { return nil }
        return standardized
    }

    /// Rejects absolute paths, `..` components and NUL bytes. Shared with
    /// ``BackupManifestValidator`` so both stages apply the same rule.
    static func isSafePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains("\0") else { return false }
        let components = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return !components.contains("..")
    }

    private static func availableBytes(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}
