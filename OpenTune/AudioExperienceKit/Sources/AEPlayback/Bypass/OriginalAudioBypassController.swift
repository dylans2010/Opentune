import Foundation
import AEFoundation

// MARK: - Result

/// The outcome of an Original Audio render, including the measured null result.
public struct AEOriginalAudioRenderResult: Sendable {
    public var pcm: AEIntegerPCM
    public var maximumSampleDifference: Int64

    public init(pcm: AEIntegerPCM, maximumSampleDifference: Int64) {
        self.pcm = pcm
        self.maximumSampleDifference = maximumSampleDifference
    }

    public var isBitIdentical: Bool { maximumSampleDifference == 0 }
}

// MARK: - Controller

/// Guaranteed bypass path.
///
/// Original Audio performs no gain, EQ, dynamics, spatialisation, resampling or dithering. When the
/// output sample rate differs from the source the controller refuses rather than silently
/// resampling, because a resample would invalidate the bit-perfect claim.
public struct OriginalAudioBypassController: Sendable {
    public init() {}

    /// Returns the input PCM untouched and the measured difference to the source.
    public func render(_ pcm: AEIntegerPCM) -> AEOriginalAudioRenderResult {
        let copy = AEIntegerPCM(format: pcm.format, channels: pcm.channels)
        return AEOriginalAudioRenderResult(pcm: copy, maximumSampleDifference: copy.maximumDifference(from: pcm))
    }

    /// Renders while asserting the destination rate. Throws instead of resampling.
    public func render(
        _ pcm: AEIntegerPCM,
        outputSampleRate: Double
    ) throws(AEError) -> AEOriginalAudioRenderResult {
        guard outputSampleRate == pcm.format.sampleRate else {
            throw .capability(
                "Original Audio cannot resample \(Int(pcm.format.sampleRate)) Hz to \(Int(outputSampleRate)) Hz; use Adaptive mode or match the hardware rate."
            )
        }
        return render(pcm)
    }

    /// The truthful classification for a bypassed session.
    public func classification(hasExclusiveRateMatchedDAC: Bool) -> AEFidelityClass {
        hasExclusiveRateMatchedDAC ? .bitPerfectHardwarePath : .unprocessedApplicationOutput
    }
}
