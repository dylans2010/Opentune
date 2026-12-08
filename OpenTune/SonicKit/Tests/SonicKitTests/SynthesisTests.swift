import Accelerate
import Testing
@testable import SonicKit

private let sampleRate = 48_000.0

/// Upward zero crossings per second: the frequency of a clean tone.
private func measuredFrequency(_ signal: [Float]) -> Double {
    var crossings = 0
    for index in 1..<signal.count where signal[index - 1] < 0 && signal[index] >= 0 {
        crossings += 1
    }
    return Double(crossings) / (Double(signal.count) / sampleRate)
}

private func rms(_ signal: [Float]) -> Float {
    (vDSP.sumOfSquares(signal) / Float(signal.count)).squareRoot()
}

@Suite struct OscillatorTests {
    @Test(arguments: OscillatorEngine.Waveform.allCases)
    func rendersTheRequestedPitchWithinRange(waveform: OscillatorEngine.Waveform) {
        let tone = OscillatorEngine(sampleRate: sampleRate).render(waveform, frequency: 440, frameCount: 48_000)
        #expect(abs(measuredFrequency(tone) - 440) < 1.5)
        #expect(vDSP.maximumMagnitude(tone) <= 1.0001)
        #expect(rms(tone) > 0.3)
    }

    @Test func sweepMovesByEqualIntervalsAndEndsOnPitch() {
        let curve = OscillatorEngine.sweep(from: 220, to: 880, frameCount: 1001)
        #expect(abs(curve[0] - 220) < 0.01)
        #expect(abs(curve[1000] - 880) < 0.01)
        #expect(abs(curve[500] - 440) < 0.5)
    }

    @Test func softSawStaysBelowNyquist() {
        // A fundamental this high leaves room for one harmonic only: a sine.
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let saw = oscillator.render(.softSaw, frequency: 12_000, frameCount: 4800)
        let sine = oscillator.render(.sine, frequency: 12_000, frameCount: 4800)
        #expect(vDSP.maximumMagnitude(vDSP.subtract(saw, sine)) < 1e-4)
    }
}

@Suite struct EnvelopeTests {
    @Test func adsrStartsAndEndsAtZeroAndHoldsItsSustain() {
        let envelope = EnvelopeGenerator(attack: 0.05, decay: 0.1, sustain: 0.6, release: 0.2)
            .render(noteDuration: 0.6, sampleRate: sampleRate)
        #expect(envelope.count == Int(0.8 * sampleRate))
        #expect(envelope[0] == 0)
        #expect(abs(envelope[envelope.count - 1]) < 1e-6)
        #expect(vDSP.maximum(envelope) <= 1)
        #expect(vDSP.minimum(envelope) >= 0)
        #expect(abs(envelope[Int(0.55 * sampleRate)] - 0.6) < 0.02)
    }

    @Test func curvesHaveNoSteps() {
        let curves: [[Float]] = [
            EnvelopeGenerator(attack: 0.01, decay: 0.05, sustain: 0.5, release: 0.05).render(noteDuration: 0.2, sampleRate: sampleRate),
            EnvelopeGenerator.fades(frameCount: 4800, fadeIn: 480, fadeOut: 960),
            EnvelopeGenerator.strike(frameCount: 9600, attack: 0.006, timeConstant: 0.05, sampleRate: sampleRate),
            EnvelopeGenerator.swell(frameCount: 9600, peak: 0.7),
        ]
        for curve in curves {
            let steps = zip(curve.dropFirst(), curve).map { abs($0 - $1) }
            #expect((steps.max() ?? 1) < 0.02)
            #expect(abs(curve[curve.count - 1]) < 1e-3)
        }
    }
}

@Suite struct GeneratorTests {
    @Test func noiseIsRepeatableBoundedAndCentered() {
        var first = NoiseGenerator(seed: 7)
        var second = NoiseGenerator(seed: 7)
        var other = NoiseGenerator(seed: 8)
        let white = first.white(frameCount: 20_000)
        #expect(white == second.white(frameCount: 20_000))
        #expect(white != other.white(frameCount: 20_000))
        #expect(vDSP.maximumMagnitude(white) <= 1)
        #expect(abs(vDSP.mean(white)) < 0.02)
    }

    @Test func pinkNoiseHasMoreLowEnergyThanHigh() {
        var noise = NoiseGenerator(seed: 3)
        let pink = noise.pink(frameCount: 48_000)
        let filter = FilterProcessor(sampleRate: sampleRate)
        #expect(rms(filter.apply(.lowpass, frequency: 500, to: pink)) > rms(filter.apply(.highpass, frequency: 8000, to: pink)))
        #expect(vDSP.maximumMagnitude(pink) < 1)
    }

    @Test func additivePartialsDecayAndSkipWhatWouldAlias() {
        let generator = HarmonicGenerator(sampleRate: sampleRate)
        let tone = generator.render(fundamental: 880, partials: HarmonicGenerator.glass(decay: 0.5, brightness: 1), frameCount: 48_000, seed: 5)
        #expect(rms(Array(tone[0..<4800])) > 4 * rms(Array(tone[43_200...])))
        let tooHigh = generator.render(fundamental: 20_000, partials: [.init(ratio: 2, amplitude: 1)], frameCount: 480)
        #expect(vDSP.maximumMagnitude(tooHigh) == 0)
    }

