import Foundation
import Testing
@testable import OpenTuneCore

struct LoudnessMaximizerTests {
    private static let sampleRate = 44_100.0

    private func program() -> ([Float], [Float]) {
        let frames = Int(6 * Self.sampleRate)
        var seed: UInt64 = 7
        func noise() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(Int64(bitPattern: seed >> 1) % 2_000_000) / 1_000_000 - 1
        }
        var l = [Float](repeating: 0, count: frames)
        var r = l
        var pinkL = 0.0
        var pinkR = 0.0
        for n in 0..<frames {
            let t = Double(n) / Self.sampleRate
            let beat = t.truncatingRemainder(dividingBy: 0.5)
            let kick = exp(-beat * 18) * sin(2 * .pi * (50 + 80 * exp(-beat * 30)) * beat)
            let snare = exp(-(t + 0.25).truncatingRemainder(dividingBy: 0.5) * 25) * noise() * 0.6
            pinkL = 0.97 * pinkL + 0.03 * noise()
            pinkR = 0.97 * pinkR + 0.03 * noise()
            let section = t < 3 ? 0.25 : 1.0
            let vocal = 0.25 * sin(2 * .pi * 220 * t + 3 * sin(2 * .pi * 5 * t)) * section
            let bass = 0.3 * sin(2 * .pi * 55 * t) * section
            let hats = noise() * 0.08 * exp(-t.truncatingRemainder(dividingBy: 0.125) * 60)
            let mono = (kick * 0.7 + snare + vocal + bass + hats) * 0.35
            l[n] = Float(mono + pinkL * 0.4)
            r[n] = Float(mono + pinkR * 0.4)
        }
        return (l, r)
    }

    private func render(_ level: AudioLevel, drive: Float? = nil, voicing: AudioOutputVoicing = .headphones,
                        input: ([Float], [Float])) -> ([Float], [Float]) {
        let kernel = EffectsKernel()
        kernel.setTarget(EffectsKernelParameter.values(
            profile: .neutral, bypassed: false, fullChain: true, trackGainDb: 0, limiter: level.usesLimiter,
            levelGainDb: level.gainDb, maximizerDrive: drive ?? level.maximizerDrive, voicing: voicing
        ))
        var (l, r) = input
        kernel.process(left: &l, right: &r)
        return (l, r)
    }

    private func lufs(_ signal: ([Float], [Float])) -> Double {
        var meter = LoudnessMeter(sampleRate: Self.sampleRate, channels: 2)
        meter.append(left: Array(signal.0[44_100...]), right: Array(signal.1[44_100...]))
        return meter.integratedLoudness ?? -99
    }

    private func goertzel(_ x: ArraySlice<Float>, _ frequency: Double) -> Double {
        let w = 2 * Double.pi * frequency / Self.sampleRate
        let c = 2 * cos(w)
        var s1 = 0.0
        var s2 = 0.0
        for v in x {
            let s0 = Double(v) + c * s1 - s2
            s2 = s1
            s1 = s0
        }
        return sqrt(s1 * s1 + s2 * s2 - c * s1 * s2)
    }

    private func intermodulationDb(_ level: AudioLevel, drive: Float? = nil) -> Double {
        let tone = (0..<88_200).map {
            Float(0.3 * sin(2 * .pi * 50 * Double($0) / Self.sampleRate) + 0.08 * sin(2 * .pi * 1_000 * Double($0) / Self.sampleRate))
        }
        let output = render(level, drive: drive, input: (tone, tone)).0[44_100..<88_200]
        let side = [950.0, 1_050, 900, 1_100, 2_000, 3_000].map { goertzel(output, $0) }.reduce(0) { $0 + $1 * $1 }
        return 20 * log10(sqrt(side) / goertzel(output, 1_000))
    }

    @Test func ultraLoudIsLouderThanHighAndTheOldBoostedBrickwall() {
        let input = program()
        let ultra = lufs(render(.ultraLoud, input: input))
        #expect(ultra > lufs(render(.max, input: input)) + 6)
        #expect(ultra > lufs(render(.ultraLoud, drive: 0, input: input)))
    }

    @Test func ultraLoudKeepsSustainedBassFromModulatingTheMids() {
        #expect(intermodulationDb(.ultraLoud) < intermodulationDb(.ultraLoud, drive: 0))
    }

    @Test func ultraLoudNeverExceedsTheCeiling() {
        let input = program()
        for voicing in AudioOutputVoicing.allCases {
            let output = render(.ultraLoud, voicing: voicing, input: input)
            let peak = max(output.0.map(abs).max() ?? 0, output.1.map(abs).max() ?? 0)
            #expect(peak <= LoudnessMaximizer.ceiling + 1e-4)
        }
    }

    @Test func levelGainRaisesQuietBandsAndHoldsBackLoudOnes() {
        #expect(LoudnessMaximizer.levelGain(1e-14, target: -12) == 0)
        #expect(LoudnessMaximizer.levelGain(powf(10, -1.2), target: -12) == 0)
        #expect(LoudnessMaximizer.levelGain(powf(10, -3.0), target: -12) > 0)
        #expect(LoudnessMaximizer.levelGain(powf(10, -0.2), target: -12) < 0)
    }

    @Test func softClipIsTransparentBelowTheKnee() {
        #expect(LoudnessMaximizer.softClip(0.5) == 0.5)
        #expect(LoudnessMaximizer.softClip(4) <= LoudnessMaximizer.ceiling)
        #expect(LoudnessMaximizer.softClip(-4) >= -LoudnessMaximizer.ceiling)
    }
}
