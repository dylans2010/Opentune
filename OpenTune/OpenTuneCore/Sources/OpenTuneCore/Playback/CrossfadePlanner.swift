import Foundation

public enum CrossfadeCurve: String, Codable, CaseIterable, Sendable, Identifiable {
    case linear
    case equalPower
    case sCurve
    case smoothPower

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .linear: return "Linear"
        case .equalPower: return "Equal Power"
        case .sCurve: return "S-Curve"
        case .smoothPower: return "Smooth Power"
        }
    }

    public func fadeIn(_ progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        switch self {
        case .linear: return t
        case .equalPower: return sin(t * .pi / 2)
        case .sCurve: return t * t * (3 - 2 * t)
        case .smoothPower:
            let s = t * t * (3 - 2 * t)
            return sin(s * .pi / 2)
        }
    }

    public func fadeOut(_ progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        switch self {
        case .linear: return 1 - t
        case .equalPower: return cos(t * .pi / 2)
        case .sCurve: return 1 - t * t * (3 - 2 * t)
        case .smoothPower:
            let s = t * t * (3 - 2 * t)
            return cos(s * .pi / 2)
        }
    }
}

public enum TransitionEQStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case off
    case bassSwap
    case warmSweep

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .bassSwap: return "Bass Swap"
        case .warmSweep: return "Warm Blend"
        }
    }
}

public enum CrossfadePlanner {
    public struct Input: Sendable, Equatable {
        public var crossfadeDuration: Double
        public var pipelineSupportsCrossfade: Bool
        public var repeatMode: RepeatMode
        public var sleepAtSongEnd: Bool
        public var sleepTimerRemaining: Double?
        public var alreadyCrossfading: Bool
        public var isPlaying: Bool
        public var duration: Double
        public var position: Double
        public var index: Int
        public var queueCount: Int

        public init(
            crossfadeDuration: Double, pipelineSupportsCrossfade: Bool, repeatMode: RepeatMode,
            sleepAtSongEnd: Bool, sleepTimerRemaining: Double? = nil, alreadyCrossfading: Bool,
            isPlaying: Bool, duration: Double, position: Double, index: Int, queueCount: Int
        ) {
            self.crossfadeDuration = crossfadeDuration
            self.pipelineSupportsCrossfade = pipelineSupportsCrossfade
            self.repeatMode = repeatMode
            self.sleepAtSongEnd = sleepAtSongEnd
            self.sleepTimerRemaining = sleepTimerRemaining
            self.alreadyCrossfading = alreadyCrossfading
            self.isPlaying = isPlaying
            self.duration = duration
            self.position = position
            self.index = index
            self.queueCount = queueCount
        }
    }

    public struct Plan: Sendable, Equatable {
        public var targetIndex: Int
        public var fadeSeconds: Double

        public init(targetIndex: Int, fadeSeconds: Double) {
            self.targetIndex = targetIndex
            self.fadeSeconds = fadeSeconds
        }
    }

    public static let minimumFade: Double = 0.5

    public static func plan(_ input: Input) -> Plan? {
        guard input.crossfadeDuration > 0,
              input.pipelineSupportsCrossfade,
              input.repeatMode != .one,
              !input.sleepAtSongEnd,
              !input.alreadyCrossfading,
              input.isPlaying,
              input.duration.isFinite, input.position.isFinite,
              input.duration > input.crossfadeDuration + 1,
              input.queueCount > 0,
              input.index >= 0, input.index < input.queueCount else { return nil }

        let remaining = input.duration - input.position
        guard remaining <= input.crossfadeDuration, remaining > 0 else { return nil }
        if let sleep = input.sleepTimerRemaining, sleep <= remaining { return nil }

        let target: Int
        if input.index + 1 < input.queueCount {
            target = input.index + 1
        } else if input.repeatMode == .all {
            target = 0
        } else {
            return nil
        }
        guard target != input.index else { return nil }
        return Plan(targetIndex: target, fadeSeconds: max(minimumFade, min(input.crossfadeDuration, remaining)))
    }
}

public enum SleepFade {
    public static let choices: [Int] = [0, 10, 30, 60]
    public static let defaultSeconds = 10

    public static func normalized(_ seconds: Int?) -> Int {
        guard let seconds, choices.contains(seconds) else { return defaultSeconds }
        return seconds
    }

    public static func factor(remaining: Double, fadeSeconds: Int) -> Double {
        guard fadeSeconds > 0 else { return remaining > 0 ? 1 : 0 }
        return min(1, max(0, remaining / Double(fadeSeconds)))
    }
}

public enum GaplessPlanner {
    public static let defaultLookahead: Double = 12

