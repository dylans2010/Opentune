import Foundation
import AEFoundation

/// Reads and writes uncompressed AIFF / AIFF-C LPCM files.
///
/// Supported: `NONE` (big-endian) and `sowt` (little-endian) signed integer PCM at 16/24/32-bit.
/// Compressed AIFF-C (IMA4, ALAC, etc.) and float AIFF are rejected with a truthful reason.
public enum AIFFCodec {

    // MARK: Decode

    public static func decode(_ data: Data, name: String = "audio.aiff") throws(AEError) -> AEDecodedAudio {
        guard data.count >= 12 else { throw .malformed("AIFF file is shorter than a FORM header.") }
        var reader = try AEBigEndianReader(data: data)
        guard try reader.fourCC() == "FORM" else { throw .malformed("Missing FORM signature.") }
        let formSize = try reader.u32()
        guard Int(formSize) <= data.count else { throw .malformed("FORM size exceeds the file.") }
        let formType = try reader.fourCC()
        guard formType == "AIFF" || formType == "AIFC" else {
            throw .malformed("FORM type \(formType) is not AIFF or AIFC.")
        }

        var channels = 0
        var frames = 0
        var sampleSize = 0
        var sampleRate = 0.0
        var isLittleEndian = false
        var compression = "NONE"
        var soundOffset: Int?
        var soundLength = 0
        var metadata: [String: String] = [:]

        while reader.remaining >= 8 {
            let chunkID = try reader.fourCC()
            let chunkSize = Int(try reader.u32())
            guard chunkSize >= 0, chunkSize <= reader.remaining else {
                throw .malformed("AIFF chunk \(chunkID) exceeds the file.")
            }
            let payloadStart = reader.offset

            switch chunkID {
            case "COMM":
                guard chunkSize >= 18 else { throw .malformed("AIFF COMM chunk is truncated.") }
                var comm = AEBigEndianReader(data: data, offset: payloadStart)
                channels = Int(try comm.u16())
                frames = Int(try comm.u32())
                sampleSize = Int(try comm.u16())
                sampleRate = try readExtended80(data: data, offset: comm.offset)
                if formType == "AIFC" {
                    guard chunkSize >= 22 else { throw .malformed("AIFC COMM chunk is truncated.") }
                    _ = try comm.u16() // compression version
                    compression = try comm.fourCC()
                    if chunkSize > 22 {
                        // Pascal string compression name; ignored but bounds-checked.
                        let nameBytes = try comm.bytes(chunkSize - 22)
                        _ = nameBytes
                    }
                }
                if compression == "sowt" { isLittleEndian = true }
            case "SSND":
                guard chunkSize >= 8 else { throw .malformed("AIFF SSND chunk is truncated.") }
                var ssnd = AEBigEndianReader(data: data, offset: payloadStart)
                let offset = Int(try ssnd.u32())
                _ = try ssnd.u32() // block size
                let audioStart = payloadStart + 8 + offset
                guard audioStart <= payloadStart + chunkSize else {
                    throw .malformed("AIFF SSND offset points outside the chunk.")
                }
                soundOffset = audioStart
                soundLength = payloadStart + chunkSize - audioStart
            case "NAME", "AUTH", "\u{00A9}nam", "ANNO":
                let bytes = data.subdata(in: (data.startIndex + payloadStart)..<(data.startIndex + payloadStart + chunkSize))
                let value = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    let key: String
                    switch chunkID {
                    case "NAME": key = "title"
                    case "AUTH": key = "artist"
                    case "ANNO": key = "comment"
                    default: key = "copyright"
                    }
                    metadata[key] = value
                }
            default:
                break
            }

            let padded = chunkSize + (chunkSize & 1)
            guard padded <= reader.remaining else { break }
            try reader.skip(padded)
        }

        guard channels > 0, frames >= 0, sampleSize > 0, sampleRate > 0 else {
            throw .malformed("AIFF file has no usable COMM chunk.")
        }
        guard compression == "NONE" || compression == "sowt" else {
            throw .unsupported("AIFF-C compression \(compression) is not decoded by this tier.")
        }
        guard sampleSize == 16 || sampleSize == 24 || sampleSize == 32 else {
            throw .unsupported("AIFF sample width \(sampleSize) is unsupported.")
        }
        guard let soundOffset else { throw .malformed("AIFF file has no SSND chunk.") }
        let bytesPerSample = sampleSize / 8
        let frameBytes = bytesPerSample * channels
        guard frameBytes > 0 else { throw .malformed("AIFF declares an empty frame.") }
        let availableFrames = soundLength / frameBytes
        let usableFrames = min(frames, availableFrames)
        guard usableFrames > 0 else { throw .malformed("AIFF file contains no audio frames.") }

