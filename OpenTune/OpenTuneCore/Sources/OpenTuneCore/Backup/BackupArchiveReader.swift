import Foundation
import ZIPFoundation

public typealias ExtractedBackup = BackupArchiveReader.ExtractedBackup

public enum BackupArchiveReader {
    public struct ExtractedEntry: Sendable {
        public var archivePath: String
        public var fileURL: URL
        public var byteCount: Int64
    }

    public struct ExtractedBackup: Sendable {
        public var directory: URL
        public var manifest: BackupManifest?
        public var manifestURL: URL
        public var settingsURL: URL?
        public var libraryURL: URL
        public var artworkDirectory: URL?
        public var audioFiles: [ExtractedEntry]
        public var artworkFiles: [ExtractedEntry]
        public var backupEntriesFound: Int
        public var skippedUnsupported: Int
        public var skippedUnsafe: Int
        public var skippedOversize: Int
        public var failedEntries: [String]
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
                return "The archive has no manifest.json, so it can't be verified as an Listenify backup."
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

    private static func recordFailed(_ path: String, in list: inout [String]) {
        if list.count < 10 { list.append(path) }
    }

    static func isBackupPath(_ path: String) -> Bool {
        path == BackupManifestValidator.manifestEntryPath
            || path == BackupManifestValidator.settingsEntryPath
            || path == BackupManifestValidator.libraryEntryPath
            || path.hasPrefix(BackupManifestValidator.artworkEntryPrefix)
            || path.hasPrefix(BackupManifestValidator.audioEntryPrefix)
    }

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