    public static func targetIndex(
        enabled: Bool,
        crossfadeDuration: Double,
        repeatMode: RepeatMode,
        sleepAtSongEnd: Bool,
        currentIsLocal: Bool,
        nextIsLocal: (Int) -> Bool,
        index: Int,
        queueCount: Int,
        duration: Double,
        position: Double,
        lookahead: Double = defaultLookahead
    ) -> Int? {
        guard enabled, crossfadeDuration <= 0, repeatMode != .one, !sleepAtSongEnd, currentIsLocal,
              queueCount > 0, index >= 0, index < queueCount,
              duration > 0, duration.isFinite, position.isFinite,
              duration - position <= lookahead else { return nil }
        let target: Int
        if index + 1 < queueCount {
            target = index + 1
        } else if repeatMode == .all, queueCount > 1 {
            target = 0
        } else {
            return nil
        }
        return nextIsLocal(target) ? target : nil
    }
}

public struct TransitionProfile: Codable, Hashable, Sendable {
    public static let durationRange: ClosedRange<Double> = 0...12
    public static let offsetRange: ClosedRange<Double> = 0...15
    public static let volumeRange: ClosedRange<Double> = 0.5...1

    public var crossfadeDuration: Double
    public var overlapSeconds: Double
    public var outgoingEndOffset: Double
    public var incomingStartOffset: Double
    public var fadeOutCurve: CrossfadeCurve
    public var fadeInCurve: CrossfadeCurve
    public var transitionVolume: Double
    public var gapless: Bool
    public var automatic: Bool
    public var eqStyle: TransitionEQStyle
    public var phraseAlign: Bool
    public var loudnessMatch: Bool

    public init(
        crossfadeDuration: Double = 0, overlapSeconds: Double? = nil, outgoingEndOffset: Double = 0, incomingStartOffset: Double = 0,
        fadeOutCurve: CrossfadeCurve = .equalPower, fadeInCurve: CrossfadeCurve = .equalPower, transitionVolume: Double = 1,
        gapless: Bool = true, automatic: Bool = false,
        eqStyle: TransitionEQStyle = .off, phraseAlign: Bool = false, loudnessMatch: Bool = false
    ) {
        self.crossfadeDuration = crossfadeDuration
        self.overlapSeconds = overlapSeconds ?? crossfadeDuration
        self.outgoingEndOffset = outgoingEndOffset
        self.incomingStartOffset = incomingStartOffset
        self.fadeOutCurve = fadeOutCurve
        self.fadeInCurve = fadeInCurve
        self.transitionVolume = transitionVolume
        self.gapless = gapless
        self.automatic = automatic
        self.eqStyle = eqStyle
        self.phraseAlign = phraseAlign
        self.loudnessMatch = loudnessMatch
        self = clamped()
    }

    private enum CodingKeys: String, CodingKey {
        case crossfadeDuration, overlapSeconds, outgoingEndOffset, incomingStartOffset, fadeOutCurve, fadeInCurve
        case transitionVolume, gapless, automatic, eqStyle, phraseAlign, loudnessMatch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let duration = try c.decodeIfPresent(Double.self, forKey: .crossfadeDuration) ?? 0
        self.init(
            crossfadeDuration: duration,
            overlapSeconds: try c.decodeIfPresent(Double.self, forKey: .overlapSeconds),
            outgoingEndOffset: try c.decodeIfPresent(Double.self, forKey: .outgoingEndOffset) ?? 0,
            incomingStartOffset: try c.decodeIfPresent(Double.self, forKey: .incomingStartOffset) ?? 0,
            fadeOutCurve: (try? c.decodeIfPresent(CrossfadeCurve.self, forKey: .fadeOutCurve)) ?? .equalPower,
            fadeInCurve: (try? c.decodeIfPresent(CrossfadeCurve.self, forKey: .fadeInCurve)) ?? .equalPower,
            transitionVolume: try c.decodeIfPresent(Double.self, forKey: .transitionVolume) ?? 1,
            gapless: try c.decodeIfPresent(Bool.self, forKey: .gapless) ?? true,
            automatic: try c.decodeIfPresent(Bool.self, forKey: .automatic) ?? false,
            eqStyle: (try? c.decodeIfPresent(TransitionEQStyle.self, forKey: .eqStyle)) ?? .off,
            phraseAlign: try c.decodeIfPresent(Bool.self, forKey: .phraseAlign) ?? false,
            loudnessMatch: try c.decodeIfPresent(Bool.self, forKey: .loudnessMatch) ?? false
        )
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }

