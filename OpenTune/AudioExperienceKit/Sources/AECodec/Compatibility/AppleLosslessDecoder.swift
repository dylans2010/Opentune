import Foundation
import AEFoundation

#if canImport(AudioToolbox)
import AudioToolbox
import CoreFoundation

/// Decodes FLAC and ALAC with the platform's ExtAudioFile converter.
///
/// No third-party code and no resampling: the client format uses the file's own sample rate, channel
/// count and integer bit depth, so the decoded integer samples are the codec's output. The converter
/// is the same one the operating system ships; bit-exactness is proven against reference WAV files
/// produced by ffmpeg in `FLACDecoderTests`.
public enum AppleLosslessDecoder {
    public struct Inspection: Sendable {
        public var format: AEAudioFormat
        public var codec: String
        public var frameCount: Int
        public var isLossless: Bool
    }

    public static var isAvailable: Bool { true }

    public static func inspect(_ url: URL) throws(AEError) -> Inspection {
        let file = try open(url)
        defer { ExtAudioFileDispose(file.ref) }
        let codec = try codecName(file.formatID)
        guard let format = AEAudioFormat(
            sampleRate: file.sampleRate,
            sampleFormat: sampleFormat(bits: file.bits, formatID: file.formatID),
            channelLayout: .discrete(count: Int(file.channels)),
            codec: codec
        ) as AEAudioFormat? else {
            throw .malformed("The file's audio format is invalid.")
        }
        return Inspection(format: format, codec: codec, frameCount: file.frames, isLossless: true)
    }

