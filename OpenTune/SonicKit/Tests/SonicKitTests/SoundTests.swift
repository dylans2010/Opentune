import Accelerate
import Testing
@testable import SonicKit

private let allCues: [SonicCue] = Array(Set(SonicCue.onboarding + SonicCue.reducedOnboarding + [.motifNote(4)]))
    .sorted { $0.cacheName < $1.cacheName }

@Suite struct SoundTests {
    @Test(arguments: allCues)
    func everyCueIsValidAudio(cue: SonicCue) {
        let buffer = cue.render(sampleRate: 48_000)
        #expect(buffer.frameCount > 0)
        #expect(buffer.isFinite)
        // Audible, comfortably below full scale, and never clipped.
        #expect(buffer.peak > 0.1)
        #expect(buffer.peak <= 0.55)
        #expect(buffer.rms > 0.004)
        #expect(buffer.rms < 0.2)
        // Starts and ends in silence: nothing to click.
        #expect(abs(buffer.left[0]) < 1e-4 && abs(buffer.right[0]) < 1e-4)
        #expect(abs(buffer.left[buffer.frameCount - 1]) < 1e-4 && abs(buffer.right[buffer.frameCount - 1]) < 1e-4)
        // No sample-to-sample jump large enough to be heard as a click.
        let steps = vDSP.maximumMagnitude(vDSP.subtract(Array(buffer.left.dropFirst()), Array(buffer.left.dropLast())))
        #expect(steps < 0.2)
        #expect(buffer.duration < 12)
        // Nothing harsh: very little of the energy sits in the top octaves.
        let highs = FilterProcessor(sampleRate: 48_000).apply(.highpass, frequency: 7000, to: buffer)
        #expect(highs.rms < buffer.rms * 0.2)
    }

    @Test(arguments: [SonicCue.motifNote(1), .pageTransition(2), .completionChord])
    func renderingIsRepeatable(cue: SonicCue) {
        #expect(cue.render(sampleRate: 44_100) == cue.render(sampleRate: 44_100))
    }

    @Test func soundsAreStereoNotDualMono() {
        for cue in [SonicCue.onboardingBloom, .completionChord, .pageTransition(0)] {
            let buffer = cue.render(sampleRate: 48_000)
            #expect(buffer.left != buffer.right)
            #expect(StereoProcessor.correlation(buffer) > 0.2)
        }
    }

    @Test func motifClimbsAndResolvesBelowItsTop() {
        let motif = SignatureSound.motif
        #expect(motif.count == 5)
        #expect(Array(motif.prefix(4)) == motif.prefix(4).sorted())
        #expect(motif[4] < motif[3])
        #expect(abs(SignatureSound.frequency(midi: 69) - 440) < 0.001)
    }

    @Test func cueNamesAreUnique() {
        #expect(Set(allCues.map(\.cacheName)).count == allCues.count)
    }

    @Test func theRiseReachesItsTopWhereTheChordComesIn() {
        let rise = CompletionSound.rise(sampleRate: 48_000)
        let window = 4800
        let levels = stride(from: 0, to: rise.frameCount - window, by: window).map {
            vDSP.sumOfSquares(rise.left[$0..<($0 + window)])
        }
        let loudest = Double(levels.firstIndex(of: levels.max()!)!) * 0.1
        #expect(abs(loudest - CompletionSound.riseLead) < 0.45)
    }

    @Test func theSignatureIsOnePieceAtAComfortableLevel() {
        let signature = SonicCue.signature.render(sampleRate: 48_000)
        #expect(signature.isFinite)
        #expect(signature.peak <= 0.51)
        #expect(signature.duration > 5 && signature.duration < 14)
        #expect(signature.rms > 0.01)
    }
}

@Suite struct ScoreTests {
    @Test func greetingPlacesTheMotifOnTheWriting() {
        // The times the real greeting reports, opening from the mark.
        let timeline = OnboardingSound.greeting(gatherStart: 1.5, writingStart: 2.65, textTime: 4.954)
        #expect(timeline.entries.first == .init(.onboardingGlassTurn, at: 1.5))
        let notes = Array(timeline.entries.dropFirst())
        #expect(notes.map(\.cue) == (0..<4).map(SonicCue.motifNote))
        #expect(notes.map(\.offset) == notes.map(\.offset).sorted())
        // The climb starts with the pen's first stroke and tops out with the text.
        #expect(notes[0].offset == 2.65)
        #expect(abs(notes[3].offset - 4.954) < 1e-9)
    }

    @Test func aFirstPageWithoutWritingClimbsFromItsPictureToItsText() {
        let timeline = OnboardingSound.firstPage(pictureStart: 1.6, textTime: 3.1)
        #expect(timeline.entries.first == .init(.onboardingGlassTurn, at: 1.6))
        #expect(timeline.entries[1].offset == 1.6)
        #expect(abs(timeline.entries[4].offset - 3.1) < 1e-9)
    }

