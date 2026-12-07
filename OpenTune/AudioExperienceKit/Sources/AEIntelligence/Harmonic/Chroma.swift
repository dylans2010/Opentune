import Foundation

/// 36-bin harmonic pitch class profile (three bins per semitone) and its 12-bin fold-down.
public struct ChromaExtractor: Sendable {
    public let binsPerSemitone: Int
    public let minimumFrequency: Double
    public let maximumFrequency: Double
    public let referenceFrequency: Double

    public init(
        binsPerSemitone: Int = 3,
        minimumFrequency: Double = 55,
        maximumFrequency: Double = 4_000,
        referenceFrequency: Double = 440
    ) {
        self.binsPerSemitone = max(1, binsPerSemitone)
        self.minimumFrequency = minimumFrequency
        self.maximumFrequency = maximumFrequency
        self.referenceFrequency = referenceFrequency
    }

    public var binCount: Int { 12 * binsPerSemitone }

    /// Builds a 36-bin HPCP for one frame.
    public func profile(spectrogram: AESpectrogram, frame: Int, tuningCents: Double = 0) -> [Double] {
        var hpcp = [Double](repeating: 0, count: binCount)
        let binWidth = spectrogram.sampleRate / Double((spectrogram.binCount - 1) * 2)
        let lowBin = max(1, Int(minimumFrequency / binWidth))
        let highBin = min(spectrogram.binCount - 1, Int(maximumFrequency / binWidth))
        guard highBin > lowBin else { return hpcp }

        let halfBin = Double(binsPerSemitone - 1) / 2
        for bin in lowBin...highBin {
            let frequency = Double(bin) * binWidth
            let midi = AEMusicTheory.midiNote(forFrequency: frequency, reference: referenceFrequency)
                - tuningCents / 100
            let pitchClass = (midi.truncatingRemainder(dividingBy: 12) + 12).truncatingRemainder(dividingBy: 12)
            // Center the pitch class in the middle of its group of bins so the Gaussian does not
            // wrap most of a tone's energy into the neighbouring semitone.
            let center = pitchClass * Double(binsPerSemitone) + halfBin
            let magnitude = Double(spectrogram.magnitude(frame: frame, bin: bin))
            let power = magnitude * magnitude
            guard power > 0 else { continue }
            let reach = binsPerSemitone
            for offset in -reach...reach {
                let index = Int(center.rounded()) + offset
                let wrapped = ((index % binCount) + binCount) % binCount
                let distance = Double(offset) / Double(binsPerSemitone)
                let weight = exp(-0.5 * pow(distance / 0.45, 2))
                hpcp[wrapped] += power * weight
            }
        }

        let total = hpcp.reduce(0, +)
        if total > 0 { for index in 0..<hpcp.count { hpcp[index] /= total } }
        return hpcp
    }

    /// Averages the profile over a frame range, skipping near-silent frames.
    public func averageProfile(spectrogram: AESpectrogram, from startFrame: Int, to endFrame: Int, tuningCents: Double = 0) -> [Double] {
        var sum = [Double](repeating: 0, count: binCount)
        var frames = 0
        let lower = max(0, startFrame)
        let upper = min(spectrogram.frameCount - 1, endFrame)
        guard upper >= lower else { return sum }
        for frame in lower...upper {
            var energy = 0.0
            for bin in 1..<spectrogram.binCount {
                let value = Double(spectrogram.magnitude(frame: frame, bin: bin))
                energy += value * value
            }
            guard energy > 1e-10 else { continue }
            let profile = self.profile(spectrogram: spectrogram, frame: frame, tuningCents: tuningCents)
            for index in 0..<binCount { sum[index] += profile[index] }
            frames += 1
        }
        if frames > 0 {
            for index in 0..<binCount { sum[index] /= Double(frames) }
        }
        return sum
    }

    /// Folds a 36-bin HPCP into 12 pitch classes.
    public func fold(_ profile: [Double]) -> [Double] {
        var result = [Double](repeating: 0, count: 12)
        for (index, value) in profile.enumerated() {
            let pitchClass = (index / binsPerSemitone) % 12
            result[pitchClass] += value
        }
        let total = result.reduce(0, +)
        if total > 0 { for index in 0..<12 { result[index] /= total } }
        return result
    }

    /// Per-frame chroma (12 bins) used by structure and chord analysis.
    public func chromaSequence(spectrogram: AESpectrogram, tuningCents: Double = 0) -> [[Double]] {
        (0..<spectrogram.frameCount).map { fold(profile(spectrogram: spectrogram, frame: $0, tuningCents: tuningCents)) }
    }
}
