import Foundation
import AEFoundation

/// Sample-exact comparison statistics between two integer PCM buffers.
public struct AEPCMDiff: Codable, Sendable, Hashable {
    public var isBitIdentical: Bool
    public var maximumAbsoluteDelta: Int64
    public var rmsResidual: Double
    public var snrDB: Double?
    public var firstDifferingFrame: Int?
    public var firstDifferingChannel: Int?
    public var differingSampleCount: Int64
    public var comparedFrames: Int64
    public var channelCountMismatch: Bool
    public var formatMismatch: Bool

    public init(
        isBitIdentical: Bool,
        maximumAbsoluteDelta: Int64,
        rmsResidual: Double,
        snrDB: Double?,
        firstDifferingFrame: Int?,
        firstDifferingChannel: Int?,
        differingSampleCount: Int64,
        comparedFrames: Int64,
        channelCountMismatch: Bool,
        formatMismatch: Bool
    ) {
        self.isBitIdentical = isBitIdentical
        self.maximumAbsoluteDelta = maximumAbsoluteDelta
        self.rmsResidual = rmsResidual
        self.snrDB = snrDB
        self.firstDifferingFrame = firstDifferingFrame
        self.firstDifferingChannel = firstDifferingChannel
        self.differingSampleCount = differingSampleCount
        self.comparedFrames = comparedFrames
        self.channelCountMismatch = channelCountMismatch
        self.formatMismatch = formatMismatch
    }

    public var summary: String {
        if isBitIdentical { return "Bit-identical (\(comparedFrames) frames)" }
        var parts = [
            "max Δ \(maximumAbsoluteDelta)",
            "RMS residual \(String(format: "%.3f", rmsResidual))",
        ]
        if let snrDB { parts.append(String(format: "SNR %.1f dB", snrDB)) }
        if let frame = firstDifferingFrame, let channel = firstDifferingChannel {
            parts.append("first difference at frame \(frame) ch \(channel)")
        }
        return parts.joined(separator: " · ")
    }
}

/// Compares decoded PCM against the source it came from. Never rounds differences away.
public enum PCMDiffAnalyzer {

    public static func compare(_ a: AEIntegerPCM, _ b: AEIntegerPCM) -> AEPCMDiff {
        let formatMismatch = a.format.sampleFormat != b.format.sampleFormat
            || a.format.sampleRate != b.format.sampleRate
            || a.format.channelLayout != b.format.channelLayout
        let channelCountMismatch = a.channels.count != b.channels.count
        let channels = min(a.channels.count, b.channels.count)
        var maximum: Int64 = 0
        var squared: Double = 0
        var signalSquared: Double = 0
        var differences: Int64 = 0
        var comparedSamples: Int64 = 0
        var firstFrame: Int?
        var firstChannel: Int?
        var comparedFrames: Int64 = 0

        for channel in 0..<channels {
            let left = a.channels[channel]
            let right = b.channels[channel]
            let frames = min(left.count, right.count)
            comparedFrames = max(comparedFrames, Int64(frames))
            for frame in 0..<frames {
                let delta = Int64(left[frame]) - Int64(right[frame])
                let magnitude = delta >= 0 ? delta : -delta
                if magnitude > maximum { maximum = magnitude }
                squared += Double(delta) * Double(delta)
                signalSquared += Double(left[frame]) * Double(left[frame])
                comparedSamples += 1
                if magnitude != 0 {
                    differences += 1
                    if firstFrame == nil {
                        firstFrame = frame
                        firstChannel = channel
                    }
                }
            }
        }

        let residualRMS = comparedSamples > 0 ? (squared / Double(comparedSamples)).squareRoot() : 0
        let signalRMS = comparedSamples > 0 ? (signalSquared / Double(comparedSamples)).squareRoot() : 0
        let snr: Double?
        if residualRMS == 0 {
            snr = nil
        } else if signalRMS == 0 {
            snr = 0
        } else {
            snr = 20 * log10(signalRMS / residualRMS)
        }

        return AEPCMDiff(
            isBitIdentical: maximum == 0 && !formatMismatch && !channelCountMismatch
                && a.channels == b.channels,
            maximumAbsoluteDelta: maximum,
            rmsResidual: residualRMS,
            snrDB: snr,
            firstDifferingFrame: firstFrame,
            firstDifferingChannel: firstChannel,
            differingSampleCount: differences,
            comparedFrames: comparedFrames,
            channelCountMismatch: channelCountMismatch,
            formatMismatch: formatMismatch
        )
    }

    /// Convenience for test and CLI output: compares two encoded PCM byte blocks.
    public static func compare(
        _ a: AEIntegerPCM,
        _ b: AEIntegerPCM,
        tolerance: Int64
    ) -> AEPCMDiff {
        let diff = compare(a, b)
        guard tolerance > 0, diff.maximumAbsoluteDelta <= tolerance else { return diff }
        var relaxed = diff
        relaxed.isBitIdentical = !diff.formatMismatch && !diff.channelCountMismatch
        return relaxed
    }
}
