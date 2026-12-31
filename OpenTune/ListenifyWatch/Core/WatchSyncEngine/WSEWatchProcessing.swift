import Foundation

struct WSEWatchImportOutcome: Sendable {
    var snapshot: WSESongLibrarySnapshot
    var elapsed: TimeInterval
    var compressedBytes: Int64
    var uncompressedBytes: Int64
}

struct WSEWatchDeltaOutcome: Sendable {
    var snapshot: WSESongLibrarySnapshot
    var elapsed: TimeInterval
}

struct WSEWatchAudioOutcome: Sendable {
    var fileName: String
    var byteSize: Int64
    var checksum: String
}

enum WSEWatchProcessingError: Error, LocalizedError, Equatable {
    case invalidItemID
    case unsupportedAudioType(String)
    case missingFile
    case emptyFile
    case sizeMismatch(expected: Int64, actual: Int64)
    case checksumMismatch
    case insufficientStorage(needed: Int64, available: Int64)
    case storageLimitExceeded(limit: Int64)
    case fileOperationFailed
    case invalidLibraryPage

    var errorDescription: String? {
        switch self {
        case .invalidItemID: return "The item name was refused for safety."
        case .unsupportedAudioType(let type): return "Audio files of type \(type.isEmpty ? "unknown" : type) are not supported."
        case .missingFile: return "The received file is missing."
        case .emptyFile: return "The received file is empty."
        case .sizeMismatch(let expected, let actual): return "The file size is wrong: expected \(expected) bytes, got \(actual)."
        case .checksumMismatch: return "The file was corrupted during transfer."
        case .insufficientStorage(let needed, let available):
            return "\(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) needed, \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) free."
        case .storageLimitExceeded(let limit):
            return "This download exceeds Listenify's \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)) storage limit on this Apple Watch."
        case .fileOperationFailed: return "The file could not be saved."
        case .invalidLibraryPage: return "The library page could not be read."
        }
    }
}

/// Off-main, pure file and snapshot work executed by the watch engine. Every
/// function takes Sendable inputs and returns Sendable values so the engine
/// only touches published state on the main actor.
enum WSEWatchProcessing {
    static let audioExtensions: Set<String> = ["m4a", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf"]

    static func isSafeItemID(_ itemID: String) -> Bool {
        guard !itemID.isEmpty, itemID.count <= 180 else { return false }
        guard !itemID.contains("/"), !itemID.contains("\\"), !itemID.contains("..") else { return false }
        return itemID.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:")).contains($0)
        }
    }

    /// Validates every segment, assembles the snapshot, and atomically commits
    /// it to the watch library file. The previous file stays untouched until
    /// the commit succeeds.
    static func assembleAndCommit(
        progress: WSEWatchSnapshotProgress,
        policy: WSESnapshotImportPolicy,
        transactionDirectory: URL,
        libraryURL: URL,
        corruptFirstSegment: Bool = false
    ) throws -> WSEWatchImportOutcome {
        let started = Date()
        var segments: [WSESnapshotSegment] = []
        segments.reserveCapacity(progress.received.count)
        for index in 0..<progress.segmentCount {
            guard let stored = progress.received[index] else {
                throw WSEError.snapshotSegmentMissing(index)
            }
            guard let manifest = try? WSECodec.decode(WSESnapshotManifest.self, from: stored.manifestData) else {
                throw WSEError.snapshotMalformed
            }
            let url = URL(fileURLWithPath: stored.filePath)
            guard let data = try? Data(contentsOf: url) else {
                throw WSEError.snapshotSegmentMissing(index)
            }
            var bytes = data
            if corruptFirstSegment, index == 0, !bytes.isEmpty {
                bytes[bytes.startIndex] ^= 0xFF
            }
            try WSESnapshotImporter.validateSegment(bytes, manifest: manifest, policy: policy)
            segments.append(WSESnapshotSegment(index: index, data: bytes, manifest: manifest))
        }
        let snapshot = try WSESnapshotImporter.assemble(segments: segments, policy: policy)
        let encoded = try WSECodec.encode(snapshot)
        let transactions = WSETransactionManager(directory: transactionDirectory)
        let staged = try transactions.stage(data: encoded, transactionID: progress.snapshotID)
        try transactions.commit(stagedURL: staged, to: libraryURL)
        return WSEWatchImportOutcome(
            snapshot: snapshot,
            elapsed: Date().timeIntervalSince(started),
            compressedBytes: progress.prototype.compressedSize,
            uncompressedBytes: progress.prototype.uncompressedSize
        )
    }

