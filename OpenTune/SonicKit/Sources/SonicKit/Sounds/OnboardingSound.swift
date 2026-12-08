import Foundation

public enum OnboardingSound {
    public static func atmosphere(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.air(duration: 7.5, low: 1400, high: 7500, peak: 0.22, seed: 11, sampleRate: sampleRate), gain: 0.5)
        mix.mix(SignatureSound.warmPad(midis: [50, 57], duration: 7.5, attack: 1.8, release: 4.0, cutoff: 1500, seed: 12, sampleRate: sampleRate))
        let wet = ReverbProcessor(decay: 3.0, mix: 0.35).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.16, fadeOut: 0.6)
    }

    public static let markRiseDuration = 0.55

    public static func markRise(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.harmonicSweep(from: 57, to: 69, duration: markRiseDuration / 0.72, seed: 15, sampleRate: sampleRate), gain: 0.8)
        mix.mix(mono: SignatureSound.subResonance(midi: 38, duration: 1.9, attack: 0.5, sampleRate: sampleRate), at: 0.12, gain: 0.45)
        let wet = ReverbProcessor(decay: 2.2, mix: 0.28).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.3, fadeOut: 0.4)
    }

    public static func glassTurn(sampleRate: Double) -> SonicBuffer {
        var mix = SignatureSound.shimmer(duration: 1.6, count: 12, seed: 21, sampleRate: sampleRate)
        mix.mix(mono: SignatureSound.glassTone(midi: 86, duration: 1.4, brightness: 0.3, seed: 22, sampleRate: sampleRate), at: 0.25, gain: 0.35)
        let wet = ReverbProcessor(decay: 2.6, damping: 6500, mix: 0.4).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.2, fadeOut: 0.5)
    }

    public static let bloomRise = 3.0

    public static func bloom(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: [55, 62, 69, 71], duration: 7.0, attack: bloomRise, release: 3.4, cutoff: 2600, seed: 31, sampleRate: sampleRate))
        mix.mix(SignatureSound.air(duration: 7.0, low: 2000, high: 8000, peak: 0.43, seed: 32, sampleRate: sampleRate), gain: 0.35)
        let wet = ReverbProcessor(decay: 3.2, mix: 0.35).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.26, fadeOut: 0.8)
    }

    public static func reducedWelcome(sampleRate: Double) -> SonicBuffer {
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: [62, 69], duration: 3.2, attack: 0.5, release: 2.2, cutoff: 1800, seed: 35, sampleRate: sampleRate))
        mix.mix(mono: SignatureSound.glassTone(midi: 81, duration: 1.8, brightness: 0.3, seed: 36, sampleRate: sampleRate), at: 0.25, gain: 0.4)
        let wet = ReverbProcessor(decay: 2.4, mix: 0.35).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.2, fadeOut: 0.5)
    }

    public static let scoreSegmentCount = 4
    public static let scoreSegmentLength = 8.0
    public static let scoreOverlap = 0.6
    public static let scoreDuration = 96.0
    public static let chimeCount = 6

    private static let scoreChords: [[Float]] = [[50, 57, 62, 66], [47, 54, 59, 62], [43, 50, 55, 59], [45, 52, 57, 61]]
    private static let scoreMelodies: [[Float]] = [[74, 78, 81, 78], [71, 74, 78, 81], [67, 71, 74, 79], [69, 73, 76, 81]]

    public static func score(_ index: Int, sampleRate: Double) -> SonicBuffer {
        let segment = index % scoreSegmentCount
        let length = scoreSegmentLength + scoreOverlap
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(SignatureSound.warmPad(midis: scoreChords[segment], duration: length, attack: 1.4, release: 2.0, cutoff: 2200,
                                       seed: UInt64(40 + segment), sampleRate: sampleRate), gain: 0.85)
        mix.mix(mono: SignatureSound.subResonance(midi: scoreChords[segment][0] - 12, duration: length, attack: 0.8, sampleRate: sampleRate), at: 0, gain: 0.5)
        let beat = scoreSegmentLength / 8
        for step in 0..<8 {
            let note = scoreMelodies[segment][step % 4] + (step >= 4 ? 12 : 0)
            mix.mix(mono: SignatureSound.glassTone(midi: note, duration: 1.6, brightness: 0.35, seed: UInt64(60 + segment * 8 + step), sampleRate: sampleRate),
                    at: Double(step) * beat + 0.15, gain: step % 2 == 0 ? 0.42 : 0.3)
        }
        mix.mix(SignatureSound.shimmer(duration: length, count: 10, seed: UInt64(80 + segment), sampleRate: sampleRate), gain: 0.35)
        mix.mix(SignatureSound.air(duration: length, low: 1500, high: 7800, peak: 0.25, seed: UInt64(90 + segment), sampleRate: sampleRate), gain: 0.4)
        let wet = ReverbProcessor(decay: 3.2, mix: 0.38).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.34, fadeOut: scoreOverlap)
    }

    public static func chime(_ index: Int, sampleRate: Double) -> SonicBuffer {
        let notes: [Float] = [81, 86, 88, 93, 90, 95]
        let note = notes[index % notes.count]
        var mix = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        mix.mix(mono: SignatureSound.glassTone(midi: note, duration: 2.4, brightness: 0.45, seed: UInt64(110 + index), sampleRate: sampleRate), at: 0, gain: 0.7)
        mix.mix(mono: SignatureSound.glassTone(midi: note + 7, duration: 2.0, brightness: 0.3, seed: UInt64(120 + index), sampleRate: sampleRate), at: 0.08, gain: 0.35)
        mix.mix(SignatureSound.shimmer(duration: 1.8, count: 8, seed: UInt64(130 + index), sampleRate: sampleRate), gain: 0.4)
        let wet = ReverbProcessor(decay: 2.8, damping: 7000, mix: 0.42).process(mix)
        return DynamicsProcessor.master(wet, peak: 0.32, fadeOut: 0.6)
    }

    public static func opening() -> SonicTimeline {
        let segments = Int((scoreDuration / scoreSegmentLength).rounded(.up))
        var entries: [SonicTimeline.Entry] = [.init(.onboardingAtmosphere)]
        for segment in 0..<segments {
            entries.append(.init(.onboardingScore(segment % scoreSegmentCount), at: 2.5 + Double(segment) * scoreSegmentLength, gain: 0.9))
        }
        return SonicTimeline(entries)
    }

    public static func chimes(at start: Double, count: Int, seedIndex: Int) -> SonicTimeline {
        SonicTimeline((0..<count).map { .init(.onboardingChime((seedIndex + $0) % chimeCount), at: start + Double($0) * 0.22, gain: 0.8) })
    }

    public static func markAppeared() -> SonicTimeline {
        SonicTimeline([.init(.onboardingMarkRise), .init(.onboardingChime(0), at: OnboardingSound.markRiseDuration, gain: 0.8)])
    }

    public static let motifPlacement: [Double] = [0, 0.3, 0.58, 1]

    public static func greeting(gatherStart: Double, writingStart: Double, textTime: Double) -> SonicTimeline {
        SonicTimeline([.init(.onboardingGlassTurn, at: gatherStart)] + motif(from: writingStart, to: textTime))
    }

    public static func firstPage(pictureStart: Double, textTime: Double) -> SonicTimeline {
        SonicTimeline([.init(.onboardingGlassTurn, at: pictureStart)] + motif(from: pictureStart, to: textTime))
    }

    private static func motif(from start: Double, to end: Double) -> [SonicTimeline.Entry] {
        let span = max(end - start, 0)
        return motifPlacement.enumerated().map { note, share in
            .init(.motifNote(note), at: start + span * share)
        }
    }

    public static func lightRise(start: Double) -> SonicTimeline {
        SonicTimeline([.init(.onboardingBloom, at: start)])
    }

    public static func pageTurn(index: Int, textTime: Double) -> SonicTimeline {
        let variant = TransitionSound.variant(forPage: index)
        return SonicTimeline([
            .init(.pageTransition(variant)),
            .init(.pageReveal(variant), at: textTime),
            .init(.onboardingChime(index % chimeCount), at: textTime + 0.18, gain: 0.7),
        ])
    }

    public static func finale(wordStarts: [Double], colourStart: Double) -> SonicTimeline {
        let words = wordStarts.suffix(TransitionSound.wordCount)
        let first = TransitionSound.wordCount - words.count
        return SonicTimeline(
            words.enumerated().map { .init(.finaleWord(first + $0.offset), at: $0.element) }
                + [
                    .init(.completionRise, at: max(colourStart - CompletionSound.riseLead, 0)),
                    .init(.completionChord, at: colourStart),
                ]
        )
    }

    public static func reducedFirstPage() -> SonicTimeline {
        SonicTimeline([.init(.onboardingReducedWelcome)])
    }

    public static func reducedPageTurn(index: Int) -> SonicTimeline {
        SonicTimeline([.init(.pageReveal(TransitionSound.variant(forPage: index)))])
    }

    public static func reducedFinale() -> SonicTimeline {
        SonicTimeline([.init(.completionChord, gain: 0.7)])
    }
}