        var planes = Array(repeating: [Int32](), count: channels)
        for plane in planes.indices { planes[plane].reserveCapacity(usableFrames) }
        for frame in 0..<usableFrames {
            for channel in 0..<channels {
                let sampleOffset = soundOffset + frame * frameBytes + channel * bytesPerSample
                planes[channel].append(readSample(
                    data: data,
                    offset: sampleOffset,
                    bitDepth: sampleSize,
                    littleEndian: isLittleEndian
                ))
            }
        }

        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: sampleFormat(bits: sampleSize),
            channelLayout: AEFormatInspection.layout(channels: channels),
            codec: "LPCM"
        )
        guard let pcm = AEIntegerPCM.validated(format: format, channels: planes) else {
            throw .malformed("AIFF sample planes are inconsistent.")
        }
        var provenance = AEFormatInspection.provenance(
            container: formType == "AIFC" ? "aifc" : "aiff",
            codec: "LPCM",
            format: format,
            data: data
        )
        provenance.notes = compression == "sowt" ? ["Little-endian AIFC (sowt) PCM."] : []
        return AEDecodedAudio(pcm: pcm, provenance: provenance, kind: .aiff, metadata: metadata)
    }

    // MARK: Encode

    public static func encode(_ audio: AEDecodedAudio, bitDepth: Int? = nil) throws(AEError) -> Data {
        let pcm = try convert(audio.pcm, bitDepth: bitDepth)
        let format = pcm.format
        let channels = format.channelCount
        let bits = format.sampleFormat.bitDepth
        let bytesPerSample = bits / 8
        let frames = pcm.frameCount

        var comm = AEBigEndianWriter()
        comm.u16(UInt16(channels))
        comm.u32(UInt32(frames))
        comm.u16(UInt16(bits))
        comm.bytes(extended80(format.sampleRate))

        var ssnd = AEBigEndianWriter()
        ssnd.u32(0)
        ssnd.u32(0)
        for frame in 0..<frames {
            for channel in 0..<channels {
                appendSample(pcm.channels[channel][frame], bitDepth: bits, into: &ssnd)
            }
        }

        var body = AEBigEndianWriter()
        appendChunk("COMM", payload: comm.data, to: &body)
        appendChunk("SSND", payload: ssnd.data, to: &body)
        if let title = audio.metadata["title"], !title.isEmpty {
            appendChunk("NAME", payload: Data(title.utf8), to: &body)
        }
        if let artist = audio.metadata["artist"], !artist.isEmpty {
            appendChunk("AUTH", payload: Data(artist.utf8), to: &body)
        }
        if let comment = audio.metadata["comment"], !comment.isEmpty {
            appendChunk("ANNO", payload: Data(comment.utf8), to: &body)
        }

        var file = AEBigEndianWriter()
        file.fourCC("FORM")
        file.u32(UInt32(4 + body.data.count))
        file.fourCC("AIFF")
        file.bytes([UInt8](body.data))
        return file.data
    }

    // MARK: Helpers

    private static func convert(_ pcm: AEIntegerPCM, bitDepth: Int?) throws(AEError) -> AEIntegerPCM {
        guard let bitDepth, bitDepth != pcm.format.sampleFormat.bitDepth else { return pcm }
        guard bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            throw .invalid("AIFF bit depth must be 16, 24 or 32.")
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

    private static func readSample(data: Data, offset: Int, bitDepth: Int, littleEndian: Bool) -> Int32 {
        let base = data.startIndex + offset
        switch bitDepth {
        case 16:
            let b0 = UInt16(data[base])
            let b1 = UInt16(data[base + 1])
            let raw = littleEndian ? (b1 << 8 | b0) : (b0 << 8 | b1)
            return Int32(Int16(bitPattern: raw))
        case 24:
            let b0 = UInt32(data[base])
            let b1 = UInt32(data[base + 1])
            let b2 = UInt32(data[base + 2])
            var value = littleEndian ? (b2 << 16 | b1 << 8 | b0) : (b0 << 16 | b1 << 8 | b2)
            if value & 0x800000 != 0 { value |= 0xFF00_0000 }
            return Int32(bitPattern: value)
        default:
            let b0 = UInt32(data[base])
            let b1 = UInt32(data[base + 1])
            let b2 = UInt32(data[base + 2])
            let b3 = UInt32(data[base + 3])
            let value = littleEndian
                ? (b3 << 24 | b2 << 16 | b1 << 8 | b0)
                : (b0 << 24 | b1 << 16 | b2 << 8 | b3)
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
        writer.u32(UInt32(payload.count))
        writer.bytes([UInt8](payload))
        if payload.count % 2 == 1 { writer.u8(0) }
    }

    /// Reads an 80-bit IEEE 754 extended precision value (AIFF sample rate).
    private static func readExtended80(data: Data, offset: Int) throws(AEError) -> Double {
        guard offset >= 0, offset + 10 <= data.count else {
            throw .malformed("AIFF sample rate field is truncated.")
        }
        let base = data.startIndex + offset
        let sign = (UInt16(data[base]) << 8 | UInt16(data[base + 1])) & 0x8000 != 0
        let exponent = Int((UInt16(data[base]) << 8 | UInt16(data[base + 1])) & 0x7FFF)
        var mantissa: UInt64 = 0
        for index in 2..<10 {
            mantissa = mantissa << 8 | UInt64(data[base + index])
        }
        if exponent == 0 && mantissa == 0 { return 0 }
        if exponent == 0x7FFF { throw .malformed("AIFF sample rate is not finite.") }
        let value = Double(mantissa) * pow(2.0, Double(exponent - 16383 - 63))
        guard value.isFinite, value > 0 else { throw .malformed("AIFF sample rate is invalid.") }
        return sign ? -value : value
    }

    /// Encodes a positive finite value as 80-bit IEEE 754 extended precision.
    static func extended80(_ value: Double) -> [UInt8] {
        guard value > 0, value.isFinite else { return [UInt8](repeating: 0, count: 10) }
        let exponent = Int(floor(log2(value)))
        let fraction = value / pow(2.0, Double(exponent))
        var mantissa = UInt64(fraction * pow(2.0, 63))
        if mantissa == 0 { mantissa = 1 << 63 }
        let biased = UInt16(exponent + 16383)
        var bytes: [UInt8] = [UInt8((biased >> 8) & 0x7F), UInt8(biased & 0xFF)]
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((mantissa >> UInt64(shift)) & 0xFF))
        }
        return bytes
    }
}
