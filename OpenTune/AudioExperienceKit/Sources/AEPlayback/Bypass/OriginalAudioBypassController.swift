import Foundation
import AEFoundation

public struct AEOriginalAudioRenderResult: Sendable {
    public var pcm: AEIntegerPCM
    public var maximumSampleDifference: Int64

    public init(pcm: AEIntegerPCM, maximumSampleDifference: Int64) {
        self.pcm = pcm
        self.maximumSampleDifference = maximumSampleDifference
    }

    public var isBitIdentical: Bool { maximumSampleDifference == 0 }
}

public struct OriginalAudioBypassController: Sendable {
    public init() {}

    public func render(_ pcm: AEIntegerPCM) -> AEOriginalAudioRenderResult {
        let copy = AEIntegerPCM(format: pcm.format, channels: pcm.channels)
        return AEOriginalAudioRenderResult(pcm: copy, maximumSampleDifference: copy.maximumDifference(from: pcm))
    }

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

    public func classification(hasExclusiveRateMatchedDAC: Bool) -> AEFidelityClass {
        hasExclusiveRateMatchedDAC ? .bitPerfectHardwarePath : .unprocessedApplicationOutput
    }
}
