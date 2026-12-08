import Accelerate
import Foundation

/// OpenTune's sonic identity.
///
/// Everything is in D major and built on open fifths — the "open" in the name.
/// The motif climbs A–D–E–A, a fourth, a step and a fourth, and hangs there:
/// suspended, bright, unresolved. Only the ending lets it fall to F♯, the warm
/// third of the home chord, over a D major ninth. The onboarding plays the
/// climb as the greeting is written and keeps the resolution for the moment
/// the mark fills with colour.
public enum SignatureSound {
    /// The motif as MIDI notes: A4, D5, E5, A5, and the F♯5 it resolves to.
    public static let motif: [Float] = [69, 74, 76, 81, 78]
    private static let motifPans: [Float] = [-0.28, 0.16, -0.1, 0.26, 0]
    private static let motifBrightness: [Float] = [0.45, 0.5, 0.5, 0.6, 0.55]

    public static func frequency(midi: Float) -> Float {
        440 * pow(2, (midi - 69) / 12)
    }

    /// One note of the motif, in glass, with its own room around it.
    public static func motifNote(_ index: Int, sampleRate: Double) -> SonicBuffer {
        let note = min(max(index, 0), motif.count - 1)
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(
            mono: glassTone(midi: motif[note], duration: note >= 3 ? 3.0 : 2.4, brightness: motifBrightness[note], seed: UInt64(100 + note), sampleRate: sampleRate),
            pan: motifPans[note]
        )
        if note == 3 {
            // The top of the climb carries a little light with it.
            mix.mix(shimmer(duration: 1.2, count: 6, seed: 104, sampleRate: sampleRate), at: 0.04, gain: 0.22)
        }
        let wet = ReverbProcessor(decay: 2.8, damping: 5600, predelay: 0.02, mix: 0.38).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.32, fadeOut: 0.5)
    }

    /// The whole signature as one piece: air, the rise, the climb, and the
    /// resolution into the home chord.
    public static func render(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(OnboardingSound.atmosphere(sampleRate: sampleRate))
        mix.mix(OnboardingSound.markRise(sampleRate: sampleRate), at: 0.3)
        for (note, time) in [1.2, 1.52, 1.84, 2.32].enumerated() {
            mix.mix(motifNote(note, sampleRate: sampleRate), at: time)
        }
        mix.mix(CompletionSound.chord(sampleRate: sampleRate), at: 3.0)
        return DynamicsProcessor.master(mix, peak: 0.5, fadeOut: 1.0)
    }

    // MARK: Voices

    /// A struck glass tone: frequency modulation gives the first tenth of a
    /// second its bright, slightly metallic edge, then the tone clears to
    /// inharmonic glass partials over a soft sine an octave below.
    public static func glassTone(midi: Float, duration: Double, brightness: Float, seed: UInt64, sampleRate: Double) -> [Float] {
        let frames = Int(duration * sampleRate)
        guard frames > 0 else { return [] }
        let pitch = frequency(midi: midi)
        let indexDecay = Float(1 / (0.09 * sampleRate))
        let index = vDSP.multiply(
            brightness * 1.8,
            vForce.exp(vDSP.ramp(withInitialValue: 0, increment: -indexDecay, count: frames))
        )
        let struck = FrequencyModulator(sampleRate: sampleRate).render(carrier: pitch, ratio: 2.756, index: index)
        let partials = HarmonicGenerator(sampleRate: sampleRate).render(
            fundamental: pitch,
            partials: HarmonicGenerator.glass(decay: duration * 0.9, brightness: brightness),
            frameCount: frames,
            seed: seed
        )
        let body = OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: pitch / 2, frameCount: frames)
        var tone = vDSP.add(vDSP.multiply(0.55, struck), vDSP.multiply(0.5, partials))
        vDSP.add(multiplication: (body, 0.1), tone, result: &tone)
        vDSP.multiply(
            tone,
            EnvelopeGenerator.strike(frameCount: frames, attack: 0.006, timeConstant: duration / 5, sampleRate: sampleRate),
            result: &tone
        )
        return FilterProcessor(sampleRate: sampleRate).apply(.lowpass, frequency: min(pitch * 9, 11_000), to: tone)
    }

    /// A slow, wide chord: each note is three slightly detuned voices of sine,
    /// triangle and soft saw, drifting in pitch and level on their own slow
    /// cycles, behind a lowpass that opens as the chord swells.
    public static func warmPad(
        midis: [Float],
        duration: Double,
        attack: Double,
        release: Double,
        cutoff: Float,
        seed: UInt64,
        sampleRate: Double
    ) -> SonicBuffer {
        let frames = Int(duration * sampleRate)
        var mix = SonicBuffer(frameCount: frames, sampleRate: sampleRate)
        guard frames > 0, !midis.isEmpty else { return mix }
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let modulator = FrequencyModulator(sampleRate: sampleRate)
        var random = NoiseGenerator(seed: seed)
        let detunes: [Float] = [-0.07, 0, 0.06]
        for (note, midi) in midis.enumerated() {
            for (voice, detune) in detunes.enumerated() {
                let phase = random.nextUnit() * 2 * .pi
                let pitches = modulator.vibrato(
                    frequency: frequency(midi: midi + detune),
                    cents: 3,
                    rate: 0.17 + 0.09 * random.nextUnit(),
                    frameCount: frames,
                    phase: phase
                )
                var tone = vDSP.multiply(0.5, oscillator.render(.sine, frequencies: pitches, phase: phase))
                vDSP.add(multiplication: (oscillator.render(.triangle, frequencies: pitches, phase: phase), 0.3), tone, result: &tone)
                vDSP.add(multiplication: (oscillator.render(.softSaw, frequencies: pitches, phase: phase), 0.2), tone, result: &tone)
                vDSP.multiply(
                    tone,
                    modulator.tremolo(rate: 0.11 + 0.2 * random.nextUnit(), depth: 0.18, frameCount: frames, phase: random.nextUnit() * 2 * .pi),
                    result: &tone
                )
                // Lower notes sit a little forward; voices fan out across the field.
                let weight = 1 / (Float(midis.count * detunes.count) * (1 + 0.12 * Float(note)))
                mix.mix(mono: tone, gain: weight * 3, pan: Float(voice - 1) * 0.55 + (random.nextUnit() - 0.5) * 0.2)
            }
        }
        let envelope = EnvelopeGenerator(attack: attack, decay: 0.8, sustain: 0.82, release: release)
            .render(noteDuration: max(duration - release, attack), sampleRate: sampleRate)
        let shape = Array(envelope.prefix(frames)) + [Float](repeating: 0, count: max(frames - envelope.count, 0))
        let cutoffs = vDSP.add(320, vDSP.multiply(cutoff - 320, vForce.pow(bases: shape, exponents: [Float](repeating: 1.5, count: frames))))
        let filter = FilterProcessor(sampleRate: sampleRate)
        mix = SonicBuffer(
            left: filter.swept(.lowpass, cutoffs: cutoffs, to: mix.left),
            right: filter.swept(.lowpass, cutoffs: cutoffs, to: mix.right),
            sampleRate: sampleRate
        )
        mix.apply(envelope: shape)
        return mix
    }

    /// A low resonance that settles up into its pitch as it swells. Its
    /// harmonics are nearly as strong as its fundamental, so it is still
    /// there on speakers too small for the fundamental.
    public static func subResonance(midi: Float, duration: Double, attack: Double, sampleRate: Double) -> [Float] {
        let frames = Int(duration * sampleRate)
        guard frames > 0 else { return [] }
        let pitch = frequency(midi: midi)
        let settle = max(Int(Double(frames) * 0.3), 1)
        let pitches = OscillatorEngine.sweep(from: pitch * 0.94, to: pitch, frameCount: settle, ease: 2)
            + [Float](repeating: pitch, count: frames - settle)
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        var tone = vDSP.multiply(0.7, oscillator.render(.sine, frequencies: pitches))
        for (harmonic, level) in [(Float(2), Float(0.6)), (3, 0.3), (4, 0.1)] {
            vDSP.add(multiplication: (oscillator.render(.sine, frequencies: vDSP.multiply(harmonic, pitches)), level), tone, result: &tone)
        }
        // A touch of saturation rounds it without adding edge.
        tone = vDSP.multiply(1 / 1.2, vForce.tanh(vDSP.multiply(1.2, tone)))
        vDSP.multiply(tone, EnvelopeGenerator.swell(frameCount: frames, peak: Float(attack / duration)), result: &tone)
        return tone
    }

    /// Band-limited pink noise, different in each ear, swelling to `peak` (a
    /// fraction of its length) and away again.
    public static func air(duration: Double, low: Float, high: Float, peak: Float, seed: UInt64, sampleRate: Double) -> SonicBuffer {
        let frames = Int(duration * sampleRate)
        let filter = FilterProcessor(sampleRate: sampleRate)
        var leftNoise = NoiseGenerator(seed: seed)
        var rightNoise = NoiseGenerator(seed: seed &+ 7919)
        func band(_ noise: [Float]) -> [Float] {
            filter.apply(.lowpass, frequency: high, to: filter.apply(.highpass, frequency: low, to: noise))
        }
        var buffer = SonicBuffer(left: band(leftNoise.pink(frameCount: frames)), right: band(rightNoise.pink(frameCount: frames)), sampleRate: sampleRate)
        buffer.apply(envelope: EnvelopeGenerator.swell(frameCount: frames, peak: peak))
        return buffer
    }

    /// A scatter of very quiet, very high glass tones from the D pentatonic,
    /// placed across the field: light catching on something.
    public static func shimmer(duration: Double, count: Int, seed: UInt64, sampleRate: Double) -> SonicBuffer {
        let scale: [Float] = [86, 88, 90, 93, 95, 98]
        var random = NoiseGenerator(seed: seed)
        var mix = SonicBuffer(duration: duration, sampleRate: sampleRate)
        let grain = 0.7
        for _ in 0..<count {
            let midi = scale[Int(random.nextUnit() * Float(scale.count)) % scale.count]
            let time = Double(random.nextUnit()) * max(duration - grain, 0)
            let tone = glassTone(midi: midi, duration: grain, brightness: 0.25, seed: random.next(), sampleRate: sampleRate)
            mix.mix(mono: tone, at: time, gain: 0.3 + 0.5 * random.nextUnit(), pan: random.nextUnit() * 1.6 - 0.8)
        }
        mix.apply(envelope: EnvelopeGenerator.swell(frameCount: mix.frameCount, peak: 0.35))
        return mix
    }

    /// A harmonic tone gliding up between two notes through an opening filter,
    /// with a breath of noise following the pitch.
    public static func harmonicSweep(from start: Float, to end: Float, duration: Double, seed: UInt64, sampleRate: Double) -> SonicBuffer {
        let frames = Int(duration * sampleRate)
        guard frames > 0 else { return SonicBuffer(frameCount: 0, sampleRate: sampleRate) }
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let filter = FilterProcessor(sampleRate: sampleRate)
        let pitches = OscillatorEngine.sweep(from: frequency(midi: start), to: frequency(midi: end), frameCount: frames, ease: 2.2)
        var tone = oscillator.render(.softSaw, frequencies: pitches)
        vDSP.add(multiplication: (oscillator.render(.sine, frequencies: vDSP.multiply(0.5, pitches)), 0.4), tone, result: &tone)
        tone = filter.swept(.lowpass, cutoffs: OscillatorEngine.sweep(from: 500, to: 5000, frameCount: frames, ease: 1.5), q: 1.2, to: tone)
        var noise = NoiseGenerator(seed: seed)
        let breath = filter.swept(.bandpass, cutoffs: vDSP.multiply(3, pitches), q: 2, to: noise.pink(frameCount: frames))
        vDSP.add(multiplication: (breath, 0.5), tone, result: &tone)
        vDSP.multiply(tone, EnvelopeGenerator.swell(frameCount: frames, peak: 0.72), result: &tone)
        return StereoProcessor.spread(tone, delay: 0.009, amount: 0.5, sampleRate: sampleRate)
    }
}
