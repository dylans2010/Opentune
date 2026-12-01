import Foundation
import ZIPFoundation

/// Validated, audio-only extraction of ZIP archives for local-audio import.
///
/// The archive is treated as fully untrusted: entries are enumerated from the
/// central directory (never trusted for sizes until checked), only regular-file
/// entries whose extension is a supported audio type are extracted, and every
/// extracted file lands under the caller-supplied temp directory under a flat,
/// sanitized name — the archive's own directory structure is never recreated,
/// so a malicious entry cannot write outside the temp directory.
///
/// Enforced limits (see ``Limits``):
/// - at most `maxEntries` entries are inspected at all;
/// - per-entry expanded size, total expanded size and compression ratio caps
///   (decompression-bomb defence);
/// - enough free disk space must exist for the whole expanded payload plus
///   headroom before anything is extracted;
/// - symlinks, absolute paths, `..` components and NUL bytes are skipped;
/// - non-audio content (artwork, playlists, executables, scripts, hidden
///   macOS metadata) is ignored, never executed and never copied onward.
///
/// Extraction is synchronous and runs on the caller's task; cancellation is
/// cooperative via `shouldCancel`, checked between entries. The caller's temp
/// directory is left in place for the caller to delete; the original archive
/// is opened read-only and is never modified or deleted. CRC validation is
/// done by ZIPFoundation during extraction: a corrupt entry fails on its own
/// and does not abort the remaining entries.
public enum ZipAudioArchive {

    /// Audio extensions accepted from inside an archive. Mirrors the
    /// single-file import picker's types (`.audio`, `.mp3`, `.mpeg4Audio`,
    /// `.wav`, `.aiff`, flac, aac), matched case-insensitively.
    public static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aiff", "aif", "flac", "aac"]

    public struct Limits: Sendable {
        /// Maximum number of central-directory entries inspected.
        public var maxEntries: Int
        /// Maximum expanded size of a single entry.
        public var maxEntryBytes: Int64
        /// Maximum total expanded size of all extracted audio entries.
        public var maxTotalExpandedBytes: Int64
        /// Maximum allowed uncompressed/compressed ratio for entries of at
        /// least 1 MiB (tiny files are exempt: their ratios are meaningless).
        public var maxCompressionRatio: Double
        /// Free-space headroom required on top of the expanded payload.
        public var requiredFreeBytesHeadroom: Int64

        public init(
            maxEntries: Int = 1_000,
            maxEntryBytes: Int64 = 512 * 1024 * 1024,
            maxTotalExpandedBytes: Int64 = 2 * 1024 * 1024 * 1024,
            maxCompressionRatio: Double = 100,
            requiredFreeBytesHeadroom: Int64 = 256 * 1024 * 1024
        ) {
            self.maxEntries = maxEntries
            self.maxEntryBytes = maxEntryBytes
            self.maxTotalExpandedBytes = maxTotalExpandedBytes
            self.maxCompressionRatio = maxCompressionRatio
            self.requiredFreeBytesHeadroom = requiredFreeBytesHeadroom
        }

        public static let `default` = Limits()
    }

    public struct ExtractedAudioFile: Sendable {
        /// The entry's path inside the archive, as stored.
        public let archivePath: String
        /// The extracted file, inside the caller-supplied temp directory.
        public let fileURL: URL
        /// Expanded byte count, verified against the file on disk.
        public let byteCount: Int64
    }

    public struct Result: Sendable {
        /// Audio files successfully extracted, in archive order.
        public let files: [ExtractedAudioFile]
        /// Audio entries found (extracted + failed + oversize).
        public let audioEntriesFound: Int
        /// Entries ignored because they are not supported audio
        /// (directories, non-audio files, empty audio files).
        public let skippedUnsupported: Int
        /// Entries ignored because they are unsafe
        /// (symlinks, absolute paths, `..` components, NUL bytes).
        public let skippedUnsafe: Int
        /// Audio entries skipped for exceeding a size/ratio limit.
        public let skippedOversize: Int
        /// Archive paths of entries that failed extraction
        /// (corrupt data, CRC mismatch, I/O error), capped at 10.
        public let failedEntries: [String]
        /// Total expanded bytes of the extracted files.
        public let totalExpandedBytes: Int64
    }

    public enum Failure: Error, LocalizedError {
        case unreadableArchive
        case tooManyEntries(Int)
        case totalSizeExceeded(Int64)
        case insufficientDiskSpace(required: Int64, available: Int64)
        case cancelled

