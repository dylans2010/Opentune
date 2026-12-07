import Foundation
import AEFoundation

// MARK: - Reader

/// A bounds-checked, progressive `AEBF v1` demuxer.
///
/// Parsing never trusts a length before checking it against the remaining bytes. Every chunk CRC is
/// verified. Unknown ancillary chunks are skipped; unknown critical chunks reject the file.
public struct AEContainerReader: Sendable {
    public let data: Data
    public let header: AESuperblockHeader
    public let contents: AEContainerContents

    public init(data: Data, verifyMerkle: Bool = true) throws(AEError) {
        guard data.count >= AESuperblockHeader.byteCount else {
            throw .malformed("File is shorter than an AEBF superblock.")
        }
        guard Int64(data.count) <= AELimits.maximumContainerFileBytes else {
            throw .limit("File exceeds the maximum container size.")
        }
        let header = try AESuperblockHeader.decode(from: data)
        self.data = data
        self.header = header

        var offset = AESuperblockHeader.byteCount
        var chunkCount = 0
        var chunkIndex: [AEChunkIndexEntry] = []
        var provenance: AESourceProvenance?
        var streams: [AEStreamInfo] = []
        var stems: [AEStemDescriptor] = []
        var objects: [AESpatialObjectDescriptor] = []
        var automation: [AEObjectAutomation] = []
        var acoustic: AEAcousticEnvironment?
        var loudness: AELoudnessDescriptor?
        var analysis: AEAnalysisPayload?
        var transition: AETransitionCueDescriptor?
        var lyrics: [AETimedLyricLine] = []
        var translations: [String: [AETimedLyricLine]] = [:]
        var artwork: AEArtworkDescriptor?
        var metadata: [String: AEMetadataValue] = [:]
        var packets: [AEAudioPacket] = []
        var merkleTree: AEMerkleTree?
        var unknown: [String] = []
        var seekChunks: [AEChunkIndexEntry] = []
        var seekTable: [AESeekEntry] = []
        var footOffset: Int?
        var footPayload: Data?

        while offset < data.count {
            chunkCount += 1
            guard chunkCount <= AELimits.maximumChunkCount else {
                throw .limit("Chunk count exceeds \(AELimits.maximumChunkCount).")
            }
            guard let scanned = try AEContainerScanner.scanChunk(in: data, at: offset, verifyCRC: true) else {
                throw .malformed("Truncated chunk header at offset \(offset).")
            }
            let chunk = scanned
            chunkIndex.append(AEChunkIndexEntry(
                fourCC: chunk.fourCC,
                byteOffset: UInt64(chunk.offset),
                totalLength: UInt64(chunk.totalLength),
                sequenceID: chunk.sequenceID
            ))
            if !AEFourCC.isKnown(chunk.fourCC) {
                if chunk.flags.contains(.critical) || AEFourCC.isCritical(chunk.fourCC) {
                    throw .unsupported("Unknown critical chunk \(chunk.fourCC).")
                }
                unknown.append(chunk.fourCC)
            }

            switch chunk.fourCC {
            case AEFourCC.foot:
                footOffset = chunk.offset
                footPayload = chunk.payload
            case AEFourCC.prov:
                provenance = try AEChunkCodec.decodeProvenance(chunk.payload)
            case AEFourCC.strm:
                streams = try AEChunkCodec.decodeStreams(chunk.payload)
            case AEFourCC.stem:
                stems = try AEChunkCodec.decodeStems(chunk.payload)
            case AEFourCC.aobj:
                objects = try AEChunkCodec.decodeObjects(chunk.payload)
            case AEFourCC.otml:
                automation = try AEChunkCodec.decodeAutomation(chunk.payload)
            case AEFourCC.acst:
                acoustic = try AEChunkCodec.decodeAcoustic(chunk.payload)
            case AEFourCC.loud:
                loudness = try AEChunkCodec.decodeLoudness(chunk.payload)
            case AEFourCC.anly:
                analysis = try AEChunkCodec.decodeAnalysis(chunk.payload)
            case AEFourCC.trns:
                transition = try AEChunkCodec.decodeTransition(chunk.payload)
            case AEFourCC.lyrc:
                lyrics = try AEChunkCodec.decodeLyrics(chunk.payload)
            case AEFourCC.ltrn:
                translations = try Self.decodeTranslations(chunk.payload)
            case AEFourCC.artw:
                artwork = try AEChunkCodec.decodeArtwork(chunk.payload)
            case AEFourCC.xmet:
                for (key, value) in try AEChunkCodec.decodeMetadata(chunk.payload) {
                    metadata[key] = value
                }
            case AEFourCC.mdat:
                packets.append(contentsOf: try AEChunkCodec.decodePackets(chunk.payload))
            case AEFourCC.mrkl:
                merkleTree = try AEMerkleChunkVerifier.decode(chunk.payload)
            case AEFourCC.seek:
                let decoded = try AEChunkCodec.decodeSeekTable(chunk.payload)
                seekChunks = decoded.chunks
                seekTable = decoded.seeks
            case AEFourCC.sync, AEFourCC.rsfe:
                break
            default:
                if AEFourCC.isCritical(chunk.fourCC) {
                    throw .unsupported("Unhandled critical chunk \(chunk.fourCC).")
                }
            }

            offset = chunk.offset + chunk.totalLength
            if chunk.fourCC == AEFourCC.foot { break }
        }

        if offset < data.count {
            let trailing = Data(data[(data.startIndex + offset)...])
            guard trailing.allSatisfy({ $0 == 0 }) else {
                throw .malformed("Unexpected trailing bytes after the footer.")
            }
        }

        guard chunkCount > 0 else { throw .malformed("Container contains no chunks.") }
        if header.layoutProfile != .sidecarOnly {
            guard !packets.isEmpty || streams.isEmpty else {
                throw .malformed("Container declares streams but contains no audio data.")
            }
        }
        guard streams.count <= AELimits.maximumStreamCount else { throw .limit("Too many streams.") }
        guard objects.count <= AELimits.maximumObjectCount else { throw .limit("Too many objects.") }

        if let merkleTree, verifyMerkle {
            if let mismatch = AEMerkleChunkVerifier.verify(packetData: packets.map(\.data), tree: merkleTree) {
                throw AEError(
                    code: .integrityFailure,
                    message: "Merkle verification failed at packet \(mismatch)."
                )
            }
        }

        if header.hasFooter, footPayload == nil {
            throw .malformed("Container header declares a footer that is missing (truncated file).")
        }

        var hasFooter = false
        if let footPayload, let footOffset {
            let footer = try AEChunkCodec.decodeFooter(footPayload)
            hasFooter = true
            guard footer.totalFileSize == UInt64(data.count) else {
                throw AEError(
                    code: .integrityFailure,
                    message: "Footer file size \(footer.totalFileSize) does not match \(data.count)."
                )
            }
            guard footer.tocOffset == header.primaryTocOffset else {
                throw AEError(code: .integrityFailure, message: "Footer TOC offset does not match the header.")
            }
            let digestRegion = Data(data[data.startIndex..<(data.startIndex + footOffset)])
            let digest = AESHA256.digest(digestRegion)
            guard digest == footer.digest else {
                throw AEError(code: .integrityFailure, message: "Whole-file digest mismatch.")
            }
        }

        if !seekChunks.isEmpty {
            for entry in seekChunks {
                guard entry.byteOffset % 8 == 0, entry.byteOffset >= UInt64(AESuperblockHeader.byteCount) else {
                    throw .malformed("Seek index contains an invalid chunk offset.")
                }
                guard entry.byteOffset < UInt64(data.count) else {
                    throw .malformed("Seek index points past the end of the file.")
                }
            }
        }

        let sortedSeeks = seekTable.sorted { $0.tick < $1.tick }
        contents = AEContainerContents(
            header: header,
            provenance: provenance,
            streams: streams,
            stems: stems,
            objects: objects,
            automation: automation,
            acoustic: acoustic,
            loudness: loudness,
            analysis: analysis,
            transition: transition,
            lyrics: lyrics,
            translations: translations,
            artwork: artwork,
            metadata: metadata,
            packets: packets,
            chunkIndex: chunkIndex,
            seekTable: sortedSeeks,
            hasFooter: hasFooter,
            merkleRoot: merkleTree?.root,
            merkleVerified: merkleTree != nil && verifyMerkle,
            unknownChunks: unknown
        )
    }

