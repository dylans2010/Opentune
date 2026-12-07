import Foundation
import AEFoundation
import CAECodec

/// Lossless AELC v1 encoding.
public enum AELCEncoder {

    /// Encodes planar integer PCM into a complete AELC stream.
    ///
    /// Throws when the PCM layout is invalid or the codec rejects the input. The caller owns the
    /// returned bitstream; nothing is written to disk.
    public static func encode(
        _ pcm: AEIntegerPCM,
        profile: AELCProfile = .balanced
    ) throws(AEError) -> AELCEncodedStream {
        guard pcm.format.sampleFormat.isInteger else {
            throw .unsupported("AELC encodes integer PCM only.")
        }
        guard pcm.format.isValid else {
            throw .invalid("Invalid audio format for AELC encoding.")
        }
        let channels = pcm.format.channelCount
        let frameCount = pcm.frameCount
        let bitDepth = pcm.format.sampleFormat.bitDepth
        guard pcm.channels.count == channels,
              pcm.channels.allSatisfy({ $0.count == frameCount })
        else {
            throw .invalid("Planar planes do not match the declared channel count and frame count.")
        }
        guard bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            throw .unsupported("AELC supports 16, 24 and 32-bit integer PCM.")
        }

        let capacity = ae_aelc_max_stream_bytes(Int32(channels), Int64(frameCount), Int32(bitDepth))
        guard capacity > 0 else {
            throw .limit("Unable to size the AELC output buffer.")
        }
        var output = [UInt8](repeating: 0, count: capacity)
        var written = 0
        let planar = AEPlanarBuffer(planes: pcm.channels)

        let status: Int32 = planar.withReadOnlyPointers { pointers in
            output.withUnsafeMutableBufferPointer { outBuffer in
                pointers.withUnsafeBufferPointer { planeBuffer in
                    guard let planeBase = planeBuffer.baseAddress, let outBase = outBuffer.baseAddress else {
                        return Int32(-1)
                    }
                    return Int32(ae_aelc_encode(
                        planeBase,
                        Int32(channels),
                        Int64(frameCount),
                        Int32(bitDepth),
                        profile.rawValue,
                        outBase,
                        outBuffer.count,
                        &written
                    ))
                }
            }
        }
        try AELCStatus.throwIfNeeded(status, operation: "encode")

        guard written > 0, written <= output.count else {
            throw AEError(code: .internalFailure, message: "AELC encoder reported an invalid size.")
        }
        let data = Data(output.prefix(written))
        let info = try inspect(data)
        return AELCEncodedStream(data: data, info: info)
    }

    /// Reads the AELC stream header without decoding audio.
    public static func inspect(_ data: Data) throws(AEError) -> AELCStreamInfo {
        var channels: Int32 = 0
        var bitDepth: Int32 = 0
        var totalFrames: Int64 = 0
        var profile: Int32 = 0
        var crc: UInt32 = 0
        let status = data.withUnsafeBytes { buffer -> Int32 in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else {
                return Int32(-2)
            }
            return Int32(ae_aelc_inspect(
                base,
                buffer.count,
                &channels,
                &bitDepth,
                &totalFrames,
                &profile,
                &crc
            ))
        }
        try AELCStatus.throwIfNeeded(status, operation: "inspect")
        guard channels > 0, channels <= AELimits.maximumChannels,
              bitDepth == 16 || bitDepth == 24 || bitDepth == 32,
              totalFrames >= 0,
              let parsedProfile = AELCProfile(rawValue: profile)
        else {
            throw AEError(code: .integrityFailure, message: "AELC header contains out-of-range values.")
        }
        return AELCStreamInfo(
            channelCount: Int(channels),
            bitDepth: Int(bitDepth),
            totalFrames: totalFrames,
            profile: parsedProfile,
            streamCRC32C: crc
        )
    }
}