    @Test func pagesClimbAndRevealWithTheirText() {
        let variants = (1...6).map { index -> Int in
            let timeline = OnboardingSound.pageTurn(index: index, textTime: 1.4)
            #expect(timeline.entries.count == 2)
            #expect(timeline.entries[0].offset == 0)
            #expect(timeline.entries[1].offset == 1.4)
            guard case .pageTransition(let variant) = timeline.entries[0].cue else { return -1 }
            #expect(timeline.entries[1].cue == .pageReveal(variant))
            return variant
        }
        #expect(variants == [0, 1, 2, 3, 4, 0])
    }

    @Test func finaleEndsOnTheChordWithTheRiseLeadingIntoIt() {
        let timeline = OnboardingSound.finale(wordStarts: [0.3, 2.5, 4.7], colourStart: 9.05)
        #expect(timeline.cues == [.finaleWord(0), .finaleWord(1), .finaleWord(2), .completionRise, .completionChord])
        #expect(abs(timeline.entries[3].offset - (9.05 - CompletionSound.riseLead)) < 1e-9)
        #expect(timeline.entries[4].offset == 9.05)
    }

    @Test func theLastWordAlwaysTakesTheTopNote() {
        #expect(OnboardingSound.finale(wordStarts: [0.3], colourStart: 4).cues.first == .finaleWord(2))
        #expect(OnboardingSound.finale(wordStarts: [0.3, 2.5], colourStart: 6).cues.prefix(2) == [.finaleWord(1), .finaleWord(2)])
        #expect(OnboardingSound.finale(wordStarts: [], colourStart: 0.5).cues == [.completionRise, .completionChord])
    }

    @Test func everyScoredCueIsPreparedAhead() {
        let scored = OnboardingSound.opening().cues + OnboardingSound.markAppeared().cues
            + OnboardingSound.greeting(gatherStart: 1.5, writingStart: 2.65, textTime: 4.95).cues
            + OnboardingSound.firstPage(pictureStart: 1.6, textTime: 5.2).cues
            + OnboardingSound.lightRise(start: 2.4).cues
            + (1...5).flatMap { OnboardingSound.pageTurn(index: $0, textTime: 1).cues }
            + OnboardingSound.finale(wordStarts: [0.3, 2.5, 4.7], colourStart: 9).cues
        #expect(Set(scored).isSubset(of: Set(SonicCue.onboarding)))
        let reduced = OnboardingSound.reducedFirstPage().cues
            + (1...5).flatMap { OnboardingSound.reducedPageTurn(index: $0).cues }
            + OnboardingSound.reducedFinale().cues
        #expect(Set(reduced).isSubset(of: Set(SonicCue.reducedOnboarding)))
    }

    @Test func timelineOffsetsAreNeverNegative() {
        #expect(SonicTimeline.Entry(.completionRise, at: -2).offset == 0)
    }
}

@Suite struct SynchronizerTests {
    private let synchronizer = AnimationSynchronizer(secondsPerTick: 1e-9)

    @Test func placesSoundsOnTheHostClock() {
        let anchor = SonicAnchor(hostTime: 10_000_000_000)
        let time = synchronizer.hostTime(for: 2.5, after: anchor, outputLatency: 0, now: anchor.hostTime)
        #expect(time == 12_500_000_000)
        #expect(synchronizer.seconds(from: anchor.hostTime, to: time) == 2.5)
    }

    @Test func compensatesForOutputLatencyWithoutReachingIntoThePast() {
        let anchor = SonicAnchor(hostTime: 10_000_000_000)
        // Far enough ahead: start early by the latency.
        #expect(synchronizer.hostTime(for: 2, after: anchor, outputLatency: 0.2, now: anchor.hostTime) == 11_800_000_000)
        // Due now: play now rather than cut off the start.
        #expect(synchronizer.hostTime(for: 0, after: anchor, outputLatency: 0.2, now: anchor.hostTime) == anchor.hostTime)
        // Latency is only compensated up to a point.
        #expect(synchronizer.hostTime(for: 2, after: anchor, outputLatency: 5, now: anchor.hostTime) == 11_700_000_000)
        // Already late: keep the true start, so the sound joins in step.
        #expect(synchronizer.hostTime(for: 1, after: anchor, outputLatency: 0.2, now: 12_000_000_000) == 11_000_000_000)
    }

    @Test func realClockMovesForward() {
        let real = AnimationSynchronizer()
        let first = real.now()
        #expect(real.secondsPerTick > 0)
        #expect(real.now().hostTime >= first.hostTime)
    }
}
