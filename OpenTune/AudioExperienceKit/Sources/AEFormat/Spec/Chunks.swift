import Foundation
import AEFoundation
import CAERuntime

// MARK: - FourCC registry

/// The chunk identifiers defined by AEBF v1.
public enum AEFourCC {
    public static let prov = "PROV"
    public static let strm = "STRM"
    public static let seek = "SEEK"
    public static let sync = "SYNC"
    public static let mdat = "MDAT"
    public static let stem = "STEM"
    public static let aobj = "AOBJ"
    public static let otml = "OTML"
    public static let acst = "ACST"
    public static let loud = "LOUD"
    public static let anly = "ANLY"
    public static let trns = "TRNS"
    public static let lyrc = "LYRC"
    public static let ltrn = "LTRN"
    public static let artw = "ARTW"
    public static let rsfe = "RSFE"
    public static let mrkl = "MRKL"
    public static let xmet = "XMET"
    public static let foot = "FOOT"

    /// Chunks a reader must understand to play the file faithfully.
    public static let critical: Set<String> = [prov, strm, sync, mdat]

    public static let known: Set<String> = [
        prov, strm, seek, sync, mdat, stem, aobj, otml, acst, loud,
        anly, trns, lyrc, ltrn, artw, rsfe, mrkl, xmet, foot,
    ]

    public static func isKnown(_ code: String) -> Bool { known.contains(code) }
    public static func isCritical(_ code: String) -> Bool { critical.contains(code) }

    public static func validate(_ code: String) throws(AEError) {
        guard code.utf8.count == 4, code.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) else {
            throw .malformed("Invalid FourCC \(code.debugDescription).")
        }
    }
}

// MARK: - Chunk flags

/// Per-chunk capability bits (the `chunkFlags` field).
public struct AEChunkFlags: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let critical = AEChunkFlags(rawValue: 1 << 0)
    public static let compressed = AEChunkFlags(rawValue: 1 << 1)
    public static let hasMerkleLeaf = AEChunkFlags(rawValue: 1 << 2)
    public static let fecProtected = AEChunkFlags(rawValue: 1 << 3)
    public static let streamFragment = AEChunkFlags(rawValue: 1 << 4)
}

// MARK: - Framing

/// A decoded chunk header. The payload lives in the container data and is addressed by the record.
public struct AEChunkHeader: Sendable, Hashable {
    public static let headerByteCount = 20

    public var fourCC: String
    public var flags: AEChunkFlags
    public var payloadLength: UInt64
    public var sequenceID: UInt32

    public init(fourCC: String, flags: AEChunkFlags = [], payloadLength: UInt64, sequenceID: UInt32) {
        self.fourCC = fourCC
        self.flags = flags
        self.payloadLength = payloadLength
        self.sequenceID = sequenceID
    }
}

/// The location of one chunk inside the container, as recorded by the index.
public struct AEChunkIndexEntry: Codable, Sendable, Hashable {
    public var fourCC: String
    public var byteOffset: UInt64
    public var totalLength: UInt64
    public var sequenceID: UInt32

    public init(fourCC: String, byteOffset: UInt64, totalLength: UInt64, sequenceID: UInt32) {
        self.fourCC = fourCC
        self.byteOffset = byteOffset
        self.totalLength = totalLength
        self.sequenceID = sequenceID
    }
}

// MARK: - CRC-32C helpers

public enum AECRC32C {
    public static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            ae_crc32c(buffer.baseAddress, buffer.count)
        }
    }

    /// The chunk CRC covers the 20-byte header fields and the payload, excluding padding.
    static func chunk(
        fourCC: String,
        flags: AEChunkFlags,
        payloadLength: UInt64,
        sequenceID: UInt32,
        payload: Data
    ) -> UInt32 {
        var context = ae_crc32c_ctx()
        ae_crc32c_init(&context)
        var header = AEBinaryWriter(capacity: AEChunkHeader.headerByteCount)
        header.writeFourCC(fourCC)
        header.writeUInt32(flags.rawValue)
        header.writeUInt64(payloadLength)
        header.writeUInt32(sequenceID)
        header.data.withUnsafeBytes { buffer in
            ae_crc32c_update(&context, buffer.baseAddress, buffer.count)
        }
        payload.withUnsafeBytes { buffer in
            ae_crc32c_update(&context, buffer.baseAddress, buffer.count)
        }
        return ae_crc32c_final(&context)
    }
}

// MARK: - Chunk sizing

enum AEChunkFraming {
    /// Total on-disk size of a chunk, including header, padding and trailing CRC, rounded to 8 bytes.
    static func totalLength(payloadLength: Int) -> Int {
        let unpadded = AEChunkHeader.headerByteCount + payloadLength + 4
        let remainder = unpadded % 8
        return remainder == 0 ? unpadded : unpadded + (8 - remainder)
    }

    static func paddingLength(payloadLength: Int) -> Int {
        totalLength(payloadLength: payloadLength) - AEChunkHeader.headerByteCount - payloadLength - 4
    }
}

// MARK: - Chunk payload codec primitives

enum AEChunkIO {
    static func string(_ writer: inout AEBinaryWriter, _ value: String) throws(AEError) {
        let bytes = Array(value.utf8)
        guard bytes.count <= Int(UInt16.max) else {
            throw .limit("String field exceeds 65535 bytes.")
        }
        writer.writeUInt16(UInt16(bytes.count))
        writer.write(bytes)
    }

    static func readString(_ reader: inout AEBinaryReader, maxBytes: Int = 1 << 20) throws(AEError) -> String {
        let length = Int(try reader.readUInt16())
        guard length <= maxBytes else {
            throw .limit("String field of \(length) bytes exceeds the \(maxBytes) byte cap.")
        }
        let bytes = try reader.readBytes(length)
        guard let value = String(bytes: bytes, encoding: .utf8) else {
            throw .malformed("String field is not valid UTF-8.")
        }
        return value
    }

    static func optionalUInt64(_ value: UInt64?) -> UInt64 { value ?? .max }
    static func readOptionalUInt64(_ value: UInt64) -> UInt64? { value == .max ? nil : value }
    static func optionalInt64(_ value: Int64?) -> Int64 { value ?? .min }
    static func readOptionalInt64(_ value: Int64) -> Int64? { value == .min ? nil : value }
}
