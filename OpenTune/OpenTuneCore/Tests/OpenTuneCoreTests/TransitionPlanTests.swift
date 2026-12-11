import Foundation
import Testing
@testable import OpenTuneCore

struct TransitionPlanTests {
    private func analysis(
        duration: Double, bpm: Double? = nil, beatOffset: Double = 0, leading: Double = 0, trailing: Double = 0, quietTail: Double = 0
    ) -> TrackAudioAnalysis {
        let buckets = TrackAudioAnalysis.waveformBuckets
        let waveform = (0..<buckets).map { i -> Float in
            let t = (Double(i) + 0.5) / Double(buckets) * duration
            if t < leading || t > duration - trailing { return 0 }
            if t > duration - trailing - quietTail { return 0.05 }
            return 0.7
        }
        var beats: [Double] = []
        if let bpm {
            var t = beatOffset
            while t < duration { beats.append(t); t += 60 / bpm }
        }
        return TrackAudioAnalysis(videoId: "t", durationSeconds: duration, tempoBPM: bpm, beatTimes: beats, energy: 0.5, waveform: waveform)
    }

    @Test func legacySettingsMigrateIntoTheDefaultProfile() {
        let profile = TransitionProfile.migrated(crossfadeDuration: 7, curve: .sCurve, gapless: false)
        #expect(profile.crossfadeDuration == 7)
        #expect(profile.overlapSeconds == 7)
        #expect(profile.fadeInCurve == .sCurve && profile.fadeOutCurve == .sCurve)
        #expect(!profile.gapless)
        let untouched = TransitionProfile.migrated(crossfadeDuration: nil, curve: nil, gapless: nil)
        #expect(untouched == .standard)
        #expect(!untouched.crossfades && untouched.gapless)
    }

