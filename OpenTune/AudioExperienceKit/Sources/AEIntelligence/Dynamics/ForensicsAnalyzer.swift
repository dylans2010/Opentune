import Foundation

/// Mastering forensics: clipping, inter-sample peaks, DC offset, correlation and a clearly labelled
/// high-frequency shelf heuristic.
public struct ForensicsAnalyzer: Sendable {
    public var clippingThreshold: Float
    public var minimumClippingRun: Int

    public init(clippingThreshold: Float = 0.999_99, minimumClippingRun: Int = 2) {
        self.clippingThreshold = clippingThreshold
        self.minimumClippingRun = max(1, minimumClippingRun)
    }

    public func analyze(channels: [[Float]], sampleRate: Double, spectrogram: AESpectrogram?) -> AEForensics {
        var clippingRuns = 0
        var clippingSamples = 0
        var dcSum = 0.0
        var totalSamples = 0

        for channel in channels {
            var run = 0
            for value in channel {
                if abs(value) >= clippingThreshold {
                    run += 1
                    clippingSamples += 1
                } else {
                    if run >= minimumClippingRun { clippingRuns += 1 }
                    run = 0
                }
                dcSum += Double(value)
                totalSamples += 1
            }
            if run >= minimumClippingRun { clippingRuns += 1 }
        }

        let dcOffset = totalSamples > 0 ? dcSum / Double(totalSamples) : 0

        // Inter-sample peak density: oversampled samples above full scale per second.
        var ispCount = 0
        if let first = channels.first, sampleRate > 0 {
            let limit = min(first.count, Int(sampleRate * 30))
            let excerpt = Array(first.prefix(limit))
            let oversampled = AEOversampler4x().upsample(excerpt)
            for value in oversampled where abs(value) > 1 { ispCount += 1 }
            let seconds = Double(limit) / sampleRate
            ispCount = seconds > 0 ? Int(Double(ispCount) / seconds) : 0
        }

        // Stereo correlation and histogram.
        var correlationMean: Double?
        var histogram: [Int] = []
        if channels.count >= 2 {
            let left = channels[0]
            let right = channels[1]
            let count = min(left.count, right.count)
            var sums = [Double](repeating: 0, count: 20)
            var blocks = 0
            let blockSize = max(1, Int(0.05 * sampleRate))
            var start = 0
            var correlationSum = 0.0
            while start + blockSize <= count {
                var sumLR = 0.0
                var sumLL = 0.0
                var sumRR = 0.0
                for index in start..<(start + blockSize) {
                    let l = Double(left[index])
                    let r = Double(right[index])
                    sumLR += l * r
                    sumLL += l * l
                    sumRR += r * r
                }
                let denominator = (sumLL * sumRR).squareRoot()
                let correlation = denominator > 1e-12 ? sumLR / denominator : 0
                correlationSum += correlation
                let bucket = min(19, max(0, Int((correlation + 1) / 2 * 20)))
                sums[bucket] += 1
                blocks += 1
                start += blockSize
            }
            if blocks > 0 {
                correlationMean = correlationSum / Double(blocks)
                histogram = sums.map { Int($0) }
            }
        }

        return AEForensics(
            clippingRunCount: clippingRuns,
            clippingSampleCount: clippingSamples,
            interSamplePeakDensity: Double(ispCount),
            dcOffset: dcOffset,
            stereoCorrelationMean: correlationMean,
            correlationHistogram: histogram,
            lossyShelfHeuristic: spectrogram.flatMap { shelfHeuristic(spectrogram: $0) }
        )
    }

    /// A spectral heuristic only: finds an unusually sharp high-frequency cutoff. It never asserts
    /// that a file is lossy, and it is suppressed when the source simply lacks high-frequency content.
    public func shelfHeuristic(spectrogram: AESpectrogram) -> AELossyShelfHeuristic? {
        guard spectrogram.frameCount > 1 else { return nil }
        let stride = max(1, spectrogram.frameCount / 50)
        var average = [Double](repeating: 0, count: spectrogram.binCount)
        var frames = 0
        var frame = 0
        while frame < spectrogram.frameCount {
            for bin in 0..<spectrogram.binCount {
                average[bin] += Double(spectrogram.magnitude(frame: frame, bin: bin))
            }
            frames += 1
            frame += stride
        }
        guard frames > 0 else { return nil }
        average = average.map { $0 / Double(frames) }

        let binWidth = spectrogram.sampleRate / Double((spectrogram.binCount - 1) * 2)
        let lowBin = max(1, Int(1_000 / binWidth))
        let highBin = min(spectrogram.binCount - 1, Int(20_000 / binWidth))
        guard highBin > lowBin else { return nil }
        let reference = average[lowBin..<highBin].max() ?? 0
        guard reference > 0 else { return nil }

        // Highest bin above 1 % of the in-band maximum.
        var highest = lowBin
        for bin in lowBin..<highBin where average[bin] > reference * 0.01 {
            highest = bin
        }
        let cutoff = Double(highest) * binWidth
        let nyquist = spectrogram.sampleRate / 2

        // Only flag a cutoff that is sharp and well below typical lossless bandwidth.
        guard cutoff < 20_000, cutoff < nyquist * 0.92 else { return nil }
        let below = average[max(lowBin, highest - 8)]
        let drop = below > 0 ? 20 * log10(max(1e-9, below) / max(1e-9, average[highest])) : 0
        guard drop > 25 else { return nil }

        return AELossyShelfHeuristic(
            cutoffHz: cutoff,
            confidence: min(0.8, 0.35 + drop / 200),
            note: "Sharp high-frequency cutoff near \(Int(cutoff)) Hz. This is a spectral heuristic, not proof of a lossy source."
        )
    }
}