    /// Commits an already-decoded snapshot (inline fast path) through the same
    /// staged transaction used by segmented imports.
    static func commitDecoded(
        _ snapshot: WSESongLibrarySnapshot,
        transactionID: String,
        transactionDirectory: URL,
        libraryURL: URL
    ) throws -> WSEWatchDeltaOutcome {
        let started = Date()
        let normalized = snapshot.normalized()
        let encoded = try WSECodec.encode(normalized)
        let transactions = WSETransactionManager(directory: transactionDirectory)
        let staged = try transactions.stage(data: encoded, transactionID: transactionID)
        try transactions.commit(stagedURL: staged, to: libraryURL)
        return WSEWatchDeltaOutcome(snapshot: normalized, elapsed: Date().timeIntervalSince(started))
    }

    static func applyDelta(
        _ delta: WSELibraryDelta,
        to snapshot: WSESongLibrarySnapshot,
        transactionDirectory: URL,
        libraryURL: URL
    ) throws -> WSEWatchDeltaOutcome {
        let started = Date()
        let updated = try WSEDeltaEngine.apply(delta: delta, to: snapshot)
        let normalized = updated.normalized()
        let encoded = try WSECodec.encode(normalized)
        let transactions = WSETransactionManager(directory: transactionDirectory)
        let staged = try transactions.stage(data: encoded, transactionID: delta.batchID)
        try transactions.commit(stagedURL: staged, to: libraryURL)
        return WSEWatchDeltaOutcome(snapshot: normalized, elapsed: Date().timeIntervalSince(started))
    }