    public func clamped() -> TransitionProfile {
        var p = self
        p.crossfadeDuration = Self.clamp(crossfadeDuration, Self.durationRange, fallback: 0)
        p.overlapSeconds = Self.clamp(overlapSeconds, 0...p.crossfadeDuration, fallback: p.crossfadeDuration)
        p.outgoingEndOffset = Self.clamp(outgoingEndOffset, Self.offsetRange, fallback: 0)
        p.incomingStartOffset = Self.clamp(incomingStartOffset, Self.offsetRange, fallback: 0)
        p.transitionVolume = Self.clamp(transitionVolume, Self.volumeRange, fallback: 1)
        return p
    }

    public var crossfades: Bool { crossfadeDuration > 0 }

    public static let automaticFallbackDuration: Double = 8
    public static let automaticFallbackOverlap: Double = 7

    public var effectiveForAutomatic: TransitionProfile {
        guard automatic, crossfadeDuration <= 0 else { return self }
        var copy = self
        copy.crossfadeDuration = Self.automaticFallbackDuration
        copy.overlapSeconds = Self.automaticFallbackOverlap
        return copy.clamped()
    }

    public static let standard = TransitionProfile()

    public static let standardAutomatic = TransitionProfile(
        fadeOutCurve: .smoothPower,
        fadeInCurve: .equalPower,
        transitionVolume: 0.95,
        automatic: true,
        eqStyle: .warmSweep,
        phraseAlign: true,
        loudnessMatch: true
    )

    public static func migrated(crossfadeDuration: Double?, curve: CrossfadeCurve?, gapless: Bool?) -> TransitionProfile {
        TransitionProfile(
            crossfadeDuration: crossfadeDuration ?? 0,
            fadeOutCurve: curve ?? .equalPower,
            fadeInCurve: curve ?? .equalPower,
            gapless: gapless ?? true
        )
    }

    public static func pairKey(outgoing: String, incoming: String) -> String { "\(outgoing)>\(incoming)" }
}

public struct TransitionPreset: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isBuiltIn: Bool
    public var profile: TransitionProfile

    public init(id: String, name: String, isBuiltIn: Bool = false, profile: TransitionProfile) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.profile = profile
    }

    public static let builtIn: [TransitionPreset] = [
        TransitionPreset(id: "transition-gapless", name: "Gapless", isBuiltIn: true, profile: TransitionProfile()),
        TransitionPreset(id: "transition-classic", name: "Classic Crossfade", isBuiltIn: true, profile: TransitionProfile(crossfadeDuration: 6)),
        TransitionPreset(
            id: "transition-smooth", name: "Smooth Blend", isBuiltIn: true,
            profile: TransitionProfile(
                crossfadeDuration: 10, overlapSeconds: 8.5, fadeOutCurve: .smoothPower, fadeInCurve: .smoothPower,
                transitionVolume: 0.95, automatic: true, eqStyle: .warmSweep, phraseAlign: true, loudnessMatch: true
            )
        ),
        TransitionPreset(
            id: "transition-quick", name: "Quick Cut", isBuiltIn: true,
            profile: TransitionProfile(crossfadeDuration: 1.5, fadeOutCurve: .linear, fadeInCurve: .linear)
        ),
        TransitionPreset(
            id: "transition-beat", name: "Beat Mix", isBuiltIn: true,
            profile: TransitionProfile(
                crossfadeDuration: 8, fadeOutCurve: .smoothPower, fadeInCurve: .smoothPower,
                transitionVolume: 0.92, automatic: true, eqStyle: .bassSwap, phraseAlign: true, loudnessMatch: true
            )
        ),
        TransitionPreset(
            id: "transition-radio", name: "Radio Fade", isBuiltIn: true,
            profile: TransitionProfile(crossfadeDuration: 4, overlapSeconds: 1.5, fadeOutCurve: .sCurve, fadeInCurve: .linear)
        ),
    ]
}

public enum AutomaticTransitionSource: String, Sendable, CaseIterable {
    case pairOverride, userPreset, automatic, globalDefault, normalPlayback

    public var title: String {
        switch self {
        case .pairOverride: return "Saved for these songs"
        case .userPreset: return "Automatic preset"
        case .automatic: return "Automatic"
        case .globalDefault: return "Your AutoMix settings"
        case .normalPlayback: return "Normal playback"
        }
    }

    public var explanation: String {
        switch self {
        case .pairOverride:
            return "This pair has a saved custom transition, so it always wins over automatic settings."
        case .userPreset:
            return "No saved transition for this pair, so the preset you chose for automatic transitions applies."
        case .automatic:
            return "No saved transition or preset for this pair, so one is generated automatically from your global settings."
        case .globalDefault:
            return "Automatic transitions are off, so your global AutoMix settings apply."
        case .normalPlayback:
            return "No transition applies to this pair, so the songs play one after another."
        }
    }
}

