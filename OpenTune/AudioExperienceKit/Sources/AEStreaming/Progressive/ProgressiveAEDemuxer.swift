import Foundation
import AEFoundation
import AEFormat

// MARK: - State

/// The knowledge accumulated so far from a partially downloaded `.ae` container.
public struct AEProgressiveSnapshot: Sendable, Hashable {
    public var header: AESuperblockHeader?
    public var streams: [AEStreamInfo]
    public var seekTable: [AESeekEntry]
    public var packets: [AEAudioPacket]
    public var chunkCount: Int
    public var parsedBytes: Int
    public var isComplete: Bool
    public var unknownChunks: [String]

    public init(
        header: AESuperblockHeader? = nil,
        streams: [AEStreamInfo] = [],
        seekTable: [AESeekEntry] = [],
        packets: [AEAudioPacket] = [],
        chunkCount: Int = 0,
        parsedBytes: Int = 0,
        isComplete: Bool = false,
        unknownChunks: [String] = []
    ) {
        self.header = header
        self.streams = streams
        self.seekTable = seekTable
        self.packets = packets
        self.chunkCount = chunkCount
        self.parsedBytes = parsedBytes
        self.isComplete = isComplete
        self.unknownChunks = unknownChunks
    }

    public var leadingStream: AEStreamInfo? { streams.first }
    public var totalPacketFrames: UInt64 { packets.reduce(0) { $0 + UInt64($1.frameCount) } }
}