    public static func decode(_ url: URL) throws(AEError) -> AEDecodedAudio {
        let file = try open(url)
        defer { ExtAudioFileDispose(file.ref) }
        let bytesPerSample = max(1, Int(file.bits) / 8)
        let channels = Int(file.channels)
        guard channels >= 1, channels <= 8 else {
            throw .unsupported("The file has an unsupported channel count (\(channels)).")
        }
        guard file.bits == 16 || file.bits == 24 || file.bits == 32 else {
            throw .unsupported("\(file.bits)-bit lossless audio is not supported; 16, 24 and 32-bit are.")
        }

        var client = AudioStreamBasicDescription(
            mSampleRate: file.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian,
            mBytesPerPacket: UInt32(bytesPerSample * channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(bytesPerSample * channels),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: UInt32(file.bits),
            mReserved: 0
        )
        try check(
            ExtAudioFileSetProperty(
                file.ref,
                kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                &client
            ),
            "Unable to configure the lossless decoder."
        )

        let format = AEAudioFormat(
            sampleRate: file.sampleRate,
            sampleFormat: sampleFormat(bits: file.bits, formatID: file.formatID),
            channelLayout: .discrete(count: channels),
            codec: try codecName(file.formatID)
        )
        var planes = [[Int32]](repeating: [], count: channels)
        if file.frames > 0 {
            for index in 0..<channels { planes[index].reserveCapacity(file.frames) }
        }

        let blockFrames = 16_384
        let frameBytes = bytesPerSample * channels
        var storage = [UInt8](repeating: 0, count: blockFrames * frameBytes)
        while true {
            var bufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels),
                    mDataByteSize: UInt32(storage.count),
                    mData: nil
                )
            )
            var requested = UInt32(blockFrames)
            let readResult = storage.withUnsafeMutableBytes { raw -> (OSStatus, UInt32) in
                bufferList.mBuffers.mData = raw.baseAddress
                bufferList.mBuffers.mDataByteSize = UInt32(raw.count)
                let status = ExtAudioFileRead(file.ref, &requested, &bufferList)
                return (status, requested)
            }
            guard readResult.0 == noErr else {
                throw AEError(code: .ioFailure, message: "The lossless decoder failed (status \(readResult.0)).")
            }
            let frames = Int(readResult.1)
            guard frames > 0 else { break }
            for channel in 0..<channels {
                planes[channel].reserveCapacity(planes[channel].count + frames)
                for frame in 0..<frames {
                    let offset = (frame * channels + channel) * bytesPerSample
                    planes[channel].append(readSample(storage, offset: offset, bytes: bytesPerSample))
                }
            }
        }

        let pcm = AEIntegerPCM(format: format, channels: planes)
        var metadata: [String: String] = [
            "decoder": "ExtAudioFile",
            "lossless": "true",
            "sourceBits": String(file.bits),
        ]
        metadata["codec"] = format.codec
        var provenance = AEFormatInspection.provenance(
            container: url.pathExtension.lowercased(),
            codec: format.codec,
            format: format,
            data: Data()
        )
        provenance.isLossyOrigin = false
        provenance.encodedBy = "ExtAudioFile"
        return AEDecodedAudio(
            pcm: pcm,
            provenance: provenance,
            kind: format.codec == "FLAC" ? .flac : .mpeg4Audio,
            metadata: metadata
        )
    }

    // MARK: File access

    private struct OpenFile {
        var ref: ExtAudioFileRef
        var formatID: AudioFormatID
        var sampleRate: Double
        var channels: UInt32
        var bits: Int
        var frames: Int
    }

    private static func open(_ url: URL) throws(AEError) -> OpenFile {
        var ref: ExtAudioFileRef?
        let status = ExtAudioFileOpenURL(url as CFURL, &ref)
        guard status == noErr, let ref else {
            throw AEError(code: .ioFailure, message: "Unable to open the file with ExtAudioFile (status \(status)).")
        }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        do {
            try check(
                ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &size, &format),
                "Unable to read the file's audio format."
            )
            guard format.mFormatID == kAudioFormatFLAC || format.mFormatID == kAudioFormatAppleLossless else {
                throw AEError(
                    code: .unsupportedFormat,
                    message: "This file is not FLAC or ALAC (format \(fourCC(format.mFormatID))); a lossy decoder is not provided."
                )
            }
            var frames: Int64 = 0
            var framesSize = UInt32(MemoryLayout<Int64>.size)
            let frameStatus = ExtAudioFileGetProperty(
                ref,
                kExtAudioFileProperty_FileLengthFrames,
                &framesSize,
                &frames
            )
            guard frameStatus == noErr, frames >= 0, frames <= Int64(Int.max) else {
                throw AEError(code: .malformedContainer, message: "The file's frame count is invalid.")
            }
            guard format.mSampleRate >= 8_000, format.mSampleRate <= 384_000,
                  format.mChannelsPerFrame >= 1, format.mChannelsPerFrame <= 8
            else {
                throw AEError(code: .malformedContainer, message: "The file's sample rate or channel count is invalid.")
            }
            var bits = Int(format.mBitsPerChannel)
            if bits == 0, format.mFormatID == kAudioFormatAppleLossless {
                bits = try alacBitDepth(url)
            }
            if bits == 0, format.mFormatID == kAudioFormatFLAC,
               let data = try? Data(contentsOf: url),
               let info = try? FLACDecoder.inspect(data)
            {
                bits = info.bitsPerSample
            }
            return OpenFile(
                ref: ref,
                formatID: format.mFormatID,
                sampleRate: format.mSampleRate,
                channels: format.mChannelsPerFrame,
                bits: bits,
                frames: Int(frames)
            )
        } catch let error as AEError {
            ExtAudioFileDispose(ref)
            throw error
        } catch {
            ExtAudioFileDispose(ref)
            throw AEError(code: .ioFailure, message: "Unable to read the lossless file: \(error.localizedDescription)")
        }
    }

    /// ALAC stores its bit depth in the magic cookie, not in the compressed file's ASBD.
    private static func alacBitDepth(_ url: URL) throws(AEError) -> Int {
        var fileID: AudioFileID?
        let openStatus = AudioFileOpenURL(url as CFURL, .readPermission, 0, &fileID)
        guard openStatus == noErr, let fileID else {
            throw AEError(code: .ioFailure, message: "Unable to read the ALAC magic cookie.")
        }
        defer { AudioFileClose(fileID) }
        var size: UInt32 = 0
        guard AudioFileGetPropertyInfo(fileID, kAudioFilePropertyMagicCookieData, &size, nil) == noErr,
              size >= 24
        else {
            throw AEError(code: .malformedContainer, message: "The ALAC file has no magic cookie.")
        }
        var cookie = [UInt8](repeating: 0, count: Int(size))
        let status = cookie.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return AudioFileGetProperty(fileID, kAudioFilePropertyMagicCookieData, &size, base)
        }
        guard status == noErr else {
            throw AEError(code: .ioFailure, message: "Unable to read the ALAC magic cookie (status \(status)).")
        }
        // The 24-byte ALACSpecificConfig starts with frameLength (4) and compatibleVersion (1).
        let bitDepth = Int(cookie[5])
        guard bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            throw AEError(code: .unsupportedFormat, message: "ALAC \(bitDepth)-bit audio is not supported.")
        }
        return bitDepth
    }

    private static func sampleFormat(bits: Int, formatID: AudioFormatID) -> AESampleFormat {
        switch bits {
        case 16: return .int16
        case 24: return .int24
        default: return .int32
        }
    }

    private static func codecName(_ formatID: AudioFormatID) throws(AEError) -> String {
        switch formatID {
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatAppleLossless: return "ALAC"
        default:
            throw AEError(
                code: .unsupportedFormat,
                message: "Unsupported lossless format \(fourCC(formatID)) (only FLAC and ALAC are decoded)."
            )
        }
    }

    private static func fourCC(_ value: AudioFormatID) -> String {
        let bytes = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "\(value)"
    }

    private static func readSample(_ storage: [UInt8], offset: Int, bytes: Int) -> Int32 {
        switch bytes {
        case 1:
            return Int32(Int8(bitPattern: storage[offset]))
        case 2:
            let raw = UInt16(storage[offset]) | UInt16(storage[offset + 1]) << 8
            return Int32(Int16(bitPattern: raw))
        case 3:
            let raw = UInt32(storage[offset]) | UInt32(storage[offset + 1]) << 8 | UInt32(storage[offset + 2]) << 16
            let signed = raw & 0x80_0000 != 0 ? Int32(bitPattern: raw | 0xFF00_0000) : Int32(raw)
            return signed
        default:
            let raw = UInt32(storage[offset]) | UInt32(storage[offset + 1]) << 8
                | UInt32(storage[offset + 2]) << 16 | UInt32(storage[offset + 3]) << 24
            return Int32(bitPattern: raw)
        }
    }

    private static func check(_ status: OSStatus, _ message: String) throws(AEError) {
        guard status == noErr else {
            throw AEError(code: .ioFailure, message: "\(message) (status \(status))")
        }
    }
}
#else
/// AudioToolbox is not available on this platform; FLAC/ALAC decoding is unavailable.
public enum AppleLosslessDecoder {
    public static var isAvailable: Bool { false }
}
#endif