public struct AutomaticTransitionResolution: Sendable, Equatable {
    public var profile: TransitionProfile
    public var source: AutomaticTransitionSource

    public init(profile: TransitionProfile, source: AutomaticTransitionSource) {
        self.profile = profile
        self.source = source
    }
}

public enum TransitionStrategy: String, Sendable, CaseIterable {
    case premixedEngine, twoPlayerCrossfade, gaplessJoin, normalPlayback

    public var title: String {
        switch self {
        case .premixedEngine: return "Sample-accurate mix"
        case .twoPlayerCrossfade: return "Two-player crossfade"
        case .gaplessJoin: return "Gapless join"
        case .normalPlayback: return "Normal playback"
        }
    }

    public var explanation: String {
        switch self {
        case .premixedEngine:
            return "Both songs are local, so the engine tries a sample-accurate premix. If the files use different sample rates or layouts it falls back to a two-player fade instead — never a claimed premix that did not happen."
        case .twoPlayerCrossfade:
            return "One or both songs are streamed, so the songs fade between two players instead of a premixed overlap."
        case .gaplessJoin:
            return "Both songs are local and crossfade is off, so the engine joins them with no gap."
        case .normalPlayback:
            return "This pair cannot overlap (a section is looping, Repeat One is on, or the songs are too short), so they play one after another."
        }
    }
}

public struct TransitionCapability: Sendable, Equatable {
    public var outgoingIsLocal: Bool
    public var incomingIsLocal: Bool
    public var sectionLooping: Bool
    public var singStemsActive: Bool
    public var repeatOne: Bool

    public init(
        outgoingIsLocal: Bool, incomingIsLocal: Bool, sectionLooping: Bool = false,
        singStemsActive: Bool = false, repeatOne: Bool = false
    ) {
        self.outgoingIsLocal = outgoingIsLocal
        self.incomingIsLocal = incomingIsLocal
        self.sectionLooping = sectionLooping
        self.singStemsActive = singStemsActive
        self.repeatOne = repeatOne
    }
}

public enum AutomaticTransitionPolicy {
    public static func strategy(profile: TransitionProfile, capability: TransitionCapability) -> TransitionStrategy {
        guard !capability.sectionLooping, !capability.repeatOne else { return .normalPlayback }
        if profile.crossfades {
            if capability.outgoingIsLocal, capability.incomingIsLocal, !capability.singStemsActive {
                return .premixedEngine
            }
            return .twoPlayerCrossfade
        }
        if profile.gapless, capability.outgoingIsLocal, capability.incomingIsLocal, !capability.singStemsActive {
            return .gaplessJoin
        }
        return .normalPlayback
    }
}

public struct TransitionLibrary: Codable, Hashable, Sendable {
    public var presets: [TransitionPreset]
    public var overrides: [String: TransitionProfile]
    public var automaticPresetId: String?

    public init(presets: [TransitionPreset] = [], overrides: [String: TransitionProfile] = [:], automaticPresetId: String? = nil) {
        self.presets = presets
        self.overrides = overrides
        self.automaticPresetId = automaticPresetId
    }

    private enum CodingKeys: String, CodingKey { case presets, overrides, automaticPresetId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presets = try c.decodeIfPresent([TransitionPreset].self, forKey: .presets) ?? []
        overrides = try c.decodeIfPresent([String: TransitionProfile].self, forKey: .overrides) ?? [:]
        automaticPresetId = try c.decodeIfPresent(String.self, forKey: .automaticPresetId)
    }

    public var allPresets: [TransitionPreset] { TransitionPreset.builtIn + presets }

    public var automaticPreset: TransitionPreset? {
        guard let automaticPresetId else { return nil }
        return allPresets.first { $0.id == automaticPresetId }
    }

    public func profile(outgoing: String, incoming: String?, default fallback: TransitionProfile) -> TransitionProfile {
        overrides[TransitionProfile.pairKey(outgoing: outgoing, incoming: incoming ?? "")] ?? fallback
    }

    public func resolve(outgoing: String?, incoming: String?, global: TransitionProfile) -> AutomaticTransitionResolution {
        if let outgoing, let incoming,
           let pair = overrides[TransitionProfile.pairKey(outgoing: outgoing, incoming: incoming)] {
            return AutomaticTransitionResolution(profile: pair, source: .pairOverride)
        }
        if global.automatic, let preset = automaticPreset {
            return AutomaticTransitionResolution(profile: preset.profile, source: .userPreset)
        }
        if global.automatic {
            return AutomaticTransitionResolution(profile: global.effectiveForAutomatic, source: .automatic)
        }
        return AutomaticTransitionResolution(profile: global, source: .globalDefault)
    }
}

