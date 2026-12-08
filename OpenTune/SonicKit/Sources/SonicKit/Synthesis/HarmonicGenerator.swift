import Accelerate
import Foundation

/// Additive synthesis: a tone as a stack of sine partials, each with its own
/// level, tuning and decay.
public struct HarmonicGenerator: Sendable {
    public struct Partial: Sendable, Equatable {
        /// The partial's frequency as a multiple of the fundamental.
        public var ratio: Float
        public var amplitude: Float
        /// Seconds for the partial to fall by 60 dB; zero sustains it.
        public var decay: Double

        public init(ratio: Float, amplitude: Float, decay: Double = 0) {
            self.ratio = ratio
            self.amplitude = amplitude
            self.decay = decay
        }
    }

    public let sampleRate: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    /// Whole-number harmonics whose level falls off as `1 / n^rolloff`: the
    /// higher the rolloff, the rounder the tone.
    public static func warm(harmonics: Int, rolloff: Float) -> [Partial] {
        (1...max(harmonics, 1)).map { Partial(ratio: Float($0), amplitude: 1 / pow(Float($0), rolloff)) }
    }

    /// The partials of a struck glass bar: inharmonic, and the higher they
    /// are the sooner they are gone, which is what reads as glass rather than a bell.
    public static func glass(decay: Double, brightness: Float) -> [Partial] {
        [
            Partial(ratio: 1, amplitude: 1, decay: decay),
            Partial(ratio: 2.756, amplitude: 0.26 * brightness, decay: decay * 0.42),
            Partial(ratio: 5.404, amplitude: 0.11 * brightness, decay: decay * 0.2),
            Partial(ratio: 8.933, amplitude: 0.04 * brightness, decay: decay * 0.1),
        ]
    }

    /// Sums `partials` over `fundamental`. Partials near or above Nyquist are
    /// left out; starting phases come from `seed`, so a render is repeatable.
    public func render(fundamental: Float, partials: [Partial], frameCount: Int, seed: UInt64 = 0) -> [Float] {
        guard frameCount > 0 else { return [] }
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        var noise = NoiseGenerator(seed: seed)
        var output = [Float](repeating: 0, count: frameCount)
        for partial in partials {
            let frequency = fundamental * partial.ratio
            guard frequency < Float(sampleRate) * 0.45, partial.amplitude > 0 else { continue }
            let phase = seed == 0 ? 0 : noise.nextUnit() * 2 * .pi
            var tone = oscillator.render(.sine, frequency: frequency, frameCount: frameCount, phase: phase)
            if partial.decay > 0 {
                // 60 dB is a factor of e^-6.91.
                let rate = Float(6.91 / (partial.decay * sampleRate))
                let envelope = vForce.exp(vDSP.ramp(withInitialValue: 0, increment: -rate, count: frameCount))
                vDSP.multiply(tone, envelope, result: &tone)
            }
            vDSP.add(multiplication: (tone, partial.amplitude), output, result: &output)
        }
        return output
    }
}