    public init(contentsOf url: URL, verifyMerkle: Bool = true) throws(AEError) {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw .io("Unable to read the container.", url: url)
        }
        try self.init(data: data, verifyMerkle: verifyMerkle)
    }

    // MARK: Access

    public func packets(forStream streamID: UInt16) -> [AEAudioPacket] {
        contents.packets(forStream: streamID)
    }

    public var streams: [AEStreamInfo] { contents.streams }
    public var provenance: AESourceProvenance? { contents.provenance }

    /// Nearest seek entry at or before `tick`, via binary search (O(log N)).
    public func seekEntry(forTick tick: Int64) -> AESeekEntry? {
        let table = contents.seekTable
        guard !table.isEmpty else { return nil }
        var low = 0
        var high = table.count - 1
        var result: AESeekEntry?
        while low <= high {
            let middle = (low + high) / 2
            if table[middle].tick <= tick {
                result = table[middle]
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return result
    }

    /// Nearest packet whose start is at or before `frame` on the given stream.
    public func packet(forStream streamID: UInt16, frame: UInt64) -> AEAudioPacket? {
        let streamPackets = contents.packets(forStream: streamID)
        guard !streamPackets.isEmpty else { return nil }
        var low = 0
        var high = streamPackets.count - 1
        var result: AEAudioPacket?
        while low <= high {
            let middle = (low + high) / 2
            if streamPackets[middle].sampleStart <= frame {
                result = streamPackets[middle]
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return result
    }

    /// Raw payload of the first chunk with this FourCC.
    public func payload(forFourCC fourCC: String) throws(AEError) -> Data? {
        guard let entry = contents.chunkIndex.first(where: { $0.fourCC == fourCC }) else { return nil }
        let offset = Int(entry.byteOffset)
        guard let chunk = try AEContainerScanner.scanChunk(in: data, at: offset, verifyCRC: true) else {
            return nil
        }
        return chunk.payload
    }

    private static func decodeTranslations(_ payload: Data) throws(AEError) -> [String: [AETimedLyricLine]] {
        var reader = try AEBinaryReader(data: payload)
        let count = Int(try reader.readUInt16())
        guard count <= 64 else { throw .limit("Too many lyric translations.") }
        var output: [String: [AETimedLyricLine]] = [:]
        for _ in 0..<count {
            let locale = try AEChunkIO.readString(&reader)
            let length = Int(try reader.readUInt32())
            guard length <= reader.remaining else { throw .malformed("Translation exceeds payload.") }
            let data = try reader.readData(length)
            output[locale] = try AEChunkCodec.decodeLyrics(data)
        }
        return output
    }
}

// MARK: - Scanner

/// A chunk located inside a byte buffer.
struct AEScannedChunk: Sendable {
    var fourCC: String
    var flags: AEChunkFlags
    var payloadLength: UInt64
    var sequenceID: UInt32
    var offset: Int
    var payload: Data
    var totalLength: Int
}

enum AEContainerScanner {
    /// Reads one chunk at `offset`, validating framing, bounds and (optionally) the CRC.
    static func scanChunk(in data: Data, at offset: Int, verifyCRC: Bool) throws(AEError) -> AEScannedChunk? {
        guard offset >= 0, offset % 8 == 0 else {
            throw .malformed("Chunk offset \(offset) is not 8-byte aligned.")
        }
        let headerEnd = offset + AEChunkHeader.headerByteCount
        guard headerEnd <= data.count else { return nil }

        var reader = try AEBinaryReader(data: data, offset: offset)
        let fourCC = try reader.readFourCC()
        try AEFourCC.validate(fourCC)
        let flags = AEChunkFlags(rawValue: try reader.readUInt32())
        let payloadLength = try reader.readUInt64()
        let sequenceID = try reader.readUInt32()

        guard payloadLength <= UInt64(AELimits.maximumChunkPayloadBytes) else {
            throw .limit("Chunk \(fourCC) payload \(payloadLength) exceeds the cap.")
        }
        guard payloadLength <= UInt64(Int.max) else {
            throw .limit("Chunk \(fourCC) payload length overflows this platform.")
        }
        let length = Int(payloadLength)
        let payloadStart = headerEnd
        guard payloadStart <= data.count, length <= data.count - payloadStart else {
            throw .malformed("Chunk \(fourCC) payload extends past the end of the file.")
        }
        let total = AEChunkFraming.totalLength(payloadLength: length)
        guard total <= data.count - offset else {
            throw .malformed("Chunk \(fourCC) is truncated (needs \(total) bytes, has \(data.count - offset)).")
        }

        let payload = Data(data[(data.startIndex + payloadStart)..<(data.startIndex + payloadStart + length)])
        let padding = AEChunkFraming.paddingLength(payloadLength: length)
        let paddingStart = payloadStart + length
        if padding > 0 {
            for index in 0..<padding where data[data.startIndex + paddingStart + index] != 0 {
                throw .malformed("Chunk \(fourCC) has non-zero padding.")
            }
        }
        let crcOffset = paddingStart + padding
        var crcReader = try AEBinaryReader(data: data, offset: crcOffset)
        let storedCRC = try crcReader.readUInt32()

        if verifyCRC {
            let computed = AECRC32C.chunk(
                fourCC: fourCC,
                flags: flags,
                payloadLength: payloadLength,
                sequenceID: sequenceID,
                payload: payload
            )
            guard storedCRC == computed else {
                throw AEError(
                    code: .integrityFailure,
                    message: String(
                        format: "Chunk %@ CRC mismatch at offset %d (stored 0x%08X, computed 0x%08X).",
                        fourCC, offset, storedCRC, computed
                    )
                )
            }
        }

        return AEScannedChunk(
            fourCC: fourCC,
            flags: flags,
            payloadLength: payloadLength,
            sequenceID: sequenceID,
            offset: offset,
            payload: payload,
            totalLength: total
        )
    }

    /// Walks chunk headers without verifying CRCs; used by repair and diagnostics.
    static func scanChunkHeaders(in data: Data) -> [AEChunkHeaderRecord] {
        var records: [AEChunkHeaderRecord] = []
        var offset = AESuperblockHeader.byteCount
        while offset + AEChunkHeader.headerByteCount <= data.count {
            var reader: AEBinaryReader
            do {
                reader = try AEBinaryReader(data: data, offset: offset)
            } catch { break }
            let fourCC: String
            let flags: UInt32
            let length: UInt64
            let sequence: UInt32
            do {
                fourCC = try reader.readFourCC()
                try AEFourCC.validate(fourCC)
                flags = try reader.readUInt32()
                length = try reader.readUInt64()
                sequence = try reader.readUInt32()
            } catch { break }
            guard length <= UInt64(AELimits.maximumChunkPayloadBytes), length <= UInt64(Int.max) else { break }
            let total = AEChunkFraming.totalLength(payloadLength: Int(length))
            guard total <= data.count - offset else { break }
            records.append(AEChunkHeaderRecord(
                fourCC: fourCC,
                flags: AEChunkFlags(rawValue: flags),
                payloadLength: length,
                sequenceID: sequence,
                offset: offset,
                totalLength: total
            ))
            offset += total
            if fourCC == AEFourCC.foot { break }
        }
        return records
    }
}

struct AEChunkHeaderRecord: Sendable {
    var fourCC: String
    var flags: AEChunkFlags
    var payloadLength: UInt64
    var sequenceID: UInt32
    var offset: Int
    var totalLength: Int
}