public struct TransitionPlan: Equatable, Sendable {
    public enum Adjustment: String, Sendable, CaseIterable {
        case skippedTrailingSilence, skippedLeadingSilence, skippedQuietIntro, shortenedForQuietEnding, shortenedForEnergeticEnding, outroCovered, tempoMatched, tempoClash, cutAligned, beatAligned, beatMatched, phraseAligned, earlyEntry, hitAligned, fadeQuantized, loudnessMatched, blendBalanced, eqSwept, shortenedForTrackLength, nextSongAudible

        public var title: String {
            switch self {
            case .skippedTrailingSilence: return "Skips silence at the end"
            case .skippedLeadingSilence: return "Skips silence at the start"
            case .skippedQuietIntro: return "Enters on the first hit"
            case .shortenedForQuietEnding: return "Shorter fade for a quiet ending"
            case .shortenedForEnergeticEnding: return "Tighter fade — the ending stays loud"
            case .outroCovered: return "Hands over during the fading outro"
            case .tempoMatched: return "Longer blend — matching tempo"
            case .tempoClash: return "Shorter blend — tempos differ"
            case .cutAligned: return "Cuts on a bar"
            case .beatAligned: return "Starts on a beat"
            case .beatMatched: return "Beats lined up with the next song"
            case .phraseAligned: return "Aligned to a 4-beat phrase"
            case .earlyEntry: return "Next song joins early"
            case .hitAligned: return "Lands on the drop"
            case .fadeQuantized: return "Counts the fade in whole bars"
            case .loudnessMatched: return "Matched transition loudness"
            case .blendBalanced: return "Evens out the blend"
            case .eqSwept: return "Bass-swap EQ blend"
            case .shortenedForTrackLength: return "Shortened to fit the songs"
            case .nextSongAudible: return "Next song is audible right away"
            }
        }
    }

    public var outgoingFadeStart: Double
    public var fadeDuration: Double
    public var overlap: Double
    public var incomingStart: Double
    public var fadeOutCurve: CrossfadeCurve
    public var fadeInCurve: CrossfadeCurve
    public var volume: Double
    public var eqStyle: TransitionEQStyle
    public var incomingGainCompensation: Double
    /// A gain floor the incoming song rises to within ~1.2 s of entering, so the listener
    /// actually hears it under the outgoing fade instead of waiting for the curve.
    public var incomingEarlyBoost: Double
    public var adjustments: [Adjustment]

    public init(
        outgoingFadeStart: Double, fadeDuration: Double, overlap: Double, incomingStart: Double,
        fadeOutCurve: CrossfadeCurve, fadeInCurve: CrossfadeCurve, volume: Double,
        eqStyle: TransitionEQStyle = .off, incomingGainCompensation: Double = 1.0, adjustments: [Adjustment] = [],
        incomingEarlyBoost: Double = 0
    ) {
        self.outgoingFadeStart = outgoingFadeStart
        self.fadeDuration = fadeDuration
        self.overlap = overlap
        self.incomingStart = incomingStart
        self.fadeOutCurve = fadeOutCurve
        self.fadeInCurve = fadeInCurve
        self.volume = volume
        self.eqStyle = eqStyle
        self.incomingGainCompensation = incomingGainCompensation
        self.adjustments = adjustments
        self.incomingEarlyBoost = incomingEarlyBoost
    }

    public var outgoingEnd: Double { outgoingFadeStart + fadeDuration }
    public var incomingEntryDelay: Double { fadeDuration - overlap }
    public var totalDuration: Double { 2 * fadeDuration - overlap }
    public var incomingPositionAtHandover: Double { incomingStart + overlap }
    public var incomingResume: Double { incomingStart + fadeDuration }
    public var beatAligned: Bool {
        adjustments.contains(.beatAligned) || adjustments.contains(.beatMatched)
            || adjustments.contains(.phraseAligned) || adjustments.contains(.cutAligned)
    }

    public func rebased(toOutgoingPosition position: Double) -> TransitionPlan? {
        guard position.isFinite, position > outgoingFadeStart + 0.25 else { return self }
        let remaining = outgoingEnd - position
        guard remaining >= TransitionPlanner.minimumFade else { return nil }
        var copy = self
        copy.outgoingFadeStart = position
        copy.fadeDuration = remaining
        copy.overlap = min(overlap, remaining)
        return copy
    }

