import Foundation
import AEFoundation

/// Reads and writes Core Audio Format (`.caf`) LPCM files.
///
/// Supported: linear PCM signed integer at 16/24/32-bit, packed, little- or big-endian, interleaved
/// or non-interleaved. Compressed CAF (AAC, ALAC, IMA4) is identified and rejected honestly.
public enum CAFCodec {
    private static let formatFlagFloat: UInt32 = 1 << 0
    private static let formatFlagBigEndian: UInt32 = 1 << 1
    private static let formatFlagSignedInteger: UInt32 = 1 << 2
    private static let formatFlagPacked: UInt32 = 1 << 3
    private static let formatFlagNonInterleaved: UInt32 = 1 << 5

    // MARK: Decode

    public static func decode(_ data: Data, name: String = "audio.caf") throws(AEError) -> AEDecodedAudio {
        guard data.count >= 8 else { throw .malformed("CAF file is shorter than its header.") }
        var reader = try AEBigEndianReader(data: data)
        guard try reader.fourCC() == "caff" else { throw .malformed("Missing caff signature.") }
        _ = try reader.u16() // version
        _ = try reader.u16() // flags

        var formatID: String?
        var formatFlags: UInt32 = 0
        var bytesPerPacket: UInt32 = 0
        var framesPerPacket: UInt32 = 0
        var channels = 0
        var bitsPerChannel = 0
        var sampleRate = 0.0
        var audio: (offset: Int, length: Int)?
        var metadata: [String: String] = [:]

        while reader.remaining >= 12 {
            let chunkID = try reader.fourCC()
            let rawSize = try reader.u64()
            let size: Int
            if rawSize == UInt64.max || rawSize == 0xFFFF_FFFF_FFFF_FFFF {
                size = reader.remaining
            } else {
                guard rawSize <= UInt64(Int.max) else { throw .malformed("CAF chunk size overflows.") }
                size = Int(rawSize)
            }
            guard size >= 0, size <= reader.remaining else {
                throw .malformed("CAF chunk \(chunkID) declares \(size) bytes with only \(reader.remaining) left.")
            }
            let payloadStart = reader.offset

            switch chunkID {
            case "desc":
                guard size >= 32 else { throw .malformed("CAF desc chunk is truncated.") }
                var desc = AEBigEndianReader(data: data, offset: payloadStart)
                sampleRate = try desc.float64()
                formatID = try desc.fourCC()
                formatFlags = try desc.u32()
                bytesPerPacket = try desc.u32()
                framesPerPacket = try desc.u32()
                channels = Int(try desc.u32())
                bitsPerChannel = Int(try desc.u32())
            case "data":
                let editCountSize = 4
                guard size >= editCountSize else { throw .malformed("CAF data chunk is truncated.") }
                audio = (payloadStart + editCountSize, size - editCountSize)
            case "info":
                if let parsed = parseInfo(data: data, offset: payloadStart, length: size) {
                    metadata.merge(parsed) { current, _ in current }
                }
            default:
                break
            }

            try reader.skip(size)
        }

        guard let formatID else { throw .malformed("CAF file has no desc chunk.") }
        guard formatID == "lpcm" else {
            if formatID == "aac " { throw .unsupported("AAC CAF is compressed and not decoded here.") }
            if formatID == "alac" { throw .unsupported("ALAC CAF is not decoded by this tier.") }
            throw .unsupported("CAF format \(formatID) is not decoded by this tier.")
        }
        guard formatFlags & formatFlagFloat == 0 else {
            throw .unsupported("Floating-point CAF is not decoded here; integer PCM is required.")
        }
        guard formatFlags & formatFlagSignedInteger != 0 else {
            throw .unsupported("Unsigned integer CAF is not supported.")
        }
        guard bitsPerChannel == 16 || bitsPerChannel == 24 || bitsPerChannel == 32 else {
            throw .unsupported("CAF sample width \(bitsPerChannel) is unsupported.")
        }
        guard channels > 0, channels <= AELimits.maximumChannels else {
            throw .malformed("CAF declares an invalid channel count.")
        }
        guard framesPerPacket == 0 || framesPerPacket == 1 else {
            throw .unsupported("CAF packetized LPCM with \(framesPerPacket) frames/packet is unsupported.")
        }
        guard sampleRate >= 8_000, sampleRate <= 768_000 else {
            throw .malformed("CAF declares an invalid sample rate.")
        }
        guard let audio else { throw .malformed("CAF file has no data chunk.") }

        let bytesPerSample = bitsPerChannel / 8
        let isBigEndian = formatFlags & formatFlagBigEndian != 0
        let isNonInterleaved = formatFlags & formatFlagNonInterleaved != 0
        let expectedBytesPerPacket = bytesPerSample * channels
        if bytesPerPacket != 0, bytesPerPacket != UInt32(expectedBytesPerPacket) {
            throw .malformed("CAF bytes-per-packet does not match the sample format.")
        }

        let frameBytes = isNonInterleaved ? bytesPerSample : expectedBytesPerPacket
        let frames = audio.length / (isNonInterleaved ? frameBytes * channels : frameBytes)
        guard frames > 0 else { throw .malformed("CAF file contains no audio frames.") }

        var planes = Array(repeating: [Int32](), count: channels)
        for plane in planes.indices { planes[plane].reserveCapacity(frames) }
        if isNonInterleaved {
            for channel in 0..<channels {
                let channelStart = audio.offset + channel * frames * bytesPerSample
                for frame in 0..<frames {
                    planes[channel].append(readSample(
                        data: data,
                        offset: channelStart + frame * bytesPerSample,
                        bitDepth: bitsPerChannel,
                        bigEndian: isBigEndian
                    ))
                }
            }
        } else {
            for frame in 0..<frames {
                for channel in 0..<channels {
                    planes[channel].append(readSample(
                        data: data,
                        offset: audio.offset + frame * expectedBytesPerPacket + channel * bytesPerSample,
                        bitDepth: bitsPerChannel,
                        bigEndian: isBigEndian
                    ))
                }
            }
        }

        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: sampleFormat(bits: bitsPerChannel),
            channelLayout: AEFormatInspection.layout(channels: channels),
            codec: "LPCM"
        )
        guard let pcm = AEIntegerPCM.validated(format: format, channels: planes) else {
            throw .malformed("CAF sample planes are inconsistent.")
        }
        let provenance = AEFormatInspection.provenance(
            container: "caf",
            codec: "LPCM",
            format: format,
            data: data
        )
        return AEDecodedAudio(pcm: pcm, provenance: provenance, kind: .caf, metadata: metadata)
    }

    // MARK: Encode

    public static func encode(_ audio: AEDecodedAudio, bitDepth: Int? = nil) throws(AEError) -> Data {
        let pcm = try convert(audio.pcm, bitDepth: bitDepth)
        let format = pcm.format
        let channels = format.channelCount
        let bits = format.sampleFormat.bitDepth
        let bytesPerSample = bits / 8
        let frames = pcm.frameCount
        let bytesPerPacket = bytesPerSample * channels

        var desc = AEBigEndianWriter()
        desc.float64(format.sampleRate)
        desc.fourCC("lpcm")
        desc.u32(formatFlagSignedInteger | formatFlagPacked | formatFlagBigEndian)
        desc.u32(UInt32(bytesPerPacket))
        desc.u32(1)
        desc.u32(UInt32(channels))
        desc.u32(UInt32(bits))

        var dataChunk = AEBigEndianWriter()
        dataChunk.u32(0)
        for frame in 0..<frames {
            for channel in 0..<channels {
                appendSample(pcm.channels[channel][frame], bitDepth: bits, into: &dataChunk)
            }
        }

        var info = AEBigEndianWriter()
        var infoCount = 0
        for key in audio.metadata.keys.sorted() {
            guard let value = audio.metadata[key], !value.isEmpty else { continue }
            info.cString(key)
            info.cString(value)
            infoCount += 1
        }

        var file = AEBigEndianWriter()
        file.fourCC("caff")
        file.u16(1)
        file.u16(0)
        appendChunk("desc", payload: desc.data, to: &file)
        appendChunk("data", payload: dataChunk.data, to: &file)
        if infoCount > 0 {
            appendChunk("info", payload: info.data, to: &file)
        }
        return file.data
    }

    // MARK: Helpers

    private static func convert(_ pcm: AEIntegerPCM, bitDepth: Int?) throws(AEError) -> AEIntegerPCM {
        guard let bitDepth, bitDepth != pcm.format.sampleFormat.bitDepth else { return pcm }
        guard bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            throw .invalid("CAF bit depth must be 16, 24 or 32.")
        }
        var format = pcm.format
        format.sampleFormat = sampleFormat(bits: bitDepth)
        let shift = bitDepth - pcm.format.sampleFormat.bitDepth
        return AEIntegerPCM(
            format: format,
            channels: pcm.channels.map { plane in
                plane.map { sample in
                    if shift > 0 { return sample << Int32(shift) }
                    if shift < 0 { return sample >> Int32(-shift) }
                    return sample
                }
            }
        )
    }

    private static func sampleFormat(bits: Int) -> AESampleFormat {
        switch bits {
        case 16: .int16
        case 24: .int24
        default: .int32
        }
    }

    private static func readSample(data: Data, offset: Int, bitDepth: Int, bigEndian: Bool) -> Int32 {
        let base = data.startIndex + offset
        switch bitDepth {
        case 16:
            let b0 = UInt16(data[base])
            let b1 = UInt16(data[base + 1])
            let raw = bigEndian ? (b0 << 8 | b1) : (b1 << 8 | b0)
            return Int32(Int16(bitPattern: raw))
        case 24:
            let b0 = UInt32(data[base])
            let b1 = UInt32(data[base + 1])
            let b2 = UInt32(data[base + 2])
            var value = bigEndian ? (b0 << 16 | b1 << 8 | b2) : (b2 << 16 | b1 << 8 | b0)
            if value & 0x800000 != 0 { value |= 0xFF00_0000 }
            return Int32(bitPattern: value)
        default:
            let b0 = UInt32(data[base])
            let b1 = UInt32(data[base + 1])
            let b2 = UInt32(data[base + 2])
            let b3 = UInt32(data[base + 3])
            let value = bigEndian
                ? (b0 << 24 | b1 << 16 | b2 << 8 | b3)
                : (b3 << 24 | b2 << 16 | b1 << 8 | b0)
            return Int32(bitPattern: value)
        }
    }

    private static func appendSample(_ sample: Int32, bitDepth: Int, into writer: inout AEBigEndianWriter) {
        switch bitDepth {
        case 16:
            writer.u16(UInt16(bitPattern: Int16(truncatingIfNeeded: sample)))
        case 24:
            let value = UInt32(bitPattern: sample)
            writer.u8(UInt8((value >> 16) & 0xFF))
            writer.u8(UInt8((value >> 8) & 0xFF))
            writer.u8(UInt8(value & 0xFF))
        default:
            writer.u32(UInt32(bitPattern: sample))
        }
    }

    private static func appendChunk(_ id: String, payload: Data, to writer: inout AEBigEndianWriter) {
        writer.fourCC(id)
        writer.u64(UInt64(payload.count))
        writer.bytes([UInt8](payload))
    }

    private static func parseInfo(data: Data, offset: Int, length: Int) -> [String: String]? {
        guard length > 0 else { return nil }
        var reader = AEBigEndianReader(data: data, offset: offset)
        let end = offset + length
        var result: [String: String] = [:]
        while reader.offset < end {
            guard let key = try? reader.cString(), !key.isEmpty else { break }
            guard let value = try? reader.cString() else { break }
            result[key] = value
        }
        return result.isEmpty ? nil : result
    }
}
