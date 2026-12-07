import Foundation
import AEFoundation

/// Reads the FLAC STREAMINFO block. Decoding itself is performed by `AppleLosslessDecoder` through
/// the platform's ExtAudioFile converter, which is the path verified bit-exactly by tests.
public enum FLACDecoder {
    public struct StreamInfo: Sendable, Hashable {
        public var sampleRate: Double
        public var channelCount: Int
        public var bitsPerSample: Int
        public var totalSamples: Int?
        public var minimumBlockSize: Int
        public var maximumBlockSize: Int
        public var md5: [UInt8]
    }

    public static func inspect(_ data: Data) throws(AEError) -> StreamInfo {
        var reader = try ByteCursor(data: data)
        guard try reader.fourCC() == "fLaC" else {
            throw .unsupported("Not a native FLAC stream (Ogg FLAC is not supported).")
        }
        var info: StreamInfo?
        var isLast = false
        while !isLast {
            let header = try reader.byte()
            isLast = header & 0x80 != 0
            let type = Int(header & 0x7F)
            let length = try reader.uint24()
            let payload = try reader.bytes(length)
            if type == 0 { info = try parseStreamInfo(payload) }
        }
        guard let info else { throw .malformed("FLAC stream has no STREAMINFO block.") }
        return info
    }

    private static func parseStreamInfo(_ payload: [UInt8]) throws(AEError) -> StreamInfo {
        guard payload.count >= 34 else { throw .malformed("FLAC STREAMINFO block is truncated.") }
        let minimumBlockSize = Int(payload[0]) << 8 | Int(payload[1])
        let maximumBlockSize = Int(payload[2]) << 8 | Int(payload[3])
        let packed = UInt64(payload[10]) << 56 | UInt64(payload[11]) << 48 | UInt64(payload[12]) << 40
            | UInt64(payload[13]) << 32 | UInt64(payload[14]) << 24 | UInt64(payload[15]) << 16
            | UInt64(payload[16]) << 8 | UInt64(payload[17])
        let sampleRate = Double((packed >> 44) & 0xF_FFFF)
        let channels = Int((packed >> 41) & 0x7) + 1
        let bits = Int((packed >> 36) & 0x1F) + 1
        let total = packed & 0xF_FFFF_FFFF
        guard sampleRate >= 8_000, sampleRate <= 384_000, channels >= 1, channels <= 8 else {
            throw .malformed("FLAC STREAMINFO declares an invalid sample rate or channel count.")
        }
        guard bits == 16 || bits == 24 || bits == 32 else {
            throw .unsupported("FLAC \(bits)-bit samples are not supported; 16, 24 and 32-bit are.")
        }
        return StreamInfo(
            sampleRate: sampleRate,
            channelCount: channels,
            bitsPerSample: bits,
            totalSamples: total == 0 ? nil : Int(total),
            minimumBlockSize: minimumBlockSize,
            maximumBlockSize: maximumBlockSize,
            md5: Array(payload[18..<34])
        )
    }
}

private struct ByteCursor {
    let data: Data
    var offset: Int

    init(data: Data) throws(AEError) {
        guard data.count >= 4 else { throw .malformed("FLAC file is too short.") }
        self.data = data
        self.offset = 0
    }

    mutating func byte() throws(AEError) -> UInt8 {
        guard offset < data.count else { throw .malformed("FLAC metadata ends unexpectedly.") }
        defer { offset += 1 }
        return data[data.startIndex + offset]
    }

    mutating func uint24() throws(AEError) -> Int {
        let a = Int(try byte()), b = Int(try byte()), c = Int(try byte())
        return a << 16 | b << 8 | c
    }

    mutating func bytes(_ count: Int) throws(AEError) -> [UInt8] {
        guard count >= 0, offset + count <= data.count else {
            throw .malformed("FLAC metadata block overruns the file.")
        }
        defer { offset += count }
        return Array(data[(data.startIndex + offset)..<(data.startIndex + offset + count)])
    }

    mutating func fourCC() throws(AEError) -> String {
        let bytes = try bytes(4)
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }
}
