import Foundation

/// Multi-band spectral-flux onset strength function.
public struct AEOnsetEnvelope: Sendable {
    public let values: [Double]
    public let lowBand: [Double]
    public let midBand: [Double]
    public let highBand: [Double]
    public let frameRate: Double
    /// How late the *acoustic* onset is relative to the frame that first detects it.
    ///
    /// Spectral flux rises as a transient enters the analysis window, so a frame-aligned STFT
    /// reports an onset roughly half a window early. Consumers that need wall-clock times (the
    /// beat grid, cue points) add this offset; feature extraction does not need it.
    public let timeOffsetSeconds: Double

    public init(
        values: [Double],
        lowBand: [Double],
        midBand: [Double],
        highBand: [Double],
        frameRate: Double,
        timeOffsetSeconds: Double = 0
    ) {
        self.values = values
        self.lowBand = lowBand
        self.midBand = midBand
        self.highBand = highBand
        self.frameRate = frameRate
        self.timeOffsetSeconds = timeOffsetSeconds
    }

    public var durationSeconds: Double { frameRate > 0 ? Double(values.count) / frameRate : 0 }

    public func time(ofFrame frame: Int) -> Double { Double(frame) / frameRate }
}

public struct OnsetDetector: Sendable {
    public var lowBandRange: ClosedRange<Double> = 30...180
    public var midBandRange: ClosedRange<Double> = 180...2_000
    public var highBandRange: ClosedRange<Double> = 2_000...16_000

    public init() {}

    public func envelope(spectrogram: AESpectrogram) -> AEOnsetEnvelope {
        let frames = spectrogram.frameCount
        guard frames > 1 else {
            return AEOnsetEnvelope(values: [], lowBand: [], midBand: [], highBand: [], frameRate: spectrogram.frameRate)
        }
        let binWidth = spectrogram.sampleRate / Double((spectrogram.binCount - 1) * 2)
        func range(_ hz: ClosedRange<Double>) -> ClosedRange<Int> {
            let low = max(1, Int(hz.lowerBound / binWidth))
            let high = max(low, min(spectrogram.binCount - 1, Int(hz.upperBound / binWidth)))
            return low...high
        }
        let low = range(lowBandRange)
        let mid = range(midBandRange)
        let high = range(highBandRange)

        var total = [Double](repeating: 0, count: frames)
        var lowFlux = [Double](repeating: 0, count: frames)
        var midFlux = [Double](repeating: 0, count: frames)
        var highFlux = [Double](repeating: 0, count: frames)

        for frame in 1..<frames {
            var sum = 0.0
            for (bandRange, storage) in [(low, 0), (mid, 1), (high, 2)] {
                var flux = 0.0
                for bin in bandRange {
                    let current = Double(spectrogram.magnitude(frame: frame, bin: bin))
                    let previous = Double(spectrogram.magnitude(frame: frame - 1, bin: bin))
                    let difference = log1p(current * 100) - log1p(previous * 100)
                    if difference > 0 { flux += difference }
                }
                sum += flux
                switch storage {
                case 0: lowFlux[frame] = flux
                case 1: midFlux[frame] = flux
                default: highFlux[frame] = flux
                }
            }
            total[frame] = sum
        }

        // Remove the local mean so sustained material does not dominate the tempo estimate.
        let window = max(3, Int(0.4 * spectrogram.frameRate))
        var centered = [Double](repeating: 0, count: frames)
        var prefix = [Double](repeating: 0, count: frames + 1)
        for index in 0..<frames { prefix[index + 1] = prefix[index] + total[index] }
        for frame in 0..<frames {
            let lower = max(0, frame - window)
            let upper = min(frames, frame + window)
            let mean = (prefix[upper] - prefix[lower]) / Double(upper - lower)
            centered[frame] = max(0, total[frame] - mean)
        }
        let peak = centered.max() ?? 0
        if peak > 0 { centered = centered.map { $0 / peak } }
        func normalize(_ values: [Double]) -> [Double] {
            let maximum = values.max() ?? 0
            guard maximum > 0 else { return values }
            return values.map { $0 / maximum }
        }
        // fftSize / 2 in seconds: the window used to detect a transient starts that far before the
        // transient's true position, so onset frames lead the audible event by this much.
        let timeOffset = Double(spectrogram.binCount - 1) / spectrogram.sampleRate
        return AEOnsetEnvelope(
            values: centered,
            lowBand: normalize(lowFlux),
            midBand: normalize(midFlux),
            highBand: normalize(highFlux),
            frameRate: spectrogram.frameRate,
            timeOffsetSeconds: timeOffset
        )
    }
}
