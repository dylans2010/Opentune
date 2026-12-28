import Foundation

/// Builds compressed, checksummed library snapshots and their manifests.
public enum WSESnapshotBuilder {
    public static func build(
        snapshot: WSESongLibrarySnapshot,
        accountScope: String,
        sourceDeviceID: String,
        destinationDeviceID: String,
        createdAt: Date = Date(),
        compression: WSECompressionAlgorithm = .lzfse,
        segmentBytes: Int = WSEConstants.snapshotSegmentBytes,
        snapshotID: String = UUID().uuidString,
        capabilities: [String] = []
    ) throws -> WSESnapshotBundle {
        let clean = snapshot.normalized()
        let json: Data
        do {
            json = try WSECodec.encode(clean)
        } catch {
            throw WSEError.snapshotMalformed
        }
        guard Int64(json.count) <= WSEConstants.maximumSnapshotBytes else {
            throw WSEError.snapshotTooLarge(Int64(json.count))
        }
        let compressed = try WSECompression.compressData(json, algorithm: compression)
        return try materialize(
            compressed: compressed,
            compression: compression,
            uncompressedSize: Int64(json.count),
            baseRevision: clean.revision,
            recordCounts: clean.recordCounts,
            accountScope: accountScope,
            sourceDeviceID: sourceDeviceID,
            destinationDeviceID: destinationDeviceID,
            createdAt: createdAt,
            segmentBytes: segmentBytes,
            snapshotID: snapshotID,
            capabilities: capabilities
        )
    }

    /// Builds a snapshot bundle from an already-encoded, already-compressed
    /// payload — the precomputed-snapshot fast path. Skips JSON encoding and
    /// compression entirely; only manifest/segment bookkeeping runs.
    public static func buildFromCompressed(
        compressed: Data,
        compression: WSECompressionAlgorithm,
        uncompressedSize: Int64,
        baseRevision: Int64,
        recordCounts: WSERecordCounts,
        accountScope: String,
        sourceDeviceID: String,
        destinationDeviceID: String,
        createdAt: Date = Date(),
        segmentBytes: Int = WSEConstants.snapshotSegmentBytes,
        snapshotID: String = UUID().uuidString,
        capabilities: [String] = []
    ) throws -> WSESnapshotBundle {
        let checksum = WSESecurity.sha256Hex(compressed)
        return try materialize(
            compressed: compressed,
            compression: compression,
            checksum: checksum,
            uncompressedSize: uncompressedSize,
            baseRevision: baseRevision,
            recordCounts: recordCounts,
            accountScope: accountScope,
            sourceDeviceID: sourceDeviceID,
            destinationDeviceID: destinationDeviceID,
            createdAt: createdAt,
            segmentBytes: segmentBytes,
            snapshotID: snapshotID,
            capabilities: capabilities
        )
    }

    private static func materialize(
        compressed: Data,
        compression: WSECompressionAlgorithm,
        checksum: String? = nil,
        uncompressedSize: Int64? = nil,
        baseRevision: Int64,
        recordCounts: WSERecordCounts,
        accountScope: String,
        sourceDeviceID: String,
        destinationDeviceID: String,
        createdAt: Date,
        segmentBytes: Int,
        snapshotID: String,
        capabilities: [String]
    ) throws -> WSESnapshotBundle {
        let checksum = checksum ?? WSESecurity.sha256Hex(compressed)
        let chunkSize = max(1, segmentBytes)
        var segments: [WSESnapshotSegment] = []
        if compressed.isEmpty {
            let manifest = WSESnapshotManifest(
                snapshotID: snapshotID,
                accountScope: accountScope,
                sourceDeviceID: sourceDeviceID,
                destinationDeviceID: destinationDeviceID,
                createdAt: createdAt,
                baseRevision: baseRevision,
                recordCounts: recordCounts,
                compressedSize: 0,
                uncompressedSize: uncompressedSize ?? 0,
                checksum: checksum,
                compression: compression,
                segmentCount: 1,
                segmentIndex: 0,
                segmentOffset: 0,
                segmentLength: 0,
                segmentChecksum: WSESecurity.sha256Hex(Data()),
                capabilities: capabilities
            )
            segments = [WSESnapshotSegment(index: 0, data: Data(), manifest: manifest)]
            return WSESnapshotBundle(manifest: manifest, compressedData: compressed, segments: segments)
        }
        let segmentCount = (compressed.count + chunkSize - 1) / chunkSize
        guard segmentCount <= WSEConstants.maximumSnapshotSegments else {
            throw WSEError.snapshotTooLarge(Int64(compressed.count))
        }
        for index in 0..<segmentCount {
            let start = index * chunkSize
            let end = min(start + chunkSize, compressed.count)
            let data = compressed.subdata(in: start..<end)
            let manifest = WSESnapshotManifest(
                snapshotID: snapshotID,
                accountScope: accountScope,
                sourceDeviceID: sourceDeviceID,
                destinationDeviceID: destinationDeviceID,
                createdAt: createdAt,
                baseRevision: baseRevision,
                recordCounts: recordCounts,
                compressedSize: Int64(compressed.count),
                uncompressedSize: uncompressedSize ?? 0,
                checksum: checksum,
                compression: compression,
                segmentCount: segmentCount,
                segmentIndex: index,
                segmentOffset: Int64(start),
                segmentLength: Int64(data.count),
                segmentChecksum: WSESecurity.sha256Hex(data),
                capabilities: capabilities
            )
            segments.append(WSESnapshotSegment(index: index, data: data, manifest: manifest))
        }
        let prototype = segments[0].manifest
        return WSESnapshotBundle(manifest: prototype, compressedData: compressed, segments: segments)
    }

