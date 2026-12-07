import Foundation

/// Frame-level spectral descriptors.
public enum AESpectralDescriptors {

    public struct Frame {
        public var centroidHz: Double
        public var bandwidthHz: Double
        public var rolloff85Hz: Double
        public var rolloff95Hz: Double
        public var flatness: Double
        public var flux: Double
        public var rms: Double
        public var contrast7: [Double]
    }

    public static func analyze(
        spectrogram: AESpectrogram,
        frame: Int,
        previous: ArraySlice<Float>?,
        minimumFrequency: Double = 40,
        maximumFrequency: Double = 16_000
    ) -> Frame {
        let bins = spectrogram.binCount
        let binWidth = spectrogram.sampleRate / Double((bins - 1) * 2)
        let lowBin = max(1, Int(minimumFrequency / binWidth))
        let highBin = min(bins - 1, Int(maximumFrequency / binWidth))
        guard highBin > lowBin else {
            return Frame(centroidHz: 0, bandwidthHz: 0, rolloff85Hz: 0, rolloff95Hz: 0, flatness: 0, flux: 0, rms: 0, contrast7: [])
        }

        var magnitudeSum = 0.0
        var weightedSum = 0.0
        var energy = 0.0
        var logSum = 0.0
        var flux = 0.0
        var count = 0
        var peaks: [Double] = []
        peaks.reserveCapacity(highBin - lowBin)

        for bin in lowBin...highBin {
            let magnitude = Double(spectrogram.magnitude(frame: frame, bin: bin))
            let power = magnitude * magnitude
            let frequency = Double(bin) * binWidth
            magnitudeSum += magnitude
            weightedSum += frequency * power
            energy += power
            logSum += log(max(1e-12, power))
            count += 1
            if let previous, previous.indices.contains(bin) {
                let delta = magnitude - Double(previous[bin])
                if delta > 0 { flux += delta }
            }
            peaks.append(power)
        }

        guard magnitudeSum > 0 else {
            return Frame(centroidHz: 0, bandwidthHz: 0, rolloff85Hz: 0, rolloff95Hz: 0, flatness: 0, flux: flux, rms: 0, contrast7: [])
        }

        let centroid = weightedSum / max(1e-12, energy)
        var variance = 0.0
        for bin in lowBin...highBin {
            let magnitude = Double(spectrogram.magnitude(frame: frame, bin: bin))
            let power = magnitude * magnitude
            let frequency = Double(bin) * binWidth
            variance += power * pow(frequency - centroid, 2)
        }
        let bandwidth = (variance / max(1e-12, energy)).squareRoot()

        // Rolloff is computed over the power distribution.
        var cumulative: [Double] = []
        cumulative.reserveCapacity(peaks.count)
        var running = 0.0
        for power in peaks {
            running += power
            cumulative.append(running)
        }
        let total = max(1e-12, running)
        func rolloff(_ fraction: Double) -> Double {
            let target = total * fraction
            let index = cumulative.firstIndex { $0 >= target } ?? (cumulative.count - 1)
            return Double(lowBin + index) * binWidth
        }

        let arithmetic = energy / Double(max(1, count))
        let geometric = exp(logSum / Double(max(1, count)))
        let flatness = arithmetic > 0 ? min(1, geometric / arithmetic) : 0

        // Seven octave-ish bands between 40 Hz and 16 kHz.
        let edges: [Double] = [40, 100, 250, 600, 1_500, 3_500, 7_000, 16_000]
        var contrast = [Double](repeating: 0, count: 7)
        let meanPower = max(1e-12, energy / Double(max(1, count)))
        for band in 0..<7 {
            let bandLow = max(lowBin, Int(edges[band] / binWidth))
            let bandHigh = min(highBin, Int(edges[band + 1] / binWidth))
            guard bandHigh > bandLow else { continue }
            var bandPeak = 0.0
            var bandSum = 0.0
            for bin in bandLow...bandHigh {
                let magnitude = Double(spectrogram.magnitude(frame: frame, bin: bin))
                bandPeak = max(bandPeak, magnitude * magnitude)
                bandSum += magnitude * magnitude
            }
            let bandMean = bandSum / Double(bandHigh - bandLow + 1)
            contrast[band] = 10 * log10(max(1e-12, (bandPeak - bandMean) / meanPower))
        }

        return Frame(
            centroidHz: centroid,
            bandwidthHz: bandwidth,
            rolloff85Hz: rolloff(0.85),
            rolloff95Hz: rolloff(0.95),
            flatness: flatness,
            flux: flux,
            rms: (energy / Double(max(1, count))).squareRoot(),
            contrast7: contrast
        )
    }