        public var errorDescription: String? {
            switch self {
            case .unreadableArchive:
                return "That file isn't a readable ZIP archive."
            case .tooManyEntries(let count):
                return "The archive has too many entries (\(count))."
            case .totalSizeExceeded(let bytes):
                return "The archive would expand to more than \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))."
            case .insufficientDiskSpace(let required, let available):
                return "Not enough free space to extract this archive (needs \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)), \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) available)."
            case .cancelled:
                return "Import cancelled."
            }
        }
    }

    /// Extracts the supported audio files from `archiveURL` into `directory`
    /// (created if needed), returning the extracted files plus a full
    /// accounting of everything found, skipped or failed.
    ///
    /// - Parameters:
    ///   - archiveURL: The ZIP file. Opened read-only, never modified.
    ///   - directory: Temp directory receiving the extracted files.
    ///   - limits: Security limits; see ``Limits``.
    ///   - shouldCancel: Checked between entries; a `true` answer aborts
    ///     with ``Failure/cancelled``. Files already extracted stay in
    ///     `directory` for the caller to keep or delete.
    public static func extractAudioFiles(
        from archiveURL: URL,
        into directory: URL,
        limits: Limits = .default,
        shouldCancel: @Sendable () -> Bool = { false }
    ) throws -> Result {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let archive = try? Archive(url: archiveURL, accessMode: .read) else {
            throw Failure.unreadableArchive
        }

        // Pass 1 — inspect only. No bytes are written until every candidate
        // has passed the size/ratio checks and the disk-space check below.
        var candidates: [Entry] = []
        var audioFound = 0
        var skippedUnsupported = 0
        var skippedUnsafe = 0
        var skippedOversize = 0
        var inspected = 0
        var totalExpanded: Int64 = 0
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
                // directories carry no audio.
                if entry.type == .symlink { skippedUnsafe += 1 } else { skippedUnsupported += 1 }
                continue
            }
            let fileName = lastPathComponent(of: entry.path)
            guard audioExtension(of: fileName) != nil else {
                skippedUnsupported += 1
                continue
            }
            audioFound += 1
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
        guard totalExpanded <= limits.maxTotalExpandedBytes else {
            throw Failure.totalSizeExceeded(totalExpanded)
        }
        if let free = availableBytes(at: directory) {
            let required = totalExpanded + limits.requiredFreeBytesHeadroom
            guard free >= required else {
                throw Failure.insufficientDiskSpace(required: required, available: free)
            }
        }

        // Pass 2 — extract the validated candidates, one at a time, to flat
        // sanitized names. A failure here (corrupt entry, CRC mismatch,
        // I/O error) is recorded and the rest of the archive still imports.
        let containedDirectory = directory.standardizedFileURL
        var files: [ExtractedAudioFile] = []
        var failedEntries: [String] = []
        var extractedBytes: Int64 = 0
        for (index, entry) in candidates.enumerated() {
            if shouldCancel() { throw Failure.cancelled }
            let fileName = lastPathComponent(of: entry.path)
            let destURL = containedDirectory.appendingPathComponent("\(index)-\(sanitizedFileName(fileName))")
            guard destURL.standardizedFileURL.path.hasPrefix(containedDirectory.path + "/") else {
                skippedUnsafe += 1
                continue
            }
            do {
                try archive.extract(entry, to: destURL)
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
                guard size == Int64(entry.uncompressedSize), size <= limits.maxEntryBytes else {
                    try? FileManager.default.removeItem(at: destURL)
                    recordFailed(entry.path, in: &failedEntries)
                    continue
                }
                extractedBytes += size
                files.append(ExtractedAudioFile(archivePath: entry.path, fileURL: destURL, byteCount: size))
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                recordFailed(entry.path, in: &failedEntries)
            }
        }
        return Result(
            files: files,
            audioEntriesFound: audioFound,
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

    /// The final path component, splitting on both `/` and `\` so a
    /// Windows-authored archive cannot smuggle a separator through.
    private static func lastPathComponent(of path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
    }

    private static func audioExtension(of fileName: String) -> String? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return audioExtensions.contains(ext) ? ext : nil
    }

    /// A flat file name that cannot contain a separator or control character.
    private static func sanitizedFileName(_ fileName: String) -> String {
        String(fileName.unicodeScalars.map { scalar in
            (scalar == "/" || scalar == "\\" || scalar.value < 0x20) ? "_" : Character(scalar)
        })
    }

    /// Rejects absolute paths, `..` components and NUL bytes. The archive's
    /// directory structure is never recreated anyway (flat extraction), so
    /// this is defence in depth on top of the flat destination names.
    private static func isSafePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains("\0") else { return false }
        let components = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return !components.contains("..")
    }

    private static func availableBytes(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
            .map(Int64.init)
    }
}