    /// Builds a snapshot, writes it to a compressed file and returns the
    /// manifest plus file URL. Uses streaming file compression to keep memory
    /// bounded for large libraries.
    public static func buildFile(
        snapshot: WSESongLibrarySnapshot,
        accountScope: String,
        sourceDeviceID: String,
        destinationDeviceID: String,
        directory: URL,
        compression: WSECompressionAlgorithm = .lzfse,
        snapshotID: String = UUID().uuidString
    ) throws -> (manifest: WSESnapshotManifest, fileURL: URL, jsonBytes: Int64) {
        let clean = snapshot.normalized()
        let jsonURL = directory.appendingPathComponent("snapshot-\(snapshotID).json")
        let compressedURL = directory.appendingPathComponent("snapshot-\(snapshotID).\(compression.rawValue)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = try WSECodec.encode(clean)
        try json.write(to: jsonURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: jsonURL) }
        let sizes = try WSECompression.compressFile(at: jsonURL, to: compressedURL, algorithm: compression)
        let checksum = try WSESecurity.sha256Hex(ofFileAt: compressedURL)
        let manifest = WSESnapshotManifest(
            snapshotID: snapshotID,
            accountScope: accountScope,
            sourceDeviceID: sourceDeviceID,
            destinationDeviceID: destinationDeviceID,
            baseRevision: clean.revision,
            recordCounts: clean.recordCounts,
            compressedSize: sizes.compressedSize,
            uncompressedSize: sizes.uncompressedSize,
            checksum: checksum,
            compression: compression,
            segmentCount: 1,
            segmentIndex: 0,
            segmentOffset: 0,
            segmentLength: sizes.compressedSize,
            segmentChecksum: checksum
        )
        return (manifest, compressedURL, sizes.uncompressedSize)
    }
}

/// Import policy: what the receiving device requires before touching the
/// existing library.
public struct WSESnapshotImportPolicy: Sendable {
    public var supportedProtocolVersion: Int
    public var supportedSchemaVersion: Int
    public var expectedAccountScope: String?
    public var expectedSourceDeviceID: String?
    public var expectedDestinationDeviceID: String?
    public var availableBytes: Int64
    /// False when the capacity APIs returned nothing usable. Unknown capacity
    /// never rejects an import; real filesystem errors surface during staging.
    public var availableBytesReliable: Bool
    public var maximumUncompressedBytes: Int64

    public init(
        supportedProtocolVersion: Int = WSEConstants.protocolVersion,
        supportedSchemaVersion: Int = WSEConstants.schemaVersion,
        expectedAccountScope: String? = nil,
        expectedSourceDeviceID: String? = nil,
        expectedDestinationDeviceID: String? = nil,
        availableBytes: Int64 = Int64.max,
        availableBytesReliable: Bool = true,
        maximumUncompressedBytes: Int64 = WSEConstants.maximumSnapshotBytes
    ) {
        self.supportedProtocolVersion = supportedProtocolVersion
        self.supportedSchemaVersion = supportedSchemaVersion
        self.expectedAccountScope = expectedAccountScope
        self.expectedSourceDeviceID = expectedSourceDeviceID
        self.expectedDestinationDeviceID = expectedDestinationDeviceID
        self.availableBytes = availableBytes
        self.availableBytesReliable = availableBytesReliable
        self.maximumUncompressedBytes = maximumUncompressedBytes
    }
}