    private func dip(at time: Double) -> Double {
        guard volume < 1, overlap > 0, time > incomingEntryDelay, time < fadeDuration else { return 1 }
        let progress = (time - incomingEntryDelay) / overlap
        return 1 - (1 - volume) * sin(progress * .pi)
    }

    public func outgoingGain(at time: Double) -> Double {
        guard fadeDuration > 0 else { return time < 0 ? 1 : 0 }
        if time <= 0 { return 1 }
        if time >= fadeDuration { return 0 }
        return fadeOutCurve.fadeOut(time / fadeDuration) * dip(at: time)
    }

    public func incomingGain(at time: Double) -> Double {
        guard fadeDuration > 0 else { return time < 0 ? 0 : 1 }
        let local = time - incomingEntryDelay
        if local <= 0 { return 0 }
        if local >= fadeDuration { return 1 }
        var gain = fadeInCurve.fadeIn(local / fadeDuration)
        if incomingEarlyBoost > 0 {
            gain = max(gain, incomingEarlyBoost * min(1, local / 1.2))
        }
        return gain * dip(at: time)
    }
}

public enum TransitionPlanner {
    public struct Track: Sendable {
        public var duration: Double
        public var analysis: TrackAudioAnalysis?

        public init(duration: Double, analysis: TrackAudioAnalysis? = nil) {
            self.duration = duration
            self.analysis = analysis
        }
    }

    public static let minimumFade = 0.5
    public static let maximumSilenceSkip = 20.0
    public static let quietEndingRatio = 0.35
    public static let energeticEndingRatio = 1.35
    public static let maximumQuietIntro = 12.0
    public static let quietIntroMinimum = 4.0
    public static let tempoTolerance = 0.08

    public static func temposCompatible(_ a: Double?, _ b: Double?) -> Bool {
        guard let a, let b, a > 0, b > 0 else { return false }
        return [1.0, 2.0, 0.5].contains { abs(a / b - $0) / $0 <= tempoTolerance }
    }

    public static func planAutomatic(profile raw: TransitionProfile, outgoing: Track, incoming: Track) -> TransitionPlan? {
        plan(profile: raw.effectiveForAutomatic, outgoing: outgoing, incoming: incoming)
    }

