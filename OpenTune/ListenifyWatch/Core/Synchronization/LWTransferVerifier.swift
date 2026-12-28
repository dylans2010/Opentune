import CryptoKit
import Foundation

/// Errors a received asset can fail before it becomes available offline.
enum LWTransferVerificationError: Error, Equatable, LocalizedError {
    case unsafeContentID
    case unsupportedFileType(String)
    case missingFile
    case emptyFile
    case sizeMismatch(expected: Int64, actual: Int64)
    case checksumMismatch(expected: String, actual: String)
    case duplicateOf(String)
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .unsafeContentID:
            return "The file name was refused for safety."
        case .unsupportedFileType(let type):
            return "Files of type \(type.isEmpty ? "unknown" : type) are not supported."
        case .missingFile:
            return "The received file is missing."
        case .emptyFile:
            return "The received file is empty."
        case .sizeMismatch(let expected, let actual):
            return "The file size is wrong: expected \(expected) bytes, got \(actual)."
        case .checksumMismatch:
            return "The file was corrupted during transfer."
        case .duplicateOf(let id):
            return "This file is already stored as \(id)."
        case .storageUnavailable:
            return "Listenify storage is not available."
        }
    }
}

/// Everything that must be checked before a received file may be played.
/// Verification and placement are separate: a file is only moved into place
/// after every check passed, and only then may its manifest state become
/// `.complete`.
struct LWVerifiedAsset: Equatable {
    let url: URL
    let checksum: String
    let byteSize: Int64
}

enum LWTransferVerifier {
    static let audioExtensions: Set<String> = ["m4a", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]

    /// Content identifiers become file names, so they are restricted to a safe
    /// alphabet. A path separator or a parent reference is always refused.
    static func isSafeContentID(_ contentID: String) -> Bool {
        guard !contentID.isEmpty, contentID.count <= 200 else { return false }
        guard !contentID.contains("/"), !contentID.contains("\\"), !contentID.contains("..") else { return false }
        return contentID.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:")).contains($0)
        }
    }

    static func fileExtension(for entry: LCWManifestEntry, receivedFrom url: URL) -> String? {
        let received = url.pathExtension.lowercased()
        switch entry.kind {
        case .audio:
            return audioExtensions.contains(received) ? received : (received.isEmpty ? nil : received)
        case .artwork:
            return imageExtensions.contains(received) ? received : (received.isEmpty ? "img" : received)
        case .lyrics:
            return received.isEmpty ? "json" : received
        case .metadata, .playlist:
            return "json"
        }
    }

    /// Streaming SHA-256 so a 100 MB file never lands in memory.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = try? handle.read(upToCount: 1 << 20)
            guard let chunk, !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    /// Full validation of a temporary file. Nothing is moved here.
    static func verify(
        temporaryURL: URL,
        entry: LCWManifestEntry,
        knownChecksums: [String: String] = [:]
    ) throws -> LWVerifiedAsset {
        guard isSafeContentID(entry.contentID) else { throw LWTransferVerificationError.unsafeContentID }
        guard FileManager.default.fileExists(atPath: temporaryURL.path) else {
            throw LWTransferVerificationError.missingFile
        }
        guard let size = fileSize(at: temporaryURL) else { throw LWTransferVerificationError.missingFile }
        guard size > 0 else { throw LWTransferVerificationError.emptyFile }
        if entry.expectedByteSize > 0 {
            guard size == entry.expectedByteSize else {
                throw LWTransferVerificationError.sizeMismatch(expected: entry.expectedByteSize, actual: size)
            }
        }
        if let type = fileExtension(for: entry, receivedFrom: temporaryURL) {
            switch entry.kind {
            case .audio:
                guard audioExtensions.contains(type) else {
                    throw LWTransferVerificationError.unsupportedFileType(type)
                }
            case .artwork:
                guard imageExtensions.contains(type) else {
                    throw LWTransferVerificationError.unsupportedFileType(type)
                }
            default:
                break
            }
        }
        let checksum = try sha256(of: temporaryURL)
        if let expected = entry.checksum, !expected.isEmpty {
            guard LCWSecurity.secureEquals(expected.lowercased(), checksum) else {
                throw LWTransferVerificationError.checksumMismatch(expected: expected, actual: checksum)
            }
        }
        if let duplicateID = knownChecksums[checksum], duplicateID != entry.id, entry.kind == .audio {
            throw LWTransferVerificationError.duplicateOf(duplicateID)
        }
        return LWVerifiedAsset(url: temporaryURL, checksum: checksum, byteSize: size)
    }

    /// Copies the verified file into a temporary file inside the destination
    /// folder, then renames it into place, so a power loss never leaves a
    /// half-written asset under its real name.
    static func place(
        _ asset: LWVerifiedAsset,
        entry: LCWManifestEntry,
        destinationDirectory: URL
    ) throws -> URL {
        guard isSafeContentID(entry.contentID) else { throw LWTransferVerificationError.unsafeContentID }
        let manager = FileManager.default
        try manager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        guard let fileExtension = fileExtension(for: entry, receivedFrom: asset.url) else {
            throw LWTransferVerificationError.unsupportedFileType(asset.url.pathExtension)
        }
        let fileName = "\(entry.kind.rawValue)-\(entry.contentID).\(fileExtension)"
        let finalURL = destinationDirectory.appendingPathComponent(fileName, isDirectory: false)
        let stagingURL = destinationDirectory.appendingPathComponent(".\(fileName).partial", isDirectory: false)
        if manager.fileExists(atPath: stagingURL.path) {
            try? manager.removeItem(at: stagingURL)
        }
        try manager.copyItem(at: asset.url, to: stagingURL)
        // A durable staging copy exists; replace the old file atomically.
        if manager.fileExists(atPath: finalURL.path) {
            _ = try manager.replaceItemAt(finalURL, withItemAt: stagingURL)
        } else {
            try manager.moveItem(at: stagingURL, to: finalURL)
        }
        return finalURL
    }

    static func removeStagingFiles(in directory: URL) {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in contents where url.lastPathComponent.hasSuffix(".partial") {
            try? manager.removeItem(at: url)
        }
    }
}