    @Test func frequencyModulationClearsToASineAsItsIndexFalls() {
        let modulator = FrequencyModulator(sampleRate: sampleRate)
        let pure = modulator.render(carrier: 440, ratio: 2.756, index: [Float](repeating: 0, count: 4800))
        let sine = OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: 440, frameCount: 4800)
        #expect(vDSP.maximumMagnitude(vDSP.subtract(pure, sine)) < 1e-3)
        let bright = modulator.render(carrier: 440, ratio: 2.756, index: [Float](repeating: 2, count: 4800))
        #expect(vDSP.maximumMagnitude(vDSP.subtract(bright, sine)) > 0.5)
        #expect(vDSP.maximumMagnitude(bright) <= 1.0001)
    }

    @Test func tremoloStaysBetweenItsDepthAndOne() {
        let curve = FrequencyModulator(sampleRate: sampleRate).tremolo(rate: 4, depth: 0.3, frameCount: 48_000)
        #expect(vDSP.maximum(curve) <= 1.0001)
        #expect(vDSP.minimum(curve) >= 0.6999)
    }
}

@Suite struct EffectsTests {
    @Test func lowpassRemovesHighsAndKeepsLows() {
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let filter = FilterProcessor(sampleRate: sampleRate)
        let low = oscillator.render(.sine, frequency: 200, frameCount: 48_000)
        let high = oscillator.render(.sine, frequency: 8000, frameCount: 48_000)
        #expect(rms(filter.apply(.lowpass, frequency: 1000, to: low)) > 0.65)
        #expect(rms(filter.apply(.lowpass, frequency: 1000, to: high)) < 0.02)
        #expect(rms(filter.swept(.lowpass, cutoffs: [Float](repeating: 1000, count: 48_000), to: high)) < 0.02)
    }

    @Test func sweptFilterStaysStableWhenTheCutoffJumps() {
        var noise = NoiseGenerator(seed: 1)
        let cutoffs = (0..<48_000).map { Float($0 % 2 == 0 ? 60 : 20_000) }
        let output = FilterProcessor(sampleRate: sampleRate).swept(.bandpass, cutoffs: cutoffs, q: 4, to: noise.white(frameCount: 48_000))
        #expect(vDSP.sumOfSquares(output).isFinite)
        #expect(vDSP.maximumMagnitude(output) < 8)
    }

    @Test func reverbAddsATailThatDecays() {
        var click = SonicBuffer(duration: 0.5, sampleRate: sampleRate)
        click.left[100] = 1
        click.right[100] = 1
        let wet = ReverbProcessor(decay: 1.5, mix: 1).process(click)
        #expect(wet.isFinite)
        #expect(wet.duration > 2)
        let early = rms(Array(wet.left[4800..<24_000]))
        let late = rms(Array(wet.left[72_000..<91_200]))
        #expect(early > 0)
        #expect(late < early * 0.25)
        // The two ears hear different tails.
        #expect(abs(StereoProcessor.correlation(wet)) < 0.9)
    }

    @Test func stereoPlacementAndWidth() {
        let tone = OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: 440, frameCount: 4800)
        let left = StereoProcessor.pan(tone, position: -1, sampleRate: sampleRate)
        #expect(left.right.allSatisfy { abs($0) < 1e-6 })
        let center = StereoProcessor.pan(tone, position: 0, sampleRate: sampleRate)
        #expect(center.left == center.right)
        let spread = StereoProcessor.spread(tone, delay: 0.01, amount: 0.8, sampleRate: sampleRate)
        #expect(StereoProcessor.correlation(spread) < 0.999)
        #expect(StereoProcessor.width(spread, amount: 0).left == StereoProcessor.width(spread, amount: 0).right)
    }

    @Test func softClipIsTransparentBelowTheKneeAndNeverPassesTheCeiling() {
        #expect(DynamicsProcessor.softClip(0.5) == 0.5)
        #expect(DynamicsProcessor.softClip(-0.79) == -0.79)
        for input: Float in [0.81, 1, 2, 50, -3, -100] {
            let output = DynamicsProcessor.softClip(input)
            #expect(abs(output) <= DynamicsProcessor.clipCeiling)
            #expect(abs(output) > DynamicsProcessor.clipKnee)
            #expect(output.sign == input.sign)
        }
    }

    @Test func limiterHoldsTheCeilingWithoutTouchingQuietAudio() {
        var buffer = SonicBuffer(mono: OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: 300, frameCount: 48_000), sampleRate: sampleRate)
        buffer.apply(envelope: EnvelopeGenerator.swell(frameCount: 48_000, peak: 0.5))
        let limited = DynamicsProcessor.limit(buffer, ceiling: 0.5)
        #expect(limited.peak <= 0.5001)
        #expect(Array(limited.left[0..<2000]) == Array(buffer.left[0..<2000]))
    }

    @Test func masteringSetsThePeakAndZeroesTheEdges() {
        var noise = NoiseGenerator(seed: 9)
        let mastered = DynamicsProcessor.master(SonicBuffer(mono: noise.white(frameCount: 48_000), sampleRate: sampleRate), peak: 0.4)
        #expect(abs(mastered.peak - 0.4) < 0.02)
        #expect(mastered.left[0] == 0)
        #expect(abs(mastered.left[mastered.frameCount - 1]) < 1e-5)
    }
}