    /// Applies one small library page and commits it atomically. Page 0
    /// replaces the snapshot with fresh metadata and its first songs; later
    /// pages merge songs into the existing snapshot. The full recent/favourite
    /// metadata is kept on every page, so no `normalized()` filtering here.
    static func applyLibraryPage(
        _ page: WSELibraryPage,
        to current: WSESongLibrarySnapshot?,
        transactionDirectory: URL,
        libraryURL: URL
    ) throws -> WSEWatchDeltaOutcome {
        let started = Date()
        var snapshot: WSESongLibrarySnapshot
        if page.pageIndex == 0 {
            guard let metadata = page.metadata else {
                throw WSEWatchProcessingError.invalidLibraryPage
            }
            snapshot = metadata
            snapshot.songs = page.songs
            snapshot.revision = page.revision
            snapshot.generatedAt = Date()
        } else {
            guard let current else {
                throw WSEWatchProcessingError.invalidLibraryPage
            }
            var byID = Dictionary(current.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for song in page.songs {
                byID[song.id] = song
            }
            snapshot = current
            snapshot.songs = byID.values.sorted { $0.id < $1.id }
            snapshot.revision = page.revision
        }
        let encoded = try WSECodec.encode(snapshot)
        let transactions = WSETransactionManager(directory: transactionDirectory)
        let staged = try transactions.stage(data: encoded, transactionID: "\(page.syncID)-\(page.pageIndex)")
        try transactions.commit(stagedURL: staged, to: libraryURL)
        return WSEWatchDeltaOutcome(snapshot: snapshot, elapsed: Date().timeIntervalSince(started))
    }

    /// Validates a received audio file (size, streaming SHA-256, storage) and
    /// stores it atomically under a file name derived from the item id and
    /// checksum. Removes the temporary incoming file on success.
    ///
    /// `capacityReliable` is false when the filesystem capacity APIs returned
    /// nothing usable. In that case only the caller's own storage limit is
    /// enforced up front; a genuine out-of-space write still fails with an
    /// accurate `insufficientStorage` error.
    static func storeAudio(
        filePath: String,
        itemID: String,
        expectedSize: Int64?,
        expectedChecksum: String?,
        audioDirectory: URL,
        existingFileName: String?,
        availableBytes: Int64,
        capacityReliable: Bool = true,
        limitBytes: Int64
    ) throws -> WSEWatchAudioOutcome {
        guard isSafeItemID(itemID) else { throw WSEWatchProcessingError.invalidItemID }
        let source = URL(fileURLWithPath: filePath)
        let manager = FileManager.default
        guard manager.fileExists(atPath: source.path) else { throw WSEWatchProcessingError.missingFile }
        let size = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard size > 0 else { throw WSEWatchProcessingError.emptyFile }
        var ext = source.pathExtension.lowercased()
        if !audioExtensions.contains(ext) {
            // Some transports give the incoming file a generic extension
            // (for example `.bin`). Detect the real container so the saved
            // file is playable with the right extension.
            guard let sniffed = Self.sniffedAudioExtension(of: source) else {
                throw WSEWatchProcessingError.unsupportedAudioType(ext)
            }
            ext = sniffed
        }
        if let expectedSize, expectedSize > 0, expectedSize != size {
            throw WSEWatchProcessingError.sizeMismatch(expected: expectedSize, actual: size)
        }
        guard let checksum = try? WSESecurity.sha256Hex(ofFileAt: source) else {
            throw WSEWatchProcessingError.fileOperationFailed
        }
        if let expectedChecksum, !expectedChecksum.isEmpty {
            guard WSESecurity.secureEquals(expectedChecksum.lowercased(), checksum.lowercased()) else {
                throw WSEWatchProcessingError.checksumMismatch
            }
        }
        let alreadyStored: Bool = {
            guard let fileName = existingFileName else { return false }
            let url = audioDirectory.appendingPathComponent(fileName)
            guard manager.fileExists(atPath: url.path),
                  let existingChecksum = try? WSESecurity.sha256Hex(ofFileAt: url) else { return false }
            return WSESecurity.secureEquals(existingChecksum.lowercased(), checksum.lowercased())
        }()
        if alreadyStored, let existingFileName {
            try? manager.removeItem(at: source)
            return WSEWatchAudioOutcome(fileName: existingFileName, byteSize: size, checksum: checksum)
        }
        let replacingSameItem = existingFileName != nil
        let required = replacingSameItem ? 0 : size
        if capacityReliable {
            guard LCWStorageMath.fits(required: required, available: availableBytes, limit: limitBytes) else {
                throw WSEWatchProcessingError.insufficientStorage(
                    needed: size,
                    available: max(0, availableBytes)
                )
            }
        } else {
            // Capacity unknown: enforce only Listenify's own quota, then let
            // the real write report ENOSPC if the disk is actually full.
            guard required <= max(0, limitBytes) else {
                throw WSEWatchProcessingError.storageLimitExceeded(limit: limitBytes)
            }
        }
        let fileName = "\(itemID)-\(checksum.prefix(12)).\(ext)"
        let destination = audioDirectory.appendingPathComponent(fileName)
        let staging = audioDirectory.appendingPathComponent(".\(fileName).partial")
        do {
            try manager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
            try? manager.removeItem(at: staging)
            if source.deletingLastPathComponent() == audioDirectory {
                try manager.moveItem(at: source, to: staging)
            } else {
                try manager.copyItem(at: source, to: staging)
            }
            if manager.fileExists(atPath: destination.path) {
                _ = try manager.replaceItemAt(destination, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: destination)
            }
            if source.deletingLastPathComponent() != audioDirectory {
                try? manager.removeItem(at: source)
            }
            if let existingFileName, existingFileName != fileName {
                try? manager.removeItem(at: audioDirectory.appendingPathComponent(existingFileName))
            }
        } catch {
            try? manager.removeItem(at: staging)
            if Self.isOutOfSpace(error) {
                let measurement = WSEStorageCapacityManager.shared.measure(capacityOf: audioDirectory)
                throw WSEWatchProcessingError.insufficientStorage(
                    needed: size,
                    available: measurement.availableBytes ?? 0
                )
            }
            throw WSEWatchProcessingError.fileOperationFailed
        }
        return WSEWatchAudioOutcome(fileName: fileName, byteSize: size, checksum: checksum)
    }

    /// Reads the first bytes of a received file and maps common audio
    /// containers to a safe extension.
    static func sniffedAudioExtension(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 16)) ?? Data()
        let b = [UInt8](data)
        guard b.count >= 4 else { return nil }
        if b.count >= 8, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return "m4a" }
        if b[0] == 0x49, b[1] == 0x44, b[2] == 0x33 { return "mp3" }
        if b[0] == 0xFF, (b[1] & 0xE0) == 0xE0 { return "mp3" }
        if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46 { return "wav" }
        if b[0] == 0x66, b[1] == 0x4C, b[2] == 0x61, b[3] == 0x43 { return "flac" }
        if b[0] == 0x46, b[1] == 0x4F, b[2] == 0x52, b[3] == 0x4D { return "aiff" }
        if b[0] == 0x63, b[1] == 0x61, b[2] == 0x66, b[3] == 0x66 { return "caf" }
        return nil
    }

    /// True for Cocoa `NSFileWriteOutOfSpaceError` and POSIX `ENOSPC`.
    static func isOutOfSpace(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteOutOfSpaceError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(ENOSPC) {
            return true
        }
        return false
    }

    static func removeAudioFile(named fileName: String, audioDirectory: URL) {
        let safe = fileName.replacingOccurrences(of: "/", with: "_")
        try? FileManager.default.removeItem(at: audioDirectory.appendingPathComponent(safe))
    }
}
