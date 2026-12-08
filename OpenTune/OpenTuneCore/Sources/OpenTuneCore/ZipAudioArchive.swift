import Foundation
import ZIPFoundation

public enum ZipAudioArchive {
    public static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "caf", "ogg", "opus", "mp4", "m4v", "mov"]

    public struct Limits: Sendable {
        public var maxEntries: Int
        public var maxEntryBytes: Int64
        public var maxTotalExpandedBytes: Int64
        public var maxCompressionRatio: Double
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
        public let archivePath: String
        public let fileURL: URL
        public let byteCount: Int64
    }

    public struct Result: Sendable {
        public let files: [ExtractedAudioFile]
        public let audioEntriesFound: Int
        public let skippedUnsupported: Int
        public let skippedUnsafe: Int
        public let skippedOversize: Int
        public let failedEntries: [String]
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

    public static func extractAudioFiles(
        from archiveURL: URL,
        into directory: URL,
        limits: Limits = .default,
        shouldCancel: @Sendable () -> Bool = { false }
    ) throws -> Result {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let archive = try? Archive(url: archiveURL, accessMode: .read, pathEncoding: nil) else {
            throw Failure.unreadableArchive
        }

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
                _ = try archive.extract(entry, to: destURL)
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

    private static func recordFailed(_ path: String, in list: inout [String]) {
        if list.count < 10 { list.append(path) }
    }

    private static func lastPathComponent(of path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
    }

    private static func audioExtension(of fileName: String) -> String? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return audioExtensions.contains(ext) ? ext : nil
    }

    private static func sanitizedFileName(_ fileName: String) -> String {
        String(fileName.unicodeScalars.map { scalar in
            (scalar == "/" || scalar == "\\" || scalar.value < 0x20) ? "_" : Character(scalar)
        })
    }

    private static func isSafePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains("\0") else { return false }
        let components = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return !components.contains("..")
    }

    private static func availableBytes(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}