    public static func plan(profile raw: TransitionProfile, outgoing: Track, incoming: Track) -> TransitionPlan? {
        let profile = raw.clamped()
        guard profile.crossfades, outgoing.duration.isFinite, outgoing.duration > 0 else { return nil }
        var adjustments: [TransitionPlan.Adjustment] = []
        var incomingEarlyBoost = 0.0
        var fade = profile.crossfadeDuration
        let overlapRatio = profile.overlapSeconds / profile.crossfadeDuration
        var endOffset = profile.outgoingEndOffset
        var incomingStart = profile.incomingStartOffset

        if profile.automatic {
            if let analysis = outgoing.analysis {
                let silence = min(analysis.trailingSilence, maximumSilenceSkip)
                if silence > endOffset + 0.25 {
                    endOffset = silence
                    adjustments.append(.skippedTrailingSilence)
                }
            }
            if let analysis = incoming.analysis {
                let silence = min(analysis.leadingSilence, maximumSilenceSkip)
                if silence > incomingStart + 0.25 {
                    incomingStart = silence
                    adjustments.append(.skippedLeadingSilence)
                }
                let probeEnd = min(analysis.durationSeconds, incomingStart + maximumQuietIntro)
                if probeEnd - incomingStart >= quietIntroMinimum,
                   let ratio = analysis.relativeEnergy(from: incomingStart, to: probeEnd), ratio < quietEndingRatio,
                   let hit = firstStrongLevel(in: analysis, from: incomingStart + 1.5, to: probeEnd) {
                    incomingStart = hit
                    adjustments.append(.skippedQuietIntro)
                }
            }
        }

        var end = outgoing.duration - endOffset
        if profile.automatic, let analysis = outgoing.analysis, fade > 2,
           let ratio = analysis.relativeEnergy(from: end - fade, to: end) {
            if ratio < quietEndingRatio {
                fade = max(2, fade * 0.6)
                adjustments.append(.shortenedForQuietEnding)
            } else if ratio > energeticEndingRatio {
                fade = max(2, fade * 0.75)
                adjustments.append(.shortenedForEnergeticEnding)
            }
        }

        if profile.automatic,
           let bpm = outgoing.analysis?.tempoBPM, bpm > 0,
           let inBpm = incoming.analysis?.tempoBPM, inBpm > 0 {
            fade = temposCompatible(bpm, inBpm) ? fade * 1.15 : fade * 0.8
        }

        if profile.automatic, let analysis = outgoing.analysis,
           let onset = outroOnset(in: analysis, endingAt: end) {
            let pulled = onset + min(fade * 0.5, 6)
            if pulled < end - 1 {
                end = pulled
                adjustments.append(.outroCovered)
            }
        }

        let outgoingRoom = end / 2
        let incomingRoom = incoming.duration.isFinite && incoming.duration > 0 ? (incoming.duration - incomingStart) / 2 : fade
        let room = min(outgoingRoom, incomingRoom)
        if fade > room {
            fade = room
            adjustments.append(.shortenedForTrackLength)
        }
        guard fade >= minimumFade, end > fade else { return nil }

        // Count the fade in whole bars (whole beats without phrase alignment) so the
        // fade start, the incoming entry and the outgoing exit can all sit on the
        // shared grid — the transition is composed, not just overlapped.
        if profile.automatic,
           let bpm = outgoing.analysis?.tempoBPM, bpm > 0,
           temposCompatible(bpm, incoming.analysis?.tempoBPM) {
            let quantum = profile.phraseAlign ? 240.0 / bpm : 60.0 / bpm
            let quantized = (fade / quantum).rounded() * quantum
            if quantized >= minimumFade, quantized <= end, abs(quantized - fade) > 0.01 {
                fade = quantized
                adjustments.append(.fadeQuantized)
            }
        }
        var fadeInCurve = profile.fadeInCurve
        var overlap = fade * overlapRatio
        if profile.automatic,
           let bpm = outgoing.analysis?.tempoBPM, bpm > 0,
           let inBpm = incoming.analysis?.tempoBPM, inBpm > 0 {
            if temposCompatible(bpm, inBpm) {
                let beat = 60.0 / bpm
                let quantum = profile.phraseAlign ? beat * 4 : beat
                let target = max(overlap, fade * 0.75)
                let snapped = min(fade, max(beat, (target / quantum).rounded() * quantum))
                if snapped > overlap + 0.5 {
                    overlap = snapped
                    adjustments.append(.tempoMatched)
                }
            } else {
                let capped = min(overlap, fade * 0.5)
                if capped < overlap - 0.5 {
                    overlap = capped
                    adjustments.append(.tempoClash)
                }
            }
        }
        if profile.automatic {
            // Enter almost at once — the listener hears the next song arriving under
            // the ending instead of waiting through seconds of fade for it.
            let delay = min(0.8, fade * 0.1)
            let earlyOverlap = min(fade, fade - delay)
            if overlap < earlyOverlap {
                overlap = earlyOverlap
                adjustments.append(.earlyEntry)
            }
            if overlap > 1 {
                // A fast presence ramp lifts the next song to an audible floor within
                // about a second of its entry, so the blend sounds like a blend for its
                // whole length rather than only near the handover.
                incomingEarlyBoost = 0.3
                adjustments.append(.nextSongAudible)
            }
        }
        if adjustments.contains(.earlyEntry), fadeInCurve == .sCurve || fadeInCurve == .smoothPower {
            // Early entries need a fast-rising curve so the incoming song is actually
            // audible during the overlap, not buried under the outgoing fade.
            fadeInCurve = .equalPower
        }
        var fadeStart = end - fade

        if profile.automatic, let analysis = outgoing.analysis, let bpm = analysis.tempoBPM, bpm > 0 {
            let period = 60 / bpm
            let inBpm = incoming.analysis?.tempoBPM
            let matched = temposCompatible(bpm, inBpm)
            // Matching (or unknown) tempos blend best when the next song enters on this song's
            // beat; clashing tempos sound cleaner cutting this song on a bar instead.
            let cutting = (inBpm ?? 0) > 0 && !matched
            let anchor = cutting ? end : end - overlap
            let shiftRange = (-fadeStart + 1e-9)...(outgoing.duration - end)
            let phraseBeat = profile.phraseAlign
                ? nearestPhraseBeat(
                    in: analysis.beatTimes, to: anchor,
                    within: min(period * 3, 1.5), shiftRange: shiftRange
                  )
                : nil
            if let beat = phraseBeat ?? analysis.nearestBeat(to: anchor, within: period / 2) {
                let shift = beat - anchor
                if fadeStart + shift > 0, end + shift <= outgoing.duration {
                    fadeStart += shift
                    end += shift
                    adjustments.append(phraseBeat != nil ? .phraseAligned : (cutting ? .cutAligned : .beatAligned))
                    if let next = incoming.analysis {
                        // Enter on the drop when one is close: the first strong
                        // transient is the musical handover point, and since the
                        // entry was just snapped to this song's bar, the drop lands
                        // on it too.
                        if matched, !adjustments.contains(.skippedQuietIntro),
                           let hit = firstStrongLevel(in: next, from: incomingStart, to: min(incomingStart + 8, next.durationSeconds)),
                           hit - incomingStart > 0.15, hit - incomingStart <= 4 {
                            incomingStart = hit
                            adjustments.removeAll { $0 == .beatAligned }
                            adjustments.append(.hitAligned)
                        } else if matched, let nextBeat = next.beatTimes.first(where: { $0 >= incomingStart }),
                           nextBeat - incomingStart < 60 / max(next.tempoBPM ?? bpm, 1) * 2 {
                            incomingStart = nextBeat
                            adjustments.removeAll { $0 == .beatAligned }
                            adjustments.append(.beatMatched)
                        } else if !matched, let nextBpm = next.tempoBPM, nextBpm > 0,
                                  let nextBeat = next.nearestBeat(to: incomingStart, within: 30 / nextBpm) {
                            incomingStart = nextBeat
                        }
                    }
                }
            }
        }

        var volume = profile.transitionVolume
        if profile.automatic, overlap > 1,
           let outAnalysis = outgoing.analysis, let inAnalysis = incoming.analysis,
           let outLevel = outAnalysis.relativeEnergy(from: end - overlap, to: end),
           let inLevel = inAnalysis.relativeEnergy(from: incomingStart, to: incomingStart + overlap),
           inLevel - outLevel > 0.3 {
            volume = max(0.5, volume - 0.15)
            adjustments.append(.blendBalanced)
        }

        var incomingGainCompensation = 1.0
        if profile.loudnessMatch,
           let outLUFS = outgoing.analysis?.integratedLoudnessLUFS,
           let inLUFS = incoming.analysis?.integratedLoudnessLUFS,
           outLUFS.isFinite, inLUFS.isFinite {
            var diffDb = min(max(outLUFS - inLUFS, -6.0), 4.0)
            if let peakDb = incoming.analysis?.peakDb, peakDb.isFinite {
                diffDb = min(diffDb, -0.5 - peakDb)
            }
            if abs(diffDb) >= 0.5 {
                incomingGainCompensation = pow(10.0, diffDb / 20.0)
                adjustments.append(.loudnessMatched)
            }
        }

        if profile.eqStyle != .off, overlap > 0 {
            adjustments.append(.eqSwept)
        }

        return TransitionPlan(
            outgoingFadeStart: fadeStart, fadeDuration: fade, overlap: overlap, incomingStart: incomingStart,
            fadeOutCurve: profile.fadeOutCurve, fadeInCurve: fadeInCurve, volume: volume,
            eqStyle: profile.eqStyle, incomingGainCompensation: incomingGainCompensation, adjustments: adjustments,
            incomingEarlyBoost: incomingEarlyBoost
        )
    }

