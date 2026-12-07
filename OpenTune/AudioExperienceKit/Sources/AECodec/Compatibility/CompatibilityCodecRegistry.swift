import Foundation
import AEFoundation

/// Sniffs file families from magic bytes. Extensions are only a hint and never override content.
public enum CompatibilityCodecRegistry {

    public static func detect(data: Data, url: URL? = nil) -> AEAudioFileKind {
        let prefix = [UInt8](data.prefix(16))
        guard prefix.count >= 8 else {
            return hint(for: url)
        }

        if prefix.starts(with: [0x41, 0x45, 0x42, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return .audioExperience
        }
        if prefix.starts(with: Array("RIFF".utf8)), prefix.count >= 12,
           Array(prefix[8..<12]) == Array("WAVE".utf8) {
            return .wave
        }
        if prefix.starts(with: Array("FORM".utf8)), prefix.count >= 12 {
            let form = Array(prefix[8..<12])
            if form == Array("AIFF".utf8) || form == Array("AIFC".utf8) { return .aiff }
        }
        if prefix.starts(with: Array("caff".utf8)) { return .caf }
        if prefix.starts(with: Array("fLaC".utf8)) { return .flac }
        if prefix.starts(with: Array("OggS".utf8)) { return .ogg }
        if prefix.count >= 12,
           Array(prefix[4..<8]) == Array("ftyp".utf8) {
            let brand = String(decoding: prefix[8..<12], as: UTF8.self)
            if brand.hasPrefix("M4A") || brand.hasPrefix("mp42") || brand.hasPrefix("isom") || brand.hasPrefix("dash") {
                return .mpeg4Audio
            }
        }
        if prefix.starts(with: [0x49, 0x44, 0x33]) || (prefix.count >= 2 && prefix[0] == 0xFF && (prefix[1] & 0xE0) == 0xE0) {
            return .mpegAudio
        }
        return hint(for: url)
    }

    private static func hint(for url: URL?) -> AEAudioFileKind {
        switch url?.pathExtension.lowercased() {
        case "ae": .audioExperience
        case "wav", "wave", "bwf": .wave
        case "aif", "aiff", "aifc": .aiff
        case "caf": .caf
        case "flac": .flac
        case "m4a", "mp4", "aac": .mpeg4Audio
        case "mp3": .mpegAudio
        case "ogg", "opus": .ogg
        default: .unknown
        }
    }

    /// Formats this tier can actually decode.
    public static func canDecode(_ kind: AEAudioFileKind) -> Bool {
        kind.hasNativeDecoder
    }

    /// Honest capability description for a kind, including the reason it cannot be decoded.
    public static func limitation(for kind: AEAudioFileKind) -> String? {
        switch kind {
        case .audioExperience, .wave, .aiff, .caf, .flac:
            return nil
        case .mpeg4Audio:
            return "MPEG-4 audio needs the host's platform decoder; this tier does not decode it."
        case .mpegAudio:
            return "MPEG audio is lossy and needs the host's platform decoder."
        case .ogg:
            return "Ogg Vorbis/Opus needs a host decoder."
        case .unknown:
            return "Unrecognized container; content sniffing found no supported magic."
        }
    }
}

// MARK: - Shared helpers

enum AEFormatInspection {

    static func sourceDigest(_ data: Data) -> String {
        AESHA256.hexDigest(data)
    }

    static func provenance(
        container: String,
        codec: String,
        format: AEAudioFormat,
        data: Data,
        isLossyOrigin: Bool = false,
        bitrateKbps: Int? = nil,
        notes: [String] = []
    ) -> AESourceProvenance {
        AESourceProvenance(
            sourceContainer: container,
            sourceCodec: codec,
            bitrateKbps: bitrateKbps,
            sampleRate: format.sampleRate,
            bitDepth: format.sampleFormat.bitDepth,
            channelCount: format.channelCount,
            channelLayout: format.channelLayout.labels.joined(separator: ","),
            sourceDigest: sourceDigest(data),
            isLossyOrigin: isLossyOrigin,
            isNativeContainer: false,
            notes: notes
        )
    }

    static func layout(channels: Int) -> AEChannelLayout {
        switch channels {
        case 1: .mono
        case 2: .stereo
        case 3: .stereo21
        case 4: .quad
        case 6: .surround51
        case 8: .surround71
        case 10: .surround514
        case 12: .surround714
        case 9: .ambisonic(order: 2)
        case 16: .ambisonic(order: 3)
        default: .discrete(count: channels)
        }
    }

