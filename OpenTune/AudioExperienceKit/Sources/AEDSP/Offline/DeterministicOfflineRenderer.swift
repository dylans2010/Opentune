import AEFoundation
import CAEDSP
import Foundation

/// Renders a graph over a whole buffer, deterministically.
///
/// Used by verification, export and tests. It is explicitly not a real-time component: it may
/// allocate, and it always processes fixed-size blocks so convolver nodes are valid.
public struct AEDeterministicOfflineRenderer: Sendable {
    public var description: AERenderGraphDescription
    /// Removes the graph's reported latency from the start so output aligns with input.
    public var compensateLatency: Bool

    public init(description: AERenderGraphDescription, compensateLatency: Bool = true) {
        self.description = description
        self.compensateLatency = compensateLatency
    }

    public func render(_ input: AEFloatPCM) throws(AEError) -> AEFloatPCM {
        guard input.channelCount == description.inputChannelCount else {
            throw .invalid(
                "Renderer expects \(description.inputChannelCount) input channels, got \(input.channelCount)."
            )
        }
        let block = description.maximumBlockFrames
        let graph = try AERenderGraphCompiler.compile(description)
        let inputFrames = input.frameCount
        guard inputFrames > 0 else {
            return AEFloatPCM(
                format: input.format,
                channels: Array(repeating: [], count: description.outputChannelCount)
            )
        }

        // Render the latency tail as well so a latency-compensated result has exactly the input length.
        let tail = compensateLatency ? min(graph.totalLatency, block * 4_096) : 0
        let paddedFrames = ((inputFrames + tail + block - 1) / block) * block
        let inputPlanes = input.doubles()
        var outputPlanes = Array(
            repeating: [Double](repeating: 0, count: paddedFrames),
            count: description.outputChannelCount
        )

        let inStorage = (0..<description.inputChannelCount).map { _ in
            UnsafeMutablePointer<Double>.allocate(capacity: block)
        }
        let outStorage = (0..<description.outputChannelCount).map { _ in
            UnsafeMutablePointer<Double>.allocate(capacity: block)
        }
        defer {
            for pointer in inStorage {
                pointer.deinitialize(count: block)
                pointer.deallocate()
            }
            for pointer in outStorage {
                pointer.deinitialize(count: block)
                pointer.deallocate()
            }
        }
        for pointer in inStorage { pointer.initialize(repeating: 0, count: block) }
        for pointer in outStorage { pointer.initialize(repeating: 0, count: block) }

        let inputOptionals: [UnsafePointer<Double>?] = inStorage.map { UnsafePointer($0) }
        var outputOptionals: [UnsafeMutablePointer<Double>?] = outStorage.map { $0 }

        var start = 0
        while start < paddedFrames {
            for channel in 0..<description.inputChannelCount {
                let plane = inStorage[channel]
                for frame in 0..<block {
                    let index = start + frame
                    plane[frame] = index < inputFrames ? inputPlanes[channel][index] : 0
                }
            }
            let processed = inputOptionals.withUnsafeBufferPointer { inputBuffer in
                outputOptionals.withUnsafeMutableBufferPointer { outputBuffer in
                    graph.process(
                        input: inputBuffer.baseAddress!,
                        output: outputBuffer.baseAddress!,
                        frames: block
                    )
                }
            }
            guard processed else {
                throw .invalid("The render graph rejected a \(block)-frame block.")
            }
            for channel in 0..<description.outputChannelCount {
                let plane = outStorage[channel]
                for frame in 0..<block {
                    outputPlanes[channel][start + frame] = plane[frame]
                }
            }
            start += block
        }

        let latency = compensateLatency ? min(graph.totalLatency, paddedFrames) : 0
        let available = paddedFrames - latency
        let outFrames = max(0, min(inputFrames, available))
        var channels: [[Float]] = []
        channels.reserveCapacity(description.outputChannelCount)
        for channel in 0..<description.outputChannelCount {
            var plane = [Float](repeating: 0, count: outFrames)
            for frame in 0..<outFrames {
                plane[frame] = Float(outputPlanes[channel][latency + frame])
            }
            channels.append(plane)
        }

        var format = input.format
        format.channelLayout = description.outputChannelCount == input.channelCount
            ? input.format.channelLayout
            : .discrete(count: description.outputChannelCount)
        format.codec = "LPCM"
        return AEFloatPCM(format: format, channels: channels)
    }
}

