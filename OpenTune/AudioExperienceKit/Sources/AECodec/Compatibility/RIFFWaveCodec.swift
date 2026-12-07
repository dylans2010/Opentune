import Foundation
import AEFoundation

/// Reads and writes uncompressed LPCM RIFF/WAVE files.
///
/// Supported: PCM 16/24/32-bit, classic and `WAVE_FORMAT_EXTENSIBLE` headers, channel masks,
/// `LIST/INFO` metadata and `bext` descriptions. Compressed WAV (ADPCM, MP3-in-WAV, float PCM) is
/// rejected with an explicit reason rather than guessed at.
public enum RIFFWaveCodec {
    private static let pcmTag: UInt16 = 1
    private static let extensibleTag: UInt16 = 0xFFFE
    private static let floatTag: UInt16 = 3

    // MARK: Decode

    public static func decode(_ data: Data, name: String = "audio.wav") throws(AEError) -> AEDecodedAudio {
        guard data.count >= 12 else { throw .malformed("WAV file is shorter than a RIFF header.") }
        var reader = try AEBinaryReader(data: data)
        let riff = try reader.readFourCC()
        guard riff == "RIFF" else { throw .malformed("Missing RIFF signature.") }
        let riffSize = try reader.readUInt32()
        guard Int(riffSize) <= data.count else { throw .malformed("RIFF size exceeds the file.") }
        guard try reader.readFourCC() == "WAVE" else { throw .malformed("RIFF form is not WAVE.") }

        var formatTag: UInt16?
        var channels = 0
        var sampleRate = 0.0
        var bitsPerSample = 0
        var validBits = 0
        var blockAlign = 0
        var channelMask: UInt32?
        var dataRanges: [(offset: Int, length: Int)] = []
        var metadata: [String: String] = [:]

        while reader.remaining >= 8 {
            let fourCC = try reader.readFourCC()
            let size = Int(try reader.readUInt32())
            guard size >= 0, size <= reader.remaining else {
                throw .malformed("WAV chunk \(fourCC) declares \(size) bytes with only \(reader.remaining) left.")
            }
            let payloadStart = reader.offset

            switch fourCC {
            case "fmt ":
                var fmt = try AEBinaryReader(data: data, offset: payloadStart)
                guard size >= 16 else { throw .malformed("WAV fmt chunk is truncated.") }
                let tag = try fmt.readUInt16()
                formatTag = tag
                channels = Int(try fmt.readUInt16())
                sampleRate = Double(try fmt.readUInt32())
                _ = try fmt.readUInt32() // byte rate
                blockAlign = Int(try fmt.readUInt16())
                bitsPerSample = Int(try fmt.readUInt16())
                if tag == extensibleTag {
                    guard size >= 40 else { throw .malformed("WAVE_FORMAT_EXTENSIBLE header is truncated.") }
                    let cbSize = Int(try fmt.readUInt16())
                    guard cbSize >= 22 else { throw .malformed("Extensible fmt extension is too small.") }
                    validBits = Int(try fmt.readUInt16())
                    channelMask = try fmt.readUInt32()
                    let subFormat = try fmt.readBytes(16)
                    guard subFormat.count == 16 else { throw .malformed("Missing sub-format GUID.") }
                    let subTag = UInt16(subFormat[0]) | UInt16(subFormat[1]) << 8
                    formatTag = subTag
                }
            case "data":
                dataRanges.append((payloadStart, size))
            case "LIST":
                if let parsed = try? parseInfoList(data: data, offset: payloadStart, length: size) {
                    metadata.merge(parsed) { current, _ in current }
                }
            case "bext":
                if let description = parseBextDescription(data: data, offset: payloadStart, length: size) {
                    metadata["description"] = description
                }
            default:
                break
            }

            let padded = size + (size & 1)
            if padded > reader.remaining { break }
            try reader.skip(padded)
        }

        guard let formatTag else { throw .malformed("WAV file has no fmt chunk.") }
        guard formatTag == pcmTag else {
            if formatTag == floatTag {
                throw .unsupported("32-bit float WAV is not decoded here; integer PCM is required.")
            }
            throw .unsupported("WAV encoding 0x\(String(formatTag, radix: 16)) is compressed or unsupported.")
        }
        guard bitsPerSample == 16 || bitsPerSample == 24 || bitsPerSample == 32 else {
            throw .unsupported("WAV sample width \(bitsPerSample) is unsupported.")
        }
        guard (1...AELimits.maximumChannels).contains(channels), sampleRate >= 8_000, sampleRate <= 768_000 else {
            throw .malformed("WAV declares an invalid format.")
        }
        let effectiveBits = validBits > 0 ? min(validBits, bitsPerSample) : bitsPerSample
        guard effectiveBits == bitsPerSample else {
            throw .unsupported("WAV with padded valid bits (\(validBits) in \(bitsPerSample)) is not supported.")
        }
        guard blockAlign == channels * (bitsPerSample / 8) else {
            if blockAlign == 0 { throw .malformed("WAV block alignment is zero.") }
            throw .malformed("WAV block alignment does not match the sample format.")
        }
        guard !dataRanges.isEmpty else { throw .malformed("WAV file has no audio data chunk.") }

        var planes = Array(repeating: [Int32](), count: channels)
        var totalFrames = 0
        for range in dataRanges {
            let frameBytes = blockAlign
            let frames = range.length / frameBytes
            guard frames > 0 else { continue }
            totalFrames += frames
            let offset = range.offset
            let bytesPerSample = bitsPerSample / 8
            for frame in 0..<frames {
                for channel in 0..<channels {
                    let base = offset + frame * frameBytes + channel * bytesPerSample
                    planes[channel].append(readSample(
                        data: data,
                        offset: base,
                        bitDepth: bitsPerSample,
                        littleEndian: true
                    ))
                }
            }
        }

        let layout = channelMask.map { AEFormatInspection.layout(forChannelMask: $0, channelCount: channels) }
            ?? AEFormatInspection.layout(channels: channels)
        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: sampleFormat(bits: bitsPerSample),
            channelLayout: layout,
            codec: "LPCM"
        )
        guard let pcm = AEIntegerPCM.validated(format: format, channels: planes) else {
            throw .malformed("WAV sample planes are inconsistent.")
        }
        var provenance = AEFormatInspection.provenance(
            container: "wav",
            codec: "LPCM",
            format: format,
            data: data
        )
        provenance.encodedBy = metadata["software"]
        return AEDecodedAudio(
            pcm: pcm,
            provenance: provenance,
            kind: .wave,
            metadata: metadata
        )
    }

    // MARK: Encode

    public static func encode(_ audio: AEDecodedAudio, bitDepth: Int? = nil) throws(AEError) -> Data {
        let pcm = try resampled(audio.pcm, bitDepth: bitDepth)
        let format = pcm.format
        let channels = format.channelCount
        let bits = format.sampleFormat.bitDepth
        let bytesPerSample = bits / 8
        guard format.sampleFormat.isInteger else {
            throw .unsupported("WAV output must be integer PCM.")
        }
        let blockAlign = channels * bytesPerSample
        let byteRate = UInt32(min(Double(UInt32.max), format.sampleRate * Double(blockAlign)))
        let mask = AEFormatInspection.channelMask(for: format.channelLayout)

        var fmt = AEBinaryWriter()
        let useExtensible = channels > 2 || (mask != nil && channels > 2)
        if useExtensible {
            fmt.writeUInt16(extensibleTag)
            fmt.writeUInt16(UInt16(channels))
            fmt.writeUInt32(UInt32(format.sampleRate))
            fmt.writeUInt32(byteRate)
            fmt.writeUInt16(UInt16(blockAlign))
            fmt.writeUInt16(UInt16(bits))
            fmt.writeUInt16(22)
            fmt.writeUInt16(UInt16(bits))
            fmt.writeUInt32(mask ?? 0)
            fmt.write([0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        } else {
            fmt.writeUInt16(pcmTag)
            fmt.writeUInt16(UInt16(channels))
            fmt.writeUInt32(UInt32(format.sampleRate))
            fmt.writeUInt32(byteRate)
            fmt.writeUInt16(UInt16(blockAlign))
            fmt.writeUInt16(UInt16(bits))
        }

        var dataWriter = AEBinaryWriter(capacity: pcm.frameCount * blockAlign)
        for frame in 0..<pcm.frameCount {
            for channel in 0..<channels {
                writeSample(
                    pcm.channels[channel][frame],
                    bitDepth: bits,
                    into: &dataWriter
                )
            }
        }

        var body = AEBinaryWriter()
        appendChunk("fmt ", payload: fmt.data, to: &body)
        appendChunk("data", payload: dataWriter.data, to: &body)
        if !audio.metadata.isEmpty {
            var info = AEBinaryWriter()
            info.writeFourCC("INFO")
            for key in audio.metadata.keys.sorted() {
                guard let value = audio.metadata[key], !value.isEmpty else { continue }
                let infoKey = Self.infoFourCC(for: key)
                var valueData = Data(value.utf8)
                valueData.append(0)
                info.writeFourCC(infoKey)
                info.writeUInt32(UInt32(valueData.count))
                info.write(valueData)
                if valueData.count % 2 == 1 { info.writeUInt8(0) }
            }
            appendChunk("LIST", payload: info.data, to: &body)
        }

        var file = AEBinaryWriter()
        file.writeFourCC("RIFF")
        file.writeUInt32(UInt32(4 + body.count))
        file.writeFourCC("WAVE")
        file.write(body.data)
        return file.data
    }

    // MARK: Helpers

    private static func resampled(_ pcm: AEIntegerPCM, bitDepth: Int?) throws(AEError) -> AEIntegerPCM {
        guard let bitDepth, bitDepth != pcm.format.sampleFormat.bitDepth else { return pcm }
        guard bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            throw .invalid("WAV bit depth must be 16, 24 or 32.")
        }
        var format = pcm.format
        format.sampleFormat = sampleFormat(bits: bitDepth)
        return AEIntegerPCM(
            format: format,
            channels: pcm.channels.map { plane in
                plane.map { sample in
                    let shift = bitDepth - pcm.format.sampleFormat.bitDepth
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

    private static func writeSample(_ sample: Int32, bitDepth: Int, into writer: inout AEBinaryWriter) {
        switch bitDepth {
        case 16:
            writer.writeUInt16(UInt16(bitPattern: Int16(truncatingIfNeeded: sample)))
        case 24:
            let value = UInt32(bitPattern: sample)
            writer.writeUInt8(UInt8(value & 0xFF))
            writer.writeUInt8(UInt8((value >> 8) & 0xFF))
            writer.writeUInt8(UInt8((value >> 16) & 0xFF))
        default:
            writer.writeUInt32(UInt32(bitPattern: sample))
        }
    }

    private static func appendChunk(_ fourCC: String, payload: Data, to writer: inout AEBinaryWriter) {
        writer.writeFourCC(fourCC)
        writer.writeUInt32(UInt32(payload.count))
        writer.write(payload)
        if payload.count % 2 == 1 { writer.writeUInt8(0) }
    }

    private static func parseInfoList(data: Data, offset: Int, length: Int) throws -> [String: String] {
        var reader = try AEBinaryReader(data: data, offset: offset)
        guard length >= 4, try reader.readFourCC() == "INFO" else { return [:] }
        var result: [String: String] = [:]
        let end = offset + length
        while reader.offset + 8 <= end {
            let key = try reader.readFourCC()
            let size = Int(try reader.readUInt32())
            guard size >= 0, size <= reader.remaining else { break }
            let valueData = try reader.readBytes(size)
            let value = String(decoding: valueData.prefix { $0 != 0 }, as: UTF8.self)
            let name = Self.metadataName(for: key)
            if !name.isEmpty, !value.isEmpty { result[name] = value }
            if size % 2 == 1, reader.remaining > 0 { try reader.skip(1) }
            if reader.offset > end { break }
        }
        return result
    }

    private static func parseBextDescription(data: Data, offset: Int, length: Int) -> String? {
        guard length >= 256, offset + 256 <= data.count else { return nil }
        let base = data.startIndex + offset
        let bytes = data[base..<(base + 256)]
        let description = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        return description.isEmpty ? nil : description
    }

    private static func metadataName(for fourCC: String) -> String {
        switch fourCC {
        case "INAM": "title"
        case "IART": "artist"
        case "IPRD": "album"
        case "ICRD": "date"
        case "IGNR": "genre"
        case "ICMT": "comment"
        case "ISFT": "software"
        case "ICOP": "copyright"
        case "ITRK": "track"
        default: ""
        }
    }

    private static func infoFourCC(for name: String) -> String {
        switch name {
        case "title": "INAM"
        case "artist": "IART"
        case "album": "IPRD"
        case "date": "ICRD"
        case "genre": "IGNR"
        case "comment": "ICMT"
        case "software": "ISFT"
        case "copyright": "ICOP"
        case "track": "ITRK"
        default: String((name.uppercased() + "    ").prefix(4))
        }
    }
}