/// Validates snapshot manifests, segments and assembled snapshots. Every check
/// runs before the staged library replaces the live one.
public enum WSESnapshotImporter {
    public static func validateManifest(_ manifest: WSESnapshotManifest, policy: WSESnapshotImportPolicy) throws {
        guard manifest.protocolVersion >= WSEConstants.minimumSupportedProtocolVersion,
              manifest.protocolVersion <= policy.supportedProtocolVersion else {
            throw WSEError.snapshotIncompatible("protocol version \(manifest.protocolVersion)")
        }
        guard manifest.schemaVersion >= 1, manifest.schemaVersion <= policy.supportedSchemaVersion else {
            throw WSEError.snapshotIncompatible("schema version \(manifest.schemaVersion)")
        }
        if let expected = policy.expectedAccountScope, !expected.isEmpty, manifest.accountScope != expected {
            throw WSEError.accountMismatch
        }
        if let expected = policy.expectedSourceDeviceID, !expected.isEmpty, manifest.sourceDeviceID != expected {
            throw WSEError.unknownDevice(manifest.sourceDeviceID)
        }
        if let expected = policy.expectedDestinationDeviceID, !expected.isEmpty, manifest.destinationDeviceID != expected {
            throw WSEError.unexpectedDestination(manifest.destinationDeviceID)
        }
        guard manifest.compressedSize >= 0, manifest.uncompressedSize >= 0 else {
            throw WSEError.snapshotMalformed
        }
        guard manifest.uncompressedSize <= policy.maximumUncompressedBytes,
              manifest.uncompressedSize <= WSEConstants.maximumSnapshotBytes else {
            throw WSEError.snapshotTooLarge(manifest.uncompressedSize)
        }
        guard manifest.compressedSize <= WSEConstants.maximumSnapshotBytes else {
            throw WSEError.snapshotTooLarge(manifest.compressedSize)
        }
        guard manifest.segmentCount >= 1, manifest.segmentCount <= WSEConstants.maximumSnapshotSegments else {
            throw WSEError.snapshotIncompatible("segment count \(manifest.segmentCount)")
        }
        guard manifest.segmentIndex >= 0, manifest.segmentIndex < manifest.segmentCount else {
            throw WSEError.snapshotSegmentMismatch(manifest.segmentIndex)
        }
        guard manifest.segmentOffset >= 0, manifest.segmentLength >= 0,
              manifest.segmentOffset + manifest.segmentLength <= manifest.compressedSize else {
            throw WSEError.snapshotSizeMismatch(expected: manifest.compressedSize, actual: manifest.segmentOffset + manifest.segmentLength)
        }
        guard manifest.checksum.count == 64, manifest.segmentChecksum.count == 64 else {
            throw WSEError.snapshotChecksumMismatch
        }
        // Rough storage precondition: the decompressed library plus a margin
        // must fit. Only enforced when capacity was actually measured — an
        // unknown reading must not reject a valid snapshot. The caller still
        // checks exact staging space during commit.
        if policy.availableBytesReliable, policy.availableBytes < manifest.uncompressedSize {
            throw WSEError.insufficientStorage(needed: manifest.uncompressedSize, available: policy.availableBytes)
        }
    }

    public static func validateSegmentData(_ data: Data, manifest: WSESnapshotManifest) throws {
        guard Int64(data.count) == manifest.segmentLength else {
            throw WSEError.snapshotSizeMismatch(expected: manifest.segmentLength, actual: Int64(data.count))
        }
        guard WSESecurity.secureEquals(WSESecurity.sha256Hex(data).lowercased(), manifest.segmentChecksum.lowercased()) else {
            throw WSEError.snapshotChecksumMismatch
        }
    }

    /// Validates and decodes a single-file compressed snapshot.
    public static func decode(
        compressedData: Data,
        manifest: WSESnapshotManifest,
        policy: WSESnapshotImportPolicy
    ) throws -> WSESongLibrarySnapshot {
        try validateManifest(manifest, policy: policy)
        guard manifest.segmentCount == 1, manifest.segmentIndex == 0 else {
            throw WSEError.snapshotIncompatible("segmented snapshot passed as one file")
        }
        guard Int64(compressedData.count) == manifest.compressedSize else {
            throw WSEError.snapshotSizeMismatch(expected: manifest.compressedSize, actual: Int64(compressedData.count))
        }
        try validateSegmentData(compressedData, manifest: manifest)
        guard WSESecurity.secureEquals(WSESecurity.sha256Hex(compressedData).lowercased(), manifest.checksum.lowercased()) else {
            throw WSEError.snapshotChecksumMismatch
        }
        let json = try WSECompression.decompressData(
            compressedData,
            algorithm: manifest.compression,
            maximumSize: Int(min(manifest.uncompressedSize, policy.maximumUncompressedBytes))
        )
        guard Int64(json.count) == manifest.uncompressedSize else {
            throw WSEError.snapshotSizeMismatch(expected: manifest.uncompressedSize, actual: Int64(json.count))
        }
        let decoded: WSESongLibrarySnapshot
        do {
            decoded = try WSECodec.decode(WSESongLibrarySnapshot.self, from: json)
        } catch {
            throw WSEError.snapshotMalformed
        }
        try validateContents(decoded, manifest: manifest)
        return decoded.normalized()
    }

