import Foundation

public struct AESilenceBounds: Sendable, Codable, Hashable {
    public var leadingSilenceSeconds: Double
    public var trailingSilenceSeconds: Double
    public var fadeInSeconds: Double?
    public var fadeOutSeconds: Double?
    public var contentStartSeconds: Double
    public var contentEndSeconds: Double

    public init(
        leadingSilenceSeconds: Double,
        trailingSilenceSeconds: Double,
        fadeInSeconds: Double?,
        fadeOutSeconds: Double?,
        contentStartSeconds: Double,
        contentEndSeconds: Double
    ) {
        self.leadingSilenceSeconds = leadingSilenceSeconds
        self.trailingSilenceSeconds = trailingSilenceSeconds
        self.fadeInSeconds = fadeInSeconds
        self.fadeOutSeconds = fadeOutSeconds
        self.contentStartSeconds = contentStartSeconds
        self.contentEndSeconds = contentEndSeconds
    }
}

/// Detects leading/trailing silence and gradual fade boundaries from a short-window RMS envelope.
public struct SilenceDetector: Sendable {
    public var silenceThresholdDBFS: Double
    public var windowSeconds: Double

    public init(silenceThresholdDBFS: Double = -60, windowSeconds: Double = 0.02) {
        self.silenceThresholdDBFS = silenceThresholdDBFS
        self.windowSeconds = windowSeconds
    }

    public func detect(samples: [[Float]], sampleRate: Double) -> AESilenceBounds? {
        guard sampleRate > 0, let first = samples.first, !first.isEmpty else { return nil }
        let window = max(1, Int(windowSeconds * sampleRate))
        let frameCount = first.count / window
        guard frameCount > 1 else { return nil }
        let threshold = pow(10, silenceThresholdDBFS / 20)

        var levels = [Double](repeating: 0, count: frameCount)
        for frame in 0..<frameCount {
            var energy = 0.0
            var count = 0
            for channel in samples {
                let upper = min(channel.count, (frame + 1) * window)
                guard frame * window < upper else { continue }
                for index in (frame * window)..<upper {
                    let value = Double(channel[index])
                    energy += value * value
                    count += 1
                }
            }
            levels[frame] = count > 0 ? (energy / Double(count)).squareRoot() : 0
        }

        guard let firstAudible = levels.firstIndex(where: { $0 > threshold }) else {
            return AESilenceBounds(
                leadingSilenceSeconds: Double(first.count) / sampleRate,
                trailingSilenceSeconds: Double(first.count) / sampleRate,
                fadeInSeconds: nil,
                fadeOutSeconds: nil,
                contentStartSeconds: Double(first.count) / sampleRate,
                contentEndSeconds: Double(first.count) / sampleRate
            )
        }
        let lastAudible = levels.lastIndex(where: { $0 > threshold }) ?? firstAudible

        let leading = Double(firstAudible) * windowSeconds
        let trailing = Double(frameCount - 1 - lastAudible) * windowSeconds

        // A fade is a region longer than 120 ms where the level rises/falls consistently.
        var fadeIn: Double?
        if firstAudible > 2 {
            let inspectStart = max(0, firstAudible - Int(1.0 / windowSeconds))
            let region = levels[inspectStart..<firstAudible]
            if region.count >= 6, region.last! > region.first! * 2 {
                fadeIn = Double(firstAudible - inspectStart) * windowSeconds
            }
        }
        var fadeOut: Double?
        if lastAudible < frameCount - 3 {
            let inspectEnd = min(frameCount, lastAudible + Int(1.0 / windowSeconds) + 1)
            if inspectEnd > lastAudible {
                let region = levels[lastAudible..<inspectEnd]
                if region.count >= 6, region.first! > region.last! * 2 {
                    fadeOut = Double(inspectEnd - lastAudible) * windowSeconds
                }
            }
        }

        return AESilenceBounds(
            leadingSilenceSeconds: leading,
            trailingSilenceSeconds: trailing,
            fadeInSeconds: fadeIn,
            fadeOutSeconds: fadeOut,
            contentStartSeconds: leading,
            contentEndSeconds: Double(first.count) / sampleRate - trailing
        )
    }
}
