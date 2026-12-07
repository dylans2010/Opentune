import Foundation
import AEFoundation
import CAECodec

/// Lossless AELC v1 decoding.
public enum AELCDecoder {

    /// One-shot decode of a complete AELC stream.
    public static func decode(
        _ data: Data,
        channelLayout: AEChannelLayout? = nil,
        sampleRate: Double = 44_100
    ) throws(AEError) -> (pcm: AEIntegerPCM, info: AELCStreamInfo) {
        let info = try AELCEncoder.inspect(data)
        guard info.totalFrames <= Int64(Int.max) else {
            throw .limit("AELC stream declares an impossible frame count.")
        }
        let frames = Int(info.totalFrames)
        let channels = info.channelCount
        guard channels <= AELimits.maximumChannels else {
            throw .limit("AELC stream declares too many channels.")
        }

        var planar = AEPlanarBuffer(channelCount: channels, frameCount: frames)
        var decodedFrames: Int64 = 0
        let status: Int32 = planar.withMutablePointers { pointers in
            data.withUnsafeBytes { input in
                pointers.withUnsafeBufferPointer { planeBuffer in
                    guard let planeBase = planeBuffer.baseAddress,
                          let inputBase = input.bindMemory(to: UInt8.self).baseAddress
                    else { return Int32(-1) }
                    return Int32(ae_aelc_decode(
                        inputBase,
                        input.count,
                        planeBase,
                        Int32(channels),
                        Int64(frames),
                        &decodedFrames
                    ))
                }
            }
        }
        try AELCStatus.throwIfNeeded(status, operation: "decode")
        guard decodedFrames == Int64(frames) else {
            throw AEError(
                code: .verificationFailed,
                message: "AELC decoded \(decodedFrames) frames, expected \(frames)."
            )
        }

        let layout = channelLayout ?? Self.defaultLayout(channels: channels)
        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: info.sampleFormat,
            channelLayout: layout,
            codec: "AELC"
        )
        guard let pcm = AEIntegerPCM.validated(format: format, channels: planar.planes()) else {
            throw AEError(code: .internalFailure, message: "AELC produced an invalid PCM layout.")
        }
        return (pcm, info)
    }

    static func defaultLayout(channels: Int) -> AEChannelLayout {
        switch channels {
        case 1: .mono
        case 2: .stereo
        case 3: .stereo21
        case 4: .quad
        case 6: .surround51
        case 8: .surround71
        case 9: .ambisonic(order: 2)
        case 16: .ambisonic(order: 3)
        default: .discrete(count: channels)
        }
    }
}

// MARK: - Incremental decoding

/// Streaming AELC decoder for packets arriving out of a container or network transport.
///
/// This type is safe to hand between threads; access is serialized with a lock and never runs on an
/// audio thread. Decoded audio is copied out into caller-owned planes.
public final class AELCIncrementalDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var info: AELCStreamInfo?

    public init() {}

    deinit {
        if let handle { ae_aelc_decoder_destroy(handle) }
    }

    /// Appends encoded bytes. Every complete frame is decoded immediately.
    public func feed(_ data: Data) throws(AEError) {
        lock.lock()
        defer { lock.unlock() }
        let decoder = try ensureHandle()
        let status = data.withUnsafeBytes { buffer -> Int32 in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return Int32(-2) }
            return Int32(ae_aelc_decoder_feed(decoder, base, buffer.count))
        }
        try AELCStatus.throwIfNeeded(status, operation: "stream feed")
        if info == nil {
            var channels: Int32 = 0
            var bitDepth: Int32 = 0
            var totalFrames: Int64 = 0
            let infoStatus = Int32(ae_aelc_decoder_info(decoder, &channels, &bitDepth, &totalFrames))
            if infoStatus == 0, channels > 0 {
                info = AELCStreamInfo(
                    channelCount: Int(channels),
                    bitDepth: Int(bitDepth),
                    totalFrames: totalFrames,
                    profile: .balanced,
                    streamCRC32C: 0
                )
            }
        }
    }

    /// Stream metadata once the 20-byte header has been fed.
    public var streamInfo: AELCStreamInfo? {
        lock.lock()
        defer { lock.unlock() }
        return info
    }

    /// Number of decoded frames ready to read.
    public var framesAvailable: Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return 0 }
        return ae_aelc_decoder_frames_available(handle)
    }

    /// Copies up to `requestFrames` frames into the supplied planes.
    @discardableResult
    public func read(into planes: inout [[Int32]], requestFrames: Int) throws(AEError) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else {
            throw AEError(code: .invalidState, message: "The decoder has not received a stream header.")
        }
        guard requestFrames >= 0 else { throw .invalid("Negative frame request.") }
        var planar = AEPlanarBuffer(planes: planes)
        guard planar.frameCount >= requestFrames, planar.channelCount > 0 else {
            throw .invalid("Decode planes are smaller than the requested frame count.")
        }
        var read: Int64 = -1
        planar.withMutablePointers { pointers in
            pointers.withUnsafeBufferPointer { planeBuffer in
                read = ae_aelc_decoder_read(handle, planeBuffer.baseAddress, Int64(requestFrames))
            }
        }
        if read < 0 {
            throw AEError(code: .integrityFailure, message: "AELC streaming decode failed.")
        }
        planes = planar.planes().map { Array($0.prefix(Int(read))) }
        return read
    }

    /// Seeks within the fed stream. Requires the complete stream to be present.
    public func seek(toFrame frame: Int64) throws(AEError) {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else {
            throw AEError(code: .invalidState, message: "The decoder has not received a stream header.")
        }
        let status = Int32(ae_aelc_decoder_seek(handle, frame))
        try AELCStatus.throwIfNeeded(status, operation: "seek")
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        if let handle {
            ae_aelc_decoder_reset(handle)
            info = nil
        }
    }

    private func ensureHandle() throws(AEError) -> OpaquePointer {
        if let handle { return handle }
        guard let created = ae_aelc_decoder_create() else {
            throw .limit("Unable to create an AELC streaming decoder.")
        }
        handle = created
        return created
    }
}