    /// Assembles validated segments into a snapshot. Each segment carries its
    /// own manifest. Checks contiguity, the full checksum, compression,
    /// decoding, counts and relationships.
    public static func assemble(
        segments: [WSESnapshotSegment],
        policy: WSESnapshotImportPolicy
    ) throws -> WSESongLibrarySnapshot {
        guard let prototype = segments.first?.manifest else { throw WSEError.snapshotNotFound }
        try validateManifest(prototype, policy: policy)
        let ordered = segments.sorted { $0.manifest.segmentIndex < $1.manifest.segmentIndex }
        guard ordered.count == prototype.segmentCount else {
            let present = Set(ordered.map(\.manifest.segmentIndex))
            for index in 0..<prototype.segmentCount where !present.contains(index) {
                throw WSEError.snapshotSegmentMissing(index)
            }
            throw WSEError.snapshotMalformed
        }
        var compressed = Data()
        compressed.reserveCapacity(Int(prototype.compressedSize))
        var offset: Int64 = 0
        for (position, segment) in ordered.enumerated() {
            let manifest = segment.manifest
            guard manifest.segmentIndex == position else { throw WSEError.snapshotSegmentMismatch(position) }
            guard manifest.snapshotID == prototype.snapshotID,
                  manifest.checksum == prototype.checksum,
                  manifest.compressedSize == prototype.compressedSize,
                  manifest.uncompressedSize == prototype.uncompressedSize,
                  manifest.segmentCount == prototype.segmentCount,
                  manifest.baseRevision == prototype.baseRevision,
                  manifest.accountScope == prototype.accountScope,
                  manifest.sourceDeviceID == prototype.sourceDeviceID,
                  manifest.destinationDeviceID == prototype.destinationDeviceID else {
                throw WSEError.snapshotSegmentMismatch(position)
            }
            guard manifest.segmentOffset == offset else { throw WSEError.snapshotSegmentMismatch(position) }
            try validateSegmentData(segment.data, manifest: manifest)
            compressed.append(segment.data)
            offset += Int64(segment.data.count)
        }
        guard Int64(compressed.count) == prototype.compressedSize else {
            throw WSEError.snapshotSizeMismatch(expected: prototype.compressedSize, actual: Int64(compressed.count))
        }
        guard WSESecurity.secureEquals(WSESecurity.sha256Hex(compressed).lowercased(), prototype.checksum.lowercased()) else {
            throw WSEError.snapshotChecksumMismatch
        }
        let json = try WSECompression.decompressData(
            compressed,
            algorithm: prototype.compression,
            maximumSize: Int(min(prototype.uncompressedSize, policy.maximumUncompressedBytes))
        )
        guard Int64(json.count) == prototype.uncompressedSize else {
            throw WSEError.snapshotSizeMismatch(expected: prototype.uncompressedSize, actual: Int64(json.count))
        }
        let decoded: WSESongLibrarySnapshot
        do {
            decoded = try WSECodec.decode(WSESongLibrarySnapshot.self, from: json)
        } catch {
            throw WSEError.snapshotMalformed
        }
        try validateContents(decoded, manifest: prototype)
        return decoded.normalized()
    }

    public static func validateSegment(_ data: Data, manifest: WSESnapshotManifest, policy: WSESnapshotImportPolicy) throws {
        try validateManifest(manifest, policy: policy)
        try validateSegmentData(data, manifest: manifest)
    }

    /// Validates record counts and relationships on the decoded snapshot.
    public static func validateContents(_ snapshot: WSESongLibrarySnapshot, manifest: WSESnapshotManifest) throws {
        let clean = snapshot.normalized()
        guard clean.revision == manifest.baseRevision else {
            throw WSEError.snapshotRecordMismatch("revision")
        }
        guard clean.recordCounts == manifest.recordCounts else {
            throw WSEError.snapshotRecordMismatch("record counts")
        }
        let songIDs = Set(clean.songs.map(\.id))
        guard songIDs.count == clean.songs.count else {
            throw WSEError.snapshotRecordMismatch("duplicate song ids")
        }
        let playlistIDs = Set(clean.playlists.map(\.id))
        for playlist in clean.playlists {
            for songID in playlist.songIDs where !songIDs.contains(songID) {
                throw WSEError.snapshotRecordMismatch("playlist \(playlist.id) references missing song")
            }
        }
        for folder in clean.folders {
            for playlistID in folder.playlistIDs where !playlistIDs.contains(playlistID) {
                throw WSEError.snapshotRecordMismatch("folder \(folder.id) references missing playlist")
            }
        }
        for favorite in clean.favoriteSongIDs where !songIDs.contains(favorite) {
            throw WSEError.snapshotRecordMismatch("favorite references missing song")
        }
    }
}
