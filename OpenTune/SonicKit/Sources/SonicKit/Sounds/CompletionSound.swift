import Foundation

/// The ending: a rise through the dark, and the chord the whole onboarding has
/// been leaning toward.
public enum CompletionSound {
    /// How long the rise takes to reach its top: it is started this long
    /// before the chord, so the two meet.
    public static let riseLead = 1.9

    /// A controlled expansion: a suspended A chord opening over a low D, with
    /// air rising above it, let go just as the chord arrives.
    public static func rise(sampleRate: Double) -> SonicBuffer {
        let duration = riseLead + 0.4
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: [57, 62, 64], duration: duration, attack: riseLead - 0.05, release: 0.45, cutoff: 3200, seed: 91, sampleRate: sampleRate))
        mix.mix(mono: SignatureSound.subResonance(midi: 38, duration: duration, attack: riseLead, sampleRate: sampleRate), gain: 0.35)
        mix.mix(
            SignatureSound.air(duration: duration, low: 2500, high: 9000, peak: Float(riseLead / duration), seed: 92, sampleRate: sampleRate),
            gain: 0.35
        )
        // The swell keeps gathering until the very end instead of levelling off.
        let lead = Float(riseLead * sampleRate)
        mix.apply(envelope: (0..<mix.frameCount).map { pow(min(Float($0) / lead, 1), 1.6) })
        let wet = ReverbProcessor(decay: 1.2, mix: 0.2).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.26, fadeOut: 0.3)
    }

    /// Home: a D major ninth blooming over a low D, the motif resolving to
    /// F♯ in a soft upward strum of glass, light scattering above, and a long
    /// room for all of it to fade into.
    public static func chord(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: [50, 57, 66, 69, 76], duration: 5.2, attack: 0.4, release: 3.6, cutoff: 3000, seed: 95, sampleRate: sampleRate))
        mix.mix(mono: SignatureSound.subResonance(midi: 38, duration: 3.2, attack: 0.35, sampleRate: sampleRate), gain: 0.4)
        let strum: [(midi: Float, time: Double, gain: Float, pan: Float)] = [
            (74, 0, 0.5, -0.3),
            (78, 0.07, 0.8, 0),
            (81, 0.15, 0.5, 0.3),
            (86, 0.26, 0.4, -0.1),
        ]
        for (index, note) in strum.enumerated() {
            mix.mix(
                mono: SignatureSound.glassTone(midi: note.midi, duration: 3.2, brightness: 0.55, seed: UInt64(96 + index), sampleRate: sampleRate),
                at: note.time,
                gain: note.gain,
                pan: note.pan
            )
        }
        mix.mix(SignatureSound.shimmer(duration: 2.6, count: 16, seed: 99, sampleRate: sampleRate), at: 0.3, gain: 0.3)
        let wet = ReverbProcessor(decay: 4.0, damping: 6000, predelay: 0.022, mix: 0.42, size: 1.25).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.5, fadeOut: 1.0)
    }
}