    @Test func profileClampsAndDecodesAdditively() throws {
        let wild = TransitionProfile(crossfadeDuration: 40, overlapSeconds: 99, outgoingEndOffset: -3, incomingStartOffset: 80, transitionVolume: 0.1)
        #expect(wild.crossfadeDuration == 12)
        #expect(wild.overlapSeconds == 12)
        #expect(wild.outgoingEndOffset == 0)
        #expect(wild.incomingStartOffset == 15)
        #expect(wild.transitionVolume == 0.5)
        let old = try JSONDecoder().decode(TransitionProfile.self, from: #"{"crossfadeDuration":5}"#.data(using: .utf8)!)
        #expect(old.overlapSeconds == 5)
        #expect(old.gapless)
        #expect(old.fadeInCurve == .equalPower)
        let library = try JSONDecoder().decode(TransitionLibrary.self, from: "{}".data(using: .utf8)!)
        #expect(library.overrides.isEmpty)
        #expect(library.allPresets.count == TransitionPreset.builtIn.count)
    }

    @Test func plainCrossfadeEndsAtTheEndOfTheSong() {
        let plan = try! #require(TransitionPlanner.plan(
            profile: TransitionProfile(crossfadeDuration: 6), outgoing: .init(duration: 200), incoming: .init(duration: 180)
        ))
        #expect(plan.outgoingFadeStart == 194)
        #expect(plan.outgoingEnd == 200)
        #expect(plan.overlap == 6)
        #expect(plan.incomingEntryDelay == 0)
        #expect(plan.totalDuration == 6)
        #expect(plan.incomingStart == 0)
        #expect(plan.incomingPositionAtHandover == 6)
        #expect(plan.adjustments.isEmpty)
    }

    @Test func noCrossfadeMeansNoPlan() {
        #expect(TransitionPlanner.plan(profile: .standard, outgoing: .init(duration: 200), incoming: .init(duration: 200)) == nil)
        #expect(TransitionPlanner.plan(profile: TransitionProfile(crossfadeDuration: 6), outgoing: .init(duration: 0), incoming: .init(duration: 200)) == nil)
        #expect(TransitionPlanner.plan(profile: TransitionProfile(crossfadeDuration: 6), outgoing: .init(duration: 0.6), incoming: .init(duration: 200)) == nil)
    }

    @Test func startAndEndPointsAndPartialOverlap() {
        let profile = TransitionProfile(crossfadeDuration: 8, overlapSeconds: 2, outgoingEndOffset: 5, incomingStartOffset: 3)
        let plan = try! #require(TransitionPlanner.plan(profile: profile, outgoing: .init(duration: 100), incoming: .init(duration: 100)))
        #expect(plan.outgoingEnd == 95)
        #expect(plan.outgoingFadeStart == 87)
        #expect(plan.overlap == 2)
        #expect(plan.incomingEntryDelay == 6)
        #expect(plan.totalDuration == 14)
        #expect(plan.incomingStart == 3)
        #expect(plan.incomingPositionAtHandover == 5)
        #expect(plan.incomingResume == 11)
        #expect(plan.incomingGain(at: 5.9) == 0)
        #expect(plan.incomingGain(at: 14) == 1)
        #expect(plan.outgoingGain(at: 0) == 1)
        #expect(plan.outgoingGain(at: 8) == 0)
    }

    @Test func fadeIsShortenedForShortSongs() {
        let plan = try! #require(TransitionPlanner.plan(
            profile: TransitionProfile(crossfadeDuration: 12), outgoing: .init(duration: 10), incoming: .init(duration: 300)
        ))
        #expect(plan.fadeDuration == 5)
        #expect(plan.adjustments.contains(.shortenedForTrackLength))
    }

    @Test func curvesAreAppliedSeparatelyAndVolumeDips() {
        let profile = TransitionProfile(crossfadeDuration: 4, fadeOutCurve: .linear, fadeInCurve: .equalPower, transitionVolume: 0.5)
        let plan = try! #require(TransitionPlanner.plan(profile: profile, outgoing: .init(duration: 60), incoming: .init(duration: 60)))
        #expect(abs(plan.outgoingGain(at: 2) - 0.5 * 0.5) < 1e-9)
        #expect(abs(plan.incomingGain(at: 2) - sin(Double.pi / 4) * 0.5) < 1e-9)
        #expect(abs(plan.outgoingGain(at: 0.0001) - 1) < 0.001)
        #expect(abs(plan.incomingGain(at: 3.9999) - 1) < 0.001)
        let flat = try! #require(TransitionPlanner.plan(
            profile: TransitionProfile(crossfadeDuration: 4), outgoing: .init(duration: 60), incoming: .init(duration: 60)
        ))
        for step in 0...40 {
            let t = Double(step) / 10
            let power = pow(flat.outgoingGain(at: t), 2) + pow(flat.incomingGain(at: t), 2)
            if t > 0, t < 4 { #expect(abs(power - 1) < 1e-9) }
        }
    }

    @Test func automaticSkipsSilenceAndShortensQuietEndings() {
        let profile = TransitionProfile(crossfadeDuration: 8, automatic: true)
        let outgoing = analysis(duration: 200, trailing: 4, quietTail: 12)
        let incoming = analysis(duration: 180, leading: 2.5)
        let plan = try! #require(TransitionPlanner.plan(
            profile: profile, outgoing: .init(duration: 200, analysis: outgoing), incoming: .init(duration: 180, analysis: incoming)
        ))
        #expect(plan.adjustments.contains(.skippedTrailingSilence))
        #expect(plan.adjustments.contains(.skippedLeadingSilence))
        #expect(plan.adjustments.contains(.shortenedForQuietEnding))
        #expect(plan.adjustments.contains(.outroCovered))
        #expect(abs(plan.outgoingEnd - 186.4) < 0.6)
        #expect(abs(plan.incomingStart - 2.5) < 0.5)
        #expect(abs(plan.fadeDuration - 4.8) < 1e-9)

        let manual = try! #require(TransitionPlanner.plan(
            profile: TransitionProfile(crossfadeDuration: 8), outgoing: .init(duration: 200, analysis: outgoing),
            incoming: .init(duration: 180, analysis: incoming)
        ))
        #expect(manual.adjustments.isEmpty)
        #expect(manual.outgoingEnd == 200)
    }

    @Test func automaticAlignsTheEntryToABeat() {
        let profile = TransitionProfile(crossfadeDuration: 6, automatic: true)
        let outgoing = analysis(duration: 200.2, bpm: 120, beatOffset: 0.1)
        let incoming = analysis(duration: 180, bpm: 121, beatOffset: 0.3)
        let plan = try! #require(TransitionPlanner.plan(
            profile: profile, outgoing: .init(duration: 200.2, analysis: outgoing), incoming: .init(duration: 180, analysis: incoming)
        ))
        #expect(plan.adjustments.contains(.beatMatched))
        let entry = plan.outgoingEnd - plan.overlap
        let phase = (entry - 0.1).truncatingRemainder(dividingBy: 0.5)
        #expect(min(phase, 0.5 - phase) < 1e-6)
        #expect(plan.outgoingEnd <= 200.2)
        #expect(abs(plan.incomingStart - 0.3) < 1e-9)

        let mismatched = analysis(duration: 180, bpm: 95, beatOffset: 0.3)
        let aligned = try! #require(TransitionPlanner.plan(
            profile: profile, outgoing: .init(duration: 200.2, analysis: outgoing), incoming: .init(duration: 180, analysis: mismatched)
        ))
        #expect(aligned.adjustments.contains(.cutAligned))
        #expect(aligned.adjustments.contains(.tempoClash))
        #expect(!aligned.adjustments.contains(.beatMatched))
        #expect(abs(aligned.incomingStart - 0.3) < 1e-9)
        #expect(aligned.outgoingEnd <= 200.2)
        let cutPhase = (aligned.outgoingEnd - 0.1).truncatingRemainder(dividingBy: 0.5)
        #expect(min(cutPhase, 0.5 - cutPhase) < 1e-6)
    }

    @Test func tempoCompatibilityAllowsHalfAndDoubleTime() {
        #expect(TransitionPlanner.temposCompatible(120, 124))
        #expect(TransitionPlanner.temposCompatible(70, 140))
        #expect(TransitionPlanner.temposCompatible(140, 70))
        #expect(!TransitionPlanner.temposCompatible(120, 100))
        #expect(!TransitionPlanner.temposCompatible(nil, 100))
    }

    @Test func overridesWinOverTheDefaultProfile() {
        var library = TransitionLibrary()
        let custom = TransitionProfile(crossfadeDuration: 3)
        library.overrides[TransitionProfile.pairKey(outgoing: "a", incoming: "b")] = custom
        #expect(library.profile(outgoing: "a", incoming: "b", default: .standard) == custom)
        #expect(library.profile(outgoing: "b", incoming: "a", default: .standard) == .standard)
    }

    @Test func leadTimeCoversFadeOffsetAndPreroll() {
        #expect(TransitionPlanner.leadTime(profile: .standard, preroll: 3) == 0)
        #expect(TransitionPlanner.leadTime(profile: TransitionProfile(crossfadeDuration: 6, outgoingEndOffset: 2), preroll: 3) == 11)
        #expect(TransitionPlanner.leadTime(profile: TransitionProfile(crossfadeDuration: 6, automatic: true), preroll: 3) == 29)
    }

    @Test func legacyCrossfadePlannerStillPlans() {
        let input = CrossfadePlanner.Input(
            crossfadeDuration: 6, pipelineSupportsCrossfade: true, repeatMode: .off, sleepAtSongEnd: false,
            alreadyCrossfading: false, isPlaying: true, duration: 200, position: 195, index: 0, queueCount: 2
        )
        #expect(CrossfadePlanner.plan(input)?.targetIndex == 1)
    }

    @Test func smoothPowerCurvePreservesConstantPowerAndSmoothEndpoints() {
        #expect(CrossfadeCurve.smoothPower.fadeIn(0) == 0)
        #expect(abs(CrossfadeCurve.smoothPower.fadeIn(1) - 1) < 1e-9)
        #expect(CrossfadeCurve.smoothPower.fadeOut(0) == 1)
        #expect(abs(CrossfadeCurve.smoothPower.fadeOut(1)) < 1e-9)
        #expect(CrossfadeCurve.smoothPower.fadeIn(0.05) < CrossfadeCurve.equalPower.fadeIn(0.05))
        #expect(CrossfadeCurve.smoothPower.fadeOut(0.95) < CrossfadeCurve.equalPower.fadeOut(0.95))
        for step in 0...40 {
            let t = Double(step) / 40.0
            let power = pow(CrossfadeCurve.smoothPower.fadeIn(t), 2) + pow(CrossfadeCurve.smoothPower.fadeOut(t), 2)
            #expect(abs(power - 1) < 1e-9)
        }
    }

    @Test func standardAutomaticUsesSmootherDefaults() {
        let defaults = TransitionProfile.standardAutomatic
        #expect(defaults.automatic)
        #expect(defaults.fadeOutCurve == .smoothPower)
        #expect(defaults.fadeInCurve == .equalPower)
        #expect(defaults.eqStyle == .warmSweep)
        #expect(defaults.phraseAlign)
        #expect(defaults.loudnessMatch)
        #expect(defaults.transitionVolume == 0.95)

        let plan = try! #require(TransitionPlanner.planAutomatic(
            profile: defaults, outgoing: .init(duration: 240), incoming: .init(duration: 240)
        ))
        #expect(plan.fadeDuration == 8)
        #expect(plan.overlap == 7.2)
        #expect(abs(plan.incomingEntryDelay - 0.8) < 0.001)
        #expect(plan.eqStyle == .warmSweep)
        #expect(plan.adjustments.contains(.eqSwept))
        #expect(plan.adjustments.contains(.earlyEntry))
        #expect(plan.adjustments.contains(.nextSongAudible))
        #expect(plan.incomingEarlyBoost > 0)
    }

    @Test func standardAutomaticKeepsTheIncomingSongAudibleEarlyInTheOverlap() {
        let plan = try! #require(TransitionPlanner.planAutomatic(
            profile: .standardAutomatic, outgoing: .init(duration: 240), incoming: .init(duration: 240)
        ))
        let twoSecondsAfterEntry = plan.incomingEntryDelay + 2
        #expect(plan.incomingGain(at: twoSecondsAfterEntry) > 0.3)
        #expect(plan.outgoingGain(at: twoSecondsAfterEntry) > 0.3)
    }

    @Test func rebasedPlanKeepsTheOutgoingEndAndStartsTheIncomingAtOnce() {
        let plan = try! #require(TransitionPlanner.planAutomatic(
            profile: TransitionProfile(crossfadeDuration: 8, overlapSeconds: 7), outgoing: .init(duration: 200), incoming: .init(duration: 200)
        ))
        #expect(plan.rebased(toOutgoingPosition: plan.outgoingFadeStart) == plan)
        let late = try! #require(plan.rebased(toOutgoingPosition: plan.outgoingFadeStart + 5))
        #expect(abs(late.outgoingEnd - plan.outgoingEnd) < 1e-9)
        #expect(abs(late.fadeDuration - 3) < 1e-9)
        #expect(late.incomingEntryDelay == 0)
        #expect(late.incomingGain(at: 0) == 0)
        #expect(abs(late.incomingGain(at: late.fadeDuration) - 1) < 1e-9)
        #expect(plan.rebased(toOutgoingPosition: plan.outgoingEnd - 0.2) == nil)
    }

    @Test func automaticPhraseAlignmentAndLoudnessMatching() {
        var outgoing = analysis(duration: 200.5, bpm: 120, beatOffset: 0.0)
        outgoing.integratedLoudnessLUFS = -14.0
        var incoming = analysis(duration: 180, bpm: 120, beatOffset: 0.0)
        incoming.integratedLoudnessLUFS = -10.0
        incoming.peakDb = -1.0

        let plan = try! #require(TransitionPlanner.planAutomatic(
            profile: .standardAutomatic,
            outgoing: .init(duration: 200.5, analysis: outgoing),
            incoming: .init(duration: 180, analysis: incoming)
        ))
        #expect(plan.adjustments.contains(.phraseAligned))
        #expect(plan.adjustments.contains(.loudnessMatched))
        #expect(plan.adjustments.contains(.eqSwept))
        #expect(abs(plan.incomingGainCompensation - pow(10.0, -4.0 / 20.0)) < 1e-6)
        let entry = plan.outgoingEnd - plan.overlap
        let barPhase = entry.truncatingRemainder(dividingBy: 2.0)
        #expect(min(barPhase, 2.0 - barPhase) < 1e-6)
    }
}