/// Demuxes an `.ae` container from a growing prefix of its bytes.
///
/// The demuxer parses the 64-byte superblock as soon as it is available, then every complete chunk,
/// and never guesses. When a chunk is incomplete it reports exactly which byte range it still needs.
/// Truncated input is an error at `finish()`; partial playback reads only complete, CRC-verified
/// chunks.
public actor AEProgressiveAEDemuxer {
    private var buffer = Data()
    private var chunkOffset = AESuperblockHeader.byteCount
    private var snapshot = AEProgressiveSnapshot()
    private var sawFooter = false

    public init() {
        buffer.reserveCapacity(1 << 20)
    }

    // MARK: Ingest

    /// Appends the next contiguous bytes. Duplicate or out-of-order appends are rejected.
    public func append(_ data: Data) throws(AEError) {
        guard !data.isEmpty else { return }
        guard buffer.count <= Int(AELimits.maximumContainerFileBytes) - data.count else {
            throw .limit("The progressive stream exceeds the maximum container size.")
        }
        buffer.append(data)
        try parse()
    }

    /// Marks the download complete. Throws when the received prefix is not a complete container.
    public func finish(expectedLength: Int? = nil) throws(AEError) -> AEProgressiveSnapshot {
        try parse()
        if let expectedLength, buffer.count < expectedLength {
            throw AEError(
                code: .malformedContainer,
                message: "The container ended early: \(buffer.count) of \(expectedLength) bytes.",
                context: ["received": "\(buffer.count)", "expected": "\(expectedLength)"]
            )
        }
        if chunkOffset < buffer.count {
            throw AEError(
                code: .malformedContainer,
                message: "Truncated chunk at byte \(chunkOffset) of \(buffer.count).",
                context: ["offset": "\(chunkOffset)"]
            )
        }
        if snapshot.header?.hasFooter == true, !sawFooter {
            throw .malformed("The container declares a footer that was not received.")
        }
        snapshot.isComplete = true
        snapshot.parsedBytes = buffer.count
        return snapshot
    }

    // MARK: Queries

    public func current() -> AEProgressiveSnapshot {
        snapshot
    }

    public func packets(forStream streamID: UInt16) -> [AEAudioPacket] {
        snapshot.packets.filter { $0.streamID == streamID }
    }

    public var receivedByteCount: Int { buffer.count }

    /// The range needed to finish the chunk currently being parsed, or a lookahead window when the
    /// next chunk header is not yet available.
    public func missingRange(lookahead: Int64 = 512 * 1024) -> ClosedRange<Int64>? {
        guard snapshot.header != nil else {
            if buffer.count >= AESuperblockHeader.byteCount { return nil }
            return Int64(buffer.count)...Int64(AESuperblockHeader.byteCount - 1)
        }
        if sawFooter { return nil }
        if chunkOffset + AEChunkHeader.headerByteCount > buffer.count {
            let end = Int64(buffer.count) + lookahead
            guard end >= Int64(buffer.count) else { return nil }
            return Int64(buffer.count)...(end - 1)
        }
        if let size = pendingChunkTotalLength() {
            let end = chunkOffset + size
            if end > buffer.count {
                return Int64(buffer.count)...(Int64(end) - 1)
            }
            return nil
        }
        return nil
    }

    /// Nearest seek-table entry at or before a superclock tick.
    public func seekEntry(forTick tick: Int64) -> AESeekEntry? {
        AEContainerReader.seekEntry(in: snapshot.seekTable, forTick: tick)
    }

    /// First packet at or after a sample position, using the seek table when present.
    public func packet(atOrAfterSample sample: UInt64, streamID: UInt16? = nil) -> AEAudioPacket? {
        let candidates = snapshot.packets
            .filter { packet in streamID.map { $0 == packet.streamID } ?? true }
            .sorted { $0.sampleStart < $1.sampleStart }
        return candidates.first { $0.sampleStart >= sample }
    }

    /// All CRC-verified packets, in file order.
    public func allPackets() -> [AEAudioPacket] { snapshot.packets }

    // MARK: Parsing

    private func pendingChunkTotalLength() -> Int? {
        guard chunkOffset + AEChunkHeader.headerByteCount <= buffer.count else { return nil }
        guard let fields = try? readChunkHeader(at: chunkOffset) else { return nil }
        return fields.totalLength
    }

    private struct ChunkFields {
        var fourCC: String
        var flags: AEChunkFlags
        var payloadLength: UInt64
        var sequenceID: UInt32
        var payloadStart: Int
        var totalLength: Int
    }

    private func readChunkHeader(at offset: Int) throws(AEError) -> ChunkFields {
        var reader = try AEBinaryReader(data: buffer, offset: offset)
        let fourCC = try reader.readFourCC()
        try AEFourCC.validate(fourCC)
        let flags = AEChunkFlags(rawValue: try reader.readUInt32())
        let payloadLength = try reader.readUInt64()
        let sequenceID = try reader.readUInt32()
        guard payloadLength <= UInt64(AELimits.maximumChunkPayloadBytes), payloadLength <= UInt64(Int.max) else {
            throw .limit("Chunk \(fourCC) payload exceeds the cap.")
        }
        let length = Int(payloadLength)
        let unpadded = AEChunkHeader.headerByteCount + length + 4
        let remainder = unpadded % 8
        let total = remainder == 0 ? unpadded : unpadded + (8 - remainder)
        return ChunkFields(
            fourCC: fourCC,
            flags: flags,
            payloadLength: payloadLength,
            sequenceID: sequenceID,
            payloadStart: offset + AEChunkHeader.headerByteCount,
            totalLength: total
        )
    }

    private func parse() throws(AEError) {
        if snapshot.header == nil {
            guard buffer.count >= AESuperblockHeader.byteCount else { return }
            let header = try AESuperblockHeader.decode(from: buffer)
            snapshot.header = header
            snapshot.chunkCount = 0
        }

        while chunkOffset < buffer.count, !sawFooter {
            let headerEnd = chunkOffset + AEChunkHeader.headerByteCount
            guard headerEnd <= buffer.count else { return }
            let fields = try readChunkHeader(at: chunkOffset)
            let total = fields.totalLength
            guard total > 0 else { throw .malformed("Chunk \(fields.fourCC) has an invalid length.") }
            guard total <= buffer.count - chunkOffset else { return }

            if !AEFourCC.isKnown(fields.fourCC) {
                if fields.flags.contains(.critical) || AEFourCC.isCritical(fields.fourCC) {
                    throw .unsupported("Unknown critical chunk \(fields.fourCC).")
                }
                snapshot.unknownChunks.append(fields.fourCC)
            }

            let payload = buffer.subdata(in: (buffer.startIndex + fields.payloadStart)..<(buffer.startIndex + fields.payloadStart + Int(fields.payloadLength)))
            try verifyCRC(fields: fields, at: chunkOffset, payload: payload)

            switch fields.fourCC {
            case AEFourCC.strm:
                snapshot.streams = try AEChunkCodec.decodeStreams(payload)
            case AEFourCC.seek:
                let decoded = try AEChunkCodec.decodeSeekTable(payload)
                snapshot.seekTable = decoded.seeks
            case AEFourCC.mdat:
                let packets = try AEChunkCodec.decodePackets(payload)
                snapshot.packets.append(contentsOf: packets)
            case AEFourCC.foot:
                sawFooter = true
            default:
                break
            }

            snapshot.chunkCount += 1
            guard snapshot.chunkCount <= AELimits.maximumChunkCount else {
                throw .limit("Chunk count exceeds \(AELimits.maximumChunkCount).")
            }
            chunkOffset += total
            snapshot.parsedBytes = chunkOffset
        }
        snapshot.isComplete = sawFooter
    }

    private func verifyCRC(fields: ChunkFields, at offset: Int, payload: Data) throws(AEError) {
        let paddingStart = fields.payloadStart + Int(fields.payloadLength)
        let unpadded = AEChunkHeader.headerByteCount + Int(fields.payloadLength) + 4
        let remainder = unpadded % 8
        let padding = remainder == 0 ? 0 : 8 - remainder
        if padding > 0 {
            for index in 0..<padding where buffer[buffer.startIndex + paddingStart + index] != 0 {
                throw .malformed("Chunk \(fields.fourCC) has non-zero padding.")
            }
        }
        let crcOffset = paddingStart + padding
        var reader = try AEBinaryReader(data: buffer, offset: crcOffset)
        let stored = try reader.readUInt32()

        var headerBytes = AEBinaryWriter(capacity: AEChunkHeader.headerByteCount)
        headerBytes.writeFourCC(fields.fourCC)
        headerBytes.writeUInt32(fields.flags.rawValue)
        headerBytes.writeUInt64(fields.payloadLength)
        headerBytes.writeUInt32(fields.sequenceID)
        var covered = headerBytes.data
        covered.append(payload)
        let computed = AECRC32C.checksum(covered)
        guard stored == computed else {
            throw AEError(
                code: .integrityFailure,
                message: "Chunk \(fields.fourCC) CRC mismatch at byte \(offset).",
                context: ["offset": "\(offset)"]
            )
        }
    }
}

// MARK: - Seek helper

extension AEContainerReader {
    /// Binary search for the nearest seek entry at or before a tick.
    public static func seekEntry(in table: [AESeekEntry], forTick tick: Int64) -> AESeekEntry? {
        guard !table.isEmpty else { return nil }
        var low = 0
        var high = table.count - 1
        var best: AESeekEntry?
        while low <= high {
            let middle = (low + high) / 2
            let entry = table[middle]
            if entry.tick <= tick {
                best = entry
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best ?? table.first
    }
}