// MARK: - Sample rate conversion

/// Stateful polyphase sample-rate conversion at the renderer boundary.
public final class AESampleRateConverter {
    private var resampler: OpaquePointer?
    public let inputRate: Double
    public let outputRate: Double
    public let channelCount: Int

    public init(inputRate: Double, outputRate: Double, channelCount: Int, taps: Int = 64) throws(AEError) {
        guard inputRate > 0, outputRate > 0,
              (1...AELimits.maximumChannels).contains(channelCount)
        else {
            throw .invalid("Invalid sample-rate conversion configuration.")
        }
        self.inputRate = inputRate
        self.outputRate = outputRate
        self.channelCount = channelCount
        guard let resampler = ae_resampler_create(inputRate, outputRate, Int32(channelCount), Int32(max(16, min(taps, 256)))) else {
            throw .limit("Unable to allocate the polyphase resampler.")
        }
        self.resampler = resampler
    }

    deinit { ae_resampler_destroy(resampler) }

    public var latencyFrames: Int { Int(ae_resampler_latency(resampler)) }
    public var totalOutputFrames: Int64 { ae_resampler_total_output(resampler) }

    public func reset() { ae_resampler_reset(resampler) }

    /// Converts a whole planar buffer. Allocates; not for the render thread.
    public func convert(_ input: AEFloatPCM) throws(AEError) -> AEFloatPCM {
        guard input.channelCount == channelCount else {
            throw .invalid("Resampler expects \(channelCount) channels, got \(input.channelCount).")
        }
        let estimated = Int((Double(input.frameCount) * outputRate / inputRate).rounded(.up)) + 64
        let inputPlanes = input.doubles()
        var outputPlanes = Array(repeating: [Double](repeating: 0, count: estimated), count: channelCount)

        let inStorage = (0..<channelCount).map { _ in UnsafeMutablePointer<Double>.allocate(capacity: max(1, input.frameCount)) }
        let outStorage = (0..<channelCount).map { _ in UnsafeMutablePointer<Double>.allocate(capacity: max(1, estimated)) }
        defer {
            for pointer in inStorage {
                pointer.deinitialize(count: max(1, input.frameCount))
                pointer.deallocate()
            }
            for pointer in outStorage {
                pointer.deinitialize(count: max(1, estimated))
                pointer.deallocate()
            }
        }
        for channel in 0..<channelCount {
            for frame in 0..<input.frameCount { inStorage[channel][frame] = inputPlanes[channel][frame] }
            outStorage[channel].initialize(repeating: 0, count: estimated)
        }

        let inOptionals: [UnsafePointer<Double>?] = inStorage.map { UnsafePointer($0) }
        var outOptionals: [UnsafeMutablePointer<Double>?] = outStorage.map { $0 }
        let writtenFrames = inOptionals.withUnsafeBufferPointer { inputBuffer in
            outOptionals.withUnsafeMutableBufferPointer { outputBuffer in
                ae_resampler_process(
                    resampler,
                    inputBuffer.baseAddress!,
                    Int32(input.frameCount),
                    outputBuffer.baseAddress!,
                    Int32(estimated)
                )
            }
        }
        guard writtenFrames >= 0 else { throw .invalid("The resampler rejected the buffer.") }
        let written = Int(writtenFrames)
        for channel in 0..<channelCount {
            for frame in 0..<written { outputPlanes[channel][frame] = outStorage[channel][frame] }
            if written < outputPlanes[channel].count {
                outputPlanes[channel].removeSubrange(written...)
            }
        }

        var format = input.format
        format.sampleRate = outputRate
        format.channelLayout = input.format.channelLayout
        format.codec = "LPCM"
        return AEFloatPCM(
            format: format,
            channels: outputPlanes.map { $0.map(Float.init) }
        )
    }
}