    /// Standard WAVE speaker mask for a layout. Returns nil for non-speaker layouts.
    static func channelMask(for layout: AEChannelLayout) -> UInt32? {
        switch layout {
        case .mono: 0x4
        case .stereo: 0x1 | 0x2
        case .stereo21: 0x1 | 0x2 | 0x8
        case .quad: 0x1 | 0x2 | 0x10 | 0x20
        case .surround51: 0x1 | 0x2 | 0x4 | 0x8 | 0x200 | 0x400
        case .surround71: 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x200 | 0x400
        case .surround514: 0x1 | 0x2 | 0x4 | 0x8 | 0x200 | 0x400 | 0x800 | 0x2000 | 0x10000 | 0x40000
        case .surround714: 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x200 | 0x400 | 0x800 | 0x2000 | 0x10000 | 0x40000
        case .ambisonic, .discrete: nil
        }
    }

    static func layout(forChannelMask mask: UInt32, channelCount: Int) -> AEChannelLayout {
        if mask == 0x4, channelCount == 1 { return .mono }
        if mask == 0x3, channelCount == 2 { return .stereo }
        if mask == 0xB, channelCount == 3 { return .stereo21 }
        if mask == 0x33, channelCount == 4 { return .quad }
        if mask == 0x60F, channelCount == 6 { return .surround51 }
        if mask == 0x63F, channelCount == 8 { return .surround71 }
        if mask == 0x52E0F, channelCount == 10 { return .surround514 }
        if mask == 0x52E3F, channelCount == 12 { return .surround714 }
        return layout(channels: channelCount)
    }
}

// MARK: - Little/big endian helpers for legacy formats

/// Big-endian reader used by AIFF and CAF metadata chunks.
struct AEBigEndianReader {
    let data: Data
    var offset: Int

    init(data: Data, offset: Int = 0) {
        self.data = data
        self.offset = offset
    }

    var remaining: Int { max(0, data.count - offset) }

    mutating func u8() throws(AEError) -> UInt8 {
        guard remaining >= 1 else { throw .malformed("Unexpected end of big-endian data.") }
        defer { offset += 1 }
        return data[data.startIndex + offset]
    }

    mutating func u16() throws(AEError) -> UInt16 {
        guard remaining >= 2 else { throw .malformed("Unexpected end of big-endian data.") }
        defer { offset += 2 }
        let base = data.startIndex + offset
        return UInt16(data[base]) << 8 | UInt16(data[base + 1])
    }

    mutating func u32() throws(AEError) -> UInt32 {
        guard remaining >= 4 else { throw .malformed("Unexpected end of big-endian data.") }
        defer { offset += 4 }
        let base = data.startIndex + offset
        return UInt32(data[base]) << 24 | UInt32(data[base + 1]) << 16
            | UInt32(data[base + 2]) << 8 | UInt32(data[base + 3])
    }

    mutating func u64() throws(AEError) -> UInt64 {
        let high = try u32()
        let low = try u32()
        return UInt64(high) << 32 | UInt64(low)
    }

    mutating func float64() throws(AEError) -> Double {
        Double(bitPattern: try u64())
    }

    mutating func fourCC() throws(AEError) -> String {
        var bytes: [UInt8] = []
        for _ in 0..<4 { bytes.append(try u8()) }
        return String(decoding: bytes, as: UTF8.self)
    }

    mutating func skip(_ count: Int) throws(AEError) {
        guard count >= 0, remaining >= count else { throw .malformed("Unexpected end of big-endian data.") }
        offset += count
    }

    mutating func bytes(_ count: Int) throws(AEError) -> [UInt8] {
        guard count >= 0, remaining >= count else { throw .malformed("Unexpected end of big-endian data.") }
        defer { offset += count }
        let base = data.startIndex + offset
        return Array(data[base..<(base + count)])
    }

    mutating func cString(maxLength: Int = 4_096) throws(AEError) -> String {
        var bytes: [UInt8] = []
        while true {
            let byte = try u8()
            if byte == 0 { break }
            bytes.append(byte)
            if bytes.count > maxLength { throw .limit("String exceeds the metadata cap.") }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

struct AEBigEndianWriter {
    var data = Data()

    mutating func u8(_ value: UInt8) { data.append(value) }

    mutating func u16(_ value: UInt16) {
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    mutating func u32(_ value: UInt32) {
        for shift in stride(from: 24, through: 0, by: -8) {
            data.append(UInt8((value >> UInt32(shift)) & 0xFF))
        }
    }

    mutating func u64(_ value: UInt64) {
        u32(UInt32((value >> 32) & 0xFFFF_FFFF))
        u32(UInt32(value & 0xFFFF_FFFF))
    }

    mutating func float64(_ value: Double) { u64(value.bitPattern) }
    mutating func fourCC(_ value: String) { data.append(contentsOf: Array(value.utf8.prefix(4))) }
    mutating func bytes(_ value: [UInt8]) { data.append(contentsOf: value) }
    mutating func cString(_ value: String) {
        data.append(contentsOf: Array(value.utf8))
        data.append(0)
    }
}
