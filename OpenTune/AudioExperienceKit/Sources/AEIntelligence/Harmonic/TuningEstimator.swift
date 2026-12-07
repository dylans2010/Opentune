import Foundation

/// Estimates the deviation of the recording from A4 = 440 Hz, in cents.
///
/// Peaks are found on a high-resolution Hann-windowed FFT of a mid-track excerpt, refined by
/// parabolic interpolation, and compared with the nearest equal-tempered frequency. The median
/// of strongly weighted peaks is returned so a single inharmonic percussion hit cannot bias it.
public struct TuningEstimator: Sendable {
    public init() {}

    public func estimate(samples: [Float], sampleRate: Double, fftSize: Int = 32_768) -> Double? {
        guard samples.count >= 1_024, sampleRate > 0 else { return nil }
        guard let fft = AEComplexFFT(size: fftSize) else { return nil }

        let windowStart = max(0, samples.count / 2 - fftSize / 2)
        var real = [Double](repeating: 0, count: fftSize)
        var imag = [Double](repeating: 0, count: fftSize)
        for index in 0..<fftSize {
            let sourceIndex = windowStart + index
            let sample = sourceIndex < samples.count ? Double(samples[sourceIndex]) : 0
            let hann = 0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(fftSize))
            real[index] = sample * hann
        }
        fft.forward(real: &real, imag: &imag)

        let binCount = fftSize / 2
        var magnitudes = [Double](repeating: 0, count: binCount)
        for bin in 1..<binCount {
            magnitudes[bin] = (real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot()
        }
        let maximum = magnitudes.max() ?? 0
        guard maximum > 0 else { return nil }

        let binWidth = sampleRate / Double(fftSize)
        var weightedCents: [(cents: Double, weight: Double)] = []
        for bin in 2..<(binCount - 1) {
            let magnitude = magnitudes[bin]
            guard magnitude > maximum * 0.01 else { continue }
            guard magnitude >= magnitudes[bin - 1], magnitude >= magnitudes[bin + 1] else { continue }

            let alpha = max(1e-12, magnitudes[bin - 1])
            let beta = max(1e-12, magnitude)
            let gamma = max(1e-12, magnitudes[bin + 1])
            let denominator = alpha - 2 * beta + gamma
            let offset = abs(denominator) > 1e-12 ? 0.5 * (alpha - gamma) / denominator : 0
            let frequency = (Double(bin) + offset) * binWidth
            guard frequency >= 80, frequency <= 4_000 else { continue }

            let midi = AEMusicTheory.midiNote(forFrequency: frequency)
            let nearest = midi.rounded()
            let cents = (midi - nearest) * 100
            guard abs(cents) <= 50 else { continue }
            weightedCents.append((cents, magnitude * magnitude))
        }
        guard !weightedCents.isEmpty else { return nil }

        weightedCents.sort { $0.cents < $1.cents }
        let totalWeight = weightedCents.reduce(0) { $0 + $1.weight }
        var running = 0.0
        for entry in weightedCents {
            running += entry.weight
            if running >= totalWeight / 2 { return entry.cents }
        }
        return weightedCents.last?.cents
    }
}