    /// Median-filter HPSS ratio: harmonic energy over total energy.
    public static func harmonicPercussiveRatio(spectrogram: AESpectrogram, timeRadius: Int = 4, frequencyRadius: Int = 4) -> Double {
        guard spectrogram.frameCount > 0 else { return 0 }
        let stride = max(1, spectrogram.frameCount / 200)
        var harmonic = 0.0
        var percussive = 0.0
        var frame = 0
        while frame < spectrogram.frameCount {
            for bin in Swift.stride(from: 2, to: spectrogram.binCount, by: 8) {
                var timeWindow: [Float] = []
                for offset in -timeRadius...timeRadius {
                    timeWindow.append(spectrogram.magnitude(frame: frame + offset, bin: bin))
                }
                timeWindow.sort()
                var frequencyWindow: [Float] = []
                for offset in -frequencyRadius...frequencyRadius {
                    frequencyWindow.append(spectrogram.magnitude(frame: frame, bin: bin + offset))
                }
                frequencyWindow.sort()
                let h = Double(timeWindow[timeWindow.count / 2])
                let p = Double(frequencyWindow[frequencyWindow.count / 2])
                harmonic += h * h
                percussive += p * p
            }
            frame += stride
        }
        let total = harmonic + percussive
        return total > 0 ? harmonic / total : 0
    }
}

/// Aggregates frame descriptors into the persisted spectral summary.
public struct AESpectralAccumulator: Sendable {
    private(set) var centroidSum = 0.0
    private(set) var bandwidthSum = 0.0
    private(set) var rolloff85Sum = 0.0
    private(set) var rolloff95Sum = 0.0
    private(set) var fluxSum = 0.0
    private(set) var flatnessSum = 0.0
    private(set) var contrastSum = [Double](repeating: 0, count: 7)
    private(set) var mfccSum = [Double](repeating: 0, count: 13)
    private(set) var frameCount = 0

    public init() {}

    public mutating func add(frame: AESpectralDescriptors.Frame, mfcc: [Double]) {
        centroidSum += frame.centroidHz
        bandwidthSum += frame.bandwidthHz
        rolloff85Sum += frame.rolloff85Hz
        rolloff95Sum += frame.rolloff95Hz
        fluxSum += frame.flux
        flatnessSum += frame.flatness
        if frame.contrast7.count == 7 {
            for index in 0..<7 { contrastSum[index] += frame.contrast7[index] }
        }
        for index in 0..<min(13, mfcc.count) { mfccSum[index] += mfcc[index] }
        frameCount += 1
    }

    public func summary(harmonicPercussiveRatio: Double) -> AESpectralSummary? {
        guard frameCount > 0 else { return nil }
        let n = Double(frameCount)
        return AESpectralSummary(
            centroidHz: centroidSum / n,
            bandwidthHz: bandwidthSum / n,
            rolloff85Hz: rolloff85Sum / n,
            rolloff95Hz: rolloff95Sum / n,
            fluxMean: fluxSum / n,
            flatnessMean: flatnessSum / n,
            contrast7: contrastSum.map { $0 / n },
            harmonicPercussiveRatio: harmonicPercussiveRatio,
            mfccMean: mfccSum.map { $0 / n }
        )
    }
}