    /// The last moment before `end` that still has real energy, if everything after it stays
    /// weak — i.e. where a dying outro begins. The handover rides over that tail instead of
    /// waiting through it, so the next song is already playing when this one runs out.
    private static func outroOnset(in analysis: TrackAudioAnalysis, endingAt end: Double) -> Double? {
        let peak = analysis.waveform.max() ?? 0
        guard peak > 0 else { return nil }
        let threshold = peak * 0.5
        var t = end - 1
        while t > 0, analysis.level(at: t) < threshold { t -= 1 }
        guard t > 0, end - t > 3 else { return nil }
        return t + 1
    }

    private static func firstStrongLevel(in analysis: TrackAudioAnalysis, from start: Double, to end: Double) -> Double? {
        let peak = analysis.waveform.max() ?? 0
        guard peak > 0 else { return nil }
        let threshold = peak * 0.6
        let steps = 120
        for index in 0..<steps {
            let t = start + (end - start) * (Double(index) + 0.5) / Double(steps)
            if analysis.level(at: t) >= threshold { return t }
        }
        return nil
    }

    private static func nearestPhraseBeat(
        in beats: [Double],
        to target: Double,
        within tolerance: Double,
        shiftRange: ClosedRange<Double>
    ) -> Double? {
        guard beats.count >= 8 else { return nil }
        var best: Double?
        var bestDistance = tolerance
        var index = 0
        while index < beats.count {
            let candidate = beats[index]
            let distance = abs(candidate - target)
            if distance <= bestDistance, shiftRange.contains(candidate - target) {
                bestDistance = distance
                best = candidate
            }
            index += 4
        }
        return best
    }

    public static func leadTime(profile raw: TransitionProfile, preroll: Double) -> Double {
        let profile = raw.clamped()
        guard profile.crossfades else { return 0 }
        return profile.crossfadeDuration + max(profile.outgoingEndOffset, profile.automatic ? maximumSilenceSkip : 0) + preroll
    }
}
