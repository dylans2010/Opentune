import Accelerate

/// Band-limited oscillators rendered offline, at a fixed pitch or along a
/// per-sample frequency curve.
public struct OscillatorEngine: Sendable {
    public enum Waveform: Sendable, CaseIterable {
        case sine
        case triangle
        /// A sawtooth built from a few harmonics that roll off faster than a
        /// true saw's, so it is warm rather than buzzy and never aliases.
        case softSaw
    }

    public let sampleRate: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    public func render(_ waveform: Waveform, frequency: Float, frameCount: Int, phase: Float = 0) -> [Float] {
        guard frameCount > 0 else { return [] }
        let increment = 2 * Double.pi * Double(frequency) / sampleRate
        var phases = [Float](repeating: 0, count: frameCount)
        var current = Double(phase)
        for index in 0..<frameCount {
            phases[index] = Float(current)
            current += increment
            if current >= 2 * .pi { current -= 2 * .pi }
        }
        return shape(phases, waveform, highestFrequency: frequency)
    }

    /// Renders along `frequencies`, one value per sample, for glides and vibrato.
    public func render(_ waveform: Waveform, frequencies: [Float], phase: Float = 0) -> [Float] {
        guard !frequencies.isEmpty else { return [] }
        let scale = 2 * Double.pi / sampleRate
        var phases = [Float](repeating: 0, count: frequencies.count)
        var current = Double(phase)
        for index in frequencies.indices {
            phases[index] = Float(current)
            current += Double(frequencies[index]) * scale
            if current >= 2 * .pi { current -= 2 * .pi }
        }
        return shape(phases, waveform, highestFrequency: vDSP.maximum(frequencies))
    }

    /// A frequency curve from `start` to `end` that moves by equal musical
    /// intervals; `ease` above 1 arrives gently.
    public static func sweep(from start: Float, to end: Float, frameCount: Int, ease: Float = 1) -> [Float] {
        guard frameCount > 0, start > 0, end > 0 else { return [] }
        let ratio = log(end / start)
        return (0..<frameCount).map { index in
            let progress = Float(index) / Float(max(frameCount - 1, 1))
            return start * exp(ratio * (1 - pow(1 - progress, ease)))
        }
    }

    private func shape(_ phases: [Float], _ waveform: Waveform, highestFrequency: Float) -> [Float] {
        switch waveform {
        case .sine:
            return vForce.sin(phases)
        case .triangle:
            return vDSP.multiply(2 / .pi, vForce.asin(vForce.sin(phases)))
        case .softSaw:
            let nyquistLimit = Int(0.45 * Float(sampleRate) / max(highestFrequency, 1))
            let harmonics = max(1, min(10, nyquistLimit))
            var output = [Float](repeating: 0, count: phases.count)
            var total: Float = 0
            for harmonic in 1...harmonics {
                let weight = 1 / pow(Float(harmonic), 1.4)
                total += weight
                let partial = vForce.sin(vDSP.multiply(Float(harmonic), phases))
                vDSP.add(multiplication: (partial, weight), output, result: &output)
            }
            return vDSP.multiply(1 / total, output)
        }
    }
}
