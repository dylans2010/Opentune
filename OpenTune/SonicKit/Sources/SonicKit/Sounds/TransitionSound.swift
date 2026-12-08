import Accelerate
import Foundation

/// The sounds of moving from one thing to the next: a page turning, a page's
/// text arriving, a word of the ending flying in.
public enum TransitionSound {
    /// Open fifths climbing the D pentatonic: D–A, E–B, F♯–C♯, A–E, B–F♯.
    private static let dyads: [(Float, Float)] = [(62, 69), (64, 71), (66, 73), (69, 76), (71, 78)]

    public static let variantCount = 5
    public static let wordCount = 3

    /// The variant page `index` (1 or later) turns with.
    public static func variant(forPage index: Int) -> Int {
        max(index - 1, 0) % variantCount
    }

    /// A page turning: a breath of noise sweeping upward under an open fifth
    /// that swells and lets go.
    public static func pageTransition(_ variant: Int, sampleRate: Double) -> SonicBuffer {
        let dyad = dyads[max(variant, 0) % variantCount]
        let seed = UInt64(40 + variant)
        let frames = Int(1.5 * sampleRate)
        let filter = FilterProcessor(sampleRate: sampleRate)
        var noise = NoiseGenerator(seed: seed)
        var whoosh = filter.swept(
            .bandpass,
            cutoffs: OscillatorEngine.sweep(from: 500, to: 3200, frameCount: frames, ease: 1.6),
            q: 1.4,
            to: noise.pink(frameCount: frames)
        )
        vDSP.multiply(whoosh, EnvelopeGenerator.swell(frameCount: frames, peak: 0.55), result: &whoosh)
        var mix = StereoProcessor.spread(whoosh, delay: 0.011, amount: 0.7, sampleRate: sampleRate)
        mix.apply(gain: 0.5)
        mix.mix(
            SignatureSound.warmPad(midis: [dyad.0, dyad.1], duration: 2.4, attack: 0.7, release: 1.5, cutoff: 2200, seed: seed &+ 100, sampleRate: sampleRate),
            at: 0.1
        )
        let wet = ReverbProcessor(decay: 2.4, mix: 0.32).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.22, fadeOut: 0.5)
    }

    /// A page's text arriving: the top of its fifth, an octave up, in glass.
    public static func pageReveal(_ variant: Int, sampleRate: Double) -> SonicBuffer {
        let dyad = dyads[max(variant, 0) % variantCount]
        let seed = UInt64(60 + variant)
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(
            mono: SignatureSound.glassTone(midi: dyad.1 + 12, duration: 1.5, brightness: 0.35, seed: seed, sampleRate: sampleRate),
            pan: variant % 2 == 0 ? -0.2 : 0.2
        )
        mix.mix(
            mono: SignatureSound.glassTone(midi: dyad.1, duration: 1.5, brightness: 0.2, seed: seed &+ 100, sampleRate: sampleRate),
            gain: 0.5
        )
        let wet = ReverbProcessor(decay: 2.2, damping: 6000, mix: 0.4).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.17, fadeOut: 0.4)
    }

    /// When, after a word sets off, it has all but arrived and its note sounds.
    public static let wordLanding = 0.45

    /// A word of the ending flying in: a rush of air closing on it, then its
    /// note of the motif as it lands. The first word takes A and D, the second
    /// E, and the last — the line's subject — the top A over an open fifth.
    public static func finaleWord(_ index: Int, sampleRate: Double) -> SonicBuffer {
        let word = min(max(index, 0), wordCount - 1)
        let seed = UInt64(80 + word)
        let frames = Int(0.6 * sampleRate)
        let filter = FilterProcessor(sampleRate: sampleRate)
        var noise = NoiseGenerator(seed: seed)
        var rush = filter.swept(
            .bandpass,
            cutoffs: OscillatorEngine.sweep(from: 4200, to: 1300, frameCount: frames, ease: 1.4),
            q: 1.2,
            to: noise.pink(frameCount: frames)
        )
        vDSP.multiply(rush, EnvelopeGenerator.swell(frameCount: frames, peak: 0.8), result: &rush)
        var mix = StereoProcessor.spread(rush, delay: 0.008, amount: 0.6, sampleRate: sampleRate)
        mix.apply(gain: 0.45)

        func glass(_ midi: Float, at time: Double, gain: Float = 1, pan: Float, seed offset: UInt64) {
            mix.mix(
                mono: SignatureSound.glassTone(midi: midi, duration: 2.4, brightness: 0.5, seed: seed &+ offset, sampleRate: sampleRate),
                at: time,
                gain: gain,
                pan: pan
            )
        }
        switch word {
        case 0:
            glass(69, at: wordLanding - 0.07, pan: -0.3, seed: 100)
            glass(74, at: wordLanding + 0.11, pan: -0.12, seed: 200)
        case 1:
            glass(76, at: wordLanding, pan: 0.2, seed: 100)
        default:
            glass(81, at: wordLanding, pan: 0.05, seed: 100)
            glass(69, at: wordLanding, gain: 0.5, pan: -0.1, seed: 200)
            mix.mix(
                SignatureSound.warmPad(midis: [62, 69], duration: 2.6, attack: 0.5, release: 1.8, cutoff: 2400, seed: seed &+ 300, sampleRate: sampleRate),
                at: wordLanding - 0.15,
                gain: 0.35
            )
        }
        let wet = ReverbProcessor(decay: 3.0, damping: 5600, mix: 0.4).process(mix)
        return DynamicsProcessor.master(wet, peak: word == wordCount - 1 ? 0.32 : 0.26, fadeOut: 0.6)
    }
}
