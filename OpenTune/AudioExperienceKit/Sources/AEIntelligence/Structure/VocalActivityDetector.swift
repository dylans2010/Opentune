import Foundation

/// Estimates vocal activity from spectral energy concentration in the 300 Hz–3.5 kHz band.
///
/// This is an energy heuristic, not a trained vocal detector. The returned map always says so.
public struct VocalActivityDetector: Sendable {
    public var frameSeconds: Double
    public var relativeThreshold: Double

    public init(frameSeconds: Double = 0.1, relativeThreshold: Double = 0.32) {
        self.frameSeconds = frameSeconds
        self.relativeThreshold = relativeThreshold
    }

    public func detect(spectrogram: AESpectrogram, duration: Double) -> AEVocalActivityMap? {
        guard spectrogram.frameCount > 1, duration > 0 else { return nil }
        let binWidth = spectrogram.sampleRate / Double((spectrogram.binCount - 1) * 2)
        let vocalLow = max(1, Int(300 / binWidth))
        let vocalHigh = max(vocalLow + 1, min(spectrogram.binCount - 1, Int(3_500 / binWidth)))
        let bodyLow = max(1, Int(100 / binWidth))
        let bodyHigh = max(bodyLow + 1, min(spectrogram.binCount - 1, Int(8_000 / binWidth)))

        let framesPerCell = max(1, Int(frameSeconds * spectrogram.frameRate))
        let cellCount = max(1, spectrogram.frameCount / framesPerCell)
        var mask = [Bool](repeating: false, count: cellCount)
        var ratios = [Double](repeating: 0, count: cellCount)
        var vocalEnergyDB = [Double](repeating: -120, count: cellCount)

        for cell in 0..<cellCount {
            var vocal = 0.0
            var body = 0.0
            for frame in (cell * framesPerCell)..<min(spectrogram.frameCount, (cell + 1) * framesPerCell) {
                for bin in bodyLow...bodyHigh {
                    let value = Double(spectrogram.magnitude(frame: frame, bin: bin))
                    body += value * value
                    if bin >= vocalLow && bin <= vocalHigh { vocal += value * value }
                }
            }
            ratios[cell] = body > 1e-12 ? vocal / body : 0
            vocalEnergyDB[cell] = vocal > 1e-12 ? 10 * log10(vocal) : -120
        }

        let sorted = ratios.sorted()
        let median = sorted[sorted.count / 2]
        let peak = sorted.last ?? 0
        let threshold = max(relativeThreshold * max(peak, 1e-9), median * 1.15)
        for cell in 0..<cellCount {
            mask[cell] = ratios[cell] >= threshold && vocalEnergyDB[cell] > -70
        }
        // Fill single-cell holes so the mask is usable for transitions.
        if cellCount > 2 {
            for cell in 1..<(cellCount - 1) where !mask[cell] && mask[cell - 1] && mask[cell + 1] {
                mask[cell] = true
            }
        }
        let confidence = peak > 0 ? min(0.6, max(0.15, (peak - median) / max(1e-9, peak))) : 0.1
        let averageEnergy = vocalEnergyDB.reduce(0, +) / Double(vocalEnergyDB.count)
        return AEVocalActivityMap(
            frameRate: 1 / frameSeconds,
            mask: mask,
            vocalBandEnergyDB: averageEnergy,
            confidence: confidence,
            note: "Estimated from spectral energy in 300–3500 Hz. Not a trained vocal detector."
        )
    }
}
