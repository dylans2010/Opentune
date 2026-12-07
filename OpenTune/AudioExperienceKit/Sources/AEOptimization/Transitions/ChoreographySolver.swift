import AEFoundation
import AEDSP
import AEIntelligence
import Foundation

// MARK: - Choreography

/// The six transition choreographies.
public enum AEChoreography: String, Codable, Sendable, CaseIterable, Hashable {
    case gaplessPurist
    case equalPowerCrossfade
    case bassSwapEQ
    case stemAware
    case filterSweepEchoOut
    case silenceTrimGainMatched

    public var displayName: String {
        switch self {
        case .gaplessPurist: "Gapless Purist"
        case .equalPowerCrossfade: "Equal-Power Crossfade"
        case .bassSwapEQ: "Bass-Swap EQ"
        case .stemAware: "Stem-Aware"
        case .filterSweepEchoOut: "Filter Sweep / Echo-Out"
        case .silenceTrimGainMatched: "Silence Trim + Gain Match"
        }
    }

    public var isBeatDriven: Bool {
        switch self {
        case .gaplessPurist, .silenceTrimGainMatched: false
        default: true
        }
    }
}

// MARK: - Settings

public struct AETransitionSettings: Codable, Sendable, Hashable {
    public var allowTempoStretch: Bool
    public var maximumTempoStretch: Double
    public var preferStemTransitions: Bool
    public var crossfadeBars: Int
    public var bassSwapBarOffset: Int
    public var filterSweepBars: Int
    public var beatsPerBar: Int
    public var allowPitchChange: Bool

    public init(
        allowTempoStretch: Bool = false,
        maximumTempoStretch: Double = 0.06,
        preferStemTransitions: Bool = true,
        crossfadeBars: Int = 8,
        bassSwapBarOffset: Int = 2,
        filterSweepBars: Int = 4,
        beatsPerBar: Int = 4,
        allowPitchChange: Bool = false
    ) {
        self.allowTempoStretch = allowTempoStretch
        self.maximumTempoStretch = min(max(maximumTempoStretch, 0), 0.12)
        self.preferStemTransitions = preferStemTransitions
        self.crossfadeBars = max(1, min(crossfadeBars, 64))
        self.bassSwapBarOffset = max(1, min(bassSwapBarOffset, 16))
        self.filterSweepBars = max(1, min(filterSweepBars, 32))
        self.beatsPerBar = max(1, min(beatsPerBar, 12))
        self.allowPitchChange = allowPitchChange
    }

    public static let standard = AETransitionSettings()
}

// MARK: - Plan

/// A sample-accurate transition plan. Times are absolute in each deck's own timeline.
public struct AETransitionPlan: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var outgoingTrackID: String
    public var incomingTrackID: String
    public var choreography: AEChoreography
    public var compatibility: AECompatibilityVector
    public var outgoingCueSeconds: Double
    public var incomingCueSeconds: Double
    public var crossfadeSeconds: Double
    public var bassSwapCueSeconds: Double?
    public var vocalFadeOut: ClosedRange<Double>?
    public var vocalFadeIn: ClosedRange<Double>?
    public var gainMatchDB: Double
    public var tempoRatio: Double?
    public var isTempoLocked: Bool
    public var isPitchPreserved: Bool
    public var loopBars: Int?
    public var notes: [String]

    public init(
        id: String = UUID().uuidString,
        outgoingTrackID: String,
        incomingTrackID: String,
        choreography: AEChoreography,
        compatibility: AECompatibilityVector,
        outgoingCueSeconds: Double,
        incomingCueSeconds: Double,
        crossfadeSeconds: Double,
        bassSwapCueSeconds: Double? = nil,
        vocalFadeOut: ClosedRange<Double>? = nil,
        vocalFadeIn: ClosedRange<Double>? = nil,
        gainMatchDB: Double = 0,
        tempoRatio: Double? = nil,
        isTempoLocked: Bool = false,
        isPitchPreserved: Bool = true,
        loopBars: Int? = nil,
        notes: [String] = []
    ) {
        self.id = id
        self.outgoingTrackID = outgoingTrackID
        self.incomingTrackID = incomingTrackID
        self.choreography = choreography
        self.compatibility = compatibility
        self.outgoingCueSeconds = outgoingCueSeconds
        self.incomingCueSeconds = incomingCueSeconds
        self.crossfadeSeconds = crossfadeSeconds
        self.bassSwapCueSeconds = bassSwapCueSeconds
        self.vocalFadeOut = vocalFadeOut
        self.vocalFadeIn = vocalFadeIn
        self.gainMatchDB = gainMatchDB
        self.tempoRatio = tempoRatio
        self.isTempoLocked = isTempoLocked
        self.isPitchPreserved = isPitchPreserved
        self.loopBars = loopBars
        self.notes = notes
    }

    public var summary: String {
        String(
            format: "%@ · out %.2fs → in %.2fs · %.1fs · %.2f",
            choreography.displayName, outgoingCueSeconds, incomingCueSeconds, crossfadeSeconds, compatibility.total
        )
    }
}

// MARK: - Planner

public enum AETransitionPlanner {

    // MARK: Public entry points

    public static func plan(
        outgoing: AETrackTransitionProfile,
        incoming: AETrackTransitionProfile,
        settings: AETransitionSettings = .standard
    ) throws(AEError) -> AETransitionPlan {
        guard outgoing.trackID != incoming.trackID else {
            throw .invalid("Cannot plan a transition from a track to itself.")
        }
        guard outgoing.durationSeconds > 0 || incoming.durationSeconds > 0 else {
            throw .invalid("Both tracks have unknown duration.")
        }
        let compatibility = CompatibilityScorer.score(
            outgoing: outgoing,
            incoming: incoming,
            maximumStretch: settings.allowTempoStretch ? settings.maximumTempoStretch : 0.005
        )
        let choreography = recommendedChoreography(
            outgoing: outgoing,
            incoming: incoming,
            compatibility: compatibility,
            settings: settings
        )
        return try plan(
            outgoing: outgoing,
            incoming: incoming,
            compatibility: compatibility,
            choreography: choreography,
            settings: settings
        )
    }

    public static func recommendedChoreography(
        outgoing: AETrackTransitionProfile,
        incoming: AETrackTransitionProfile,
        compatibility: AECompatibilityVector,
        settings: AETransitionSettings
    ) -> AEChoreography {
        // A continuous album boundary is a splice, not a blend.
        if let silence = outgoing.trailingSilenceSeconds, silence <= 0.02,
           let lead = incoming.leadingSilenceSeconds, lead <= 0.02 {
            return .gaplessPurist
        }
        if settings.preferStemTransitions, outgoing.hasNativeStems, incoming.hasNativeStems {
            return .stemAware
        }
        if !compatibility.isTempoCompatible || compatibility.total < CompatibilityScorer.minimumBlendCompatibility {
            return .filterSweepEchoOut
        }
        if compatibility.vocalOverlap > 0.35,
           outgoing.vocalMask != nil,
           incoming.vocalMask != nil {
            return .stemAware
        }
        if compatibility.harmonic < 0.6 {
            return .bassSwapEQ
        }
        if (outgoing.leadingSilenceSeconds ?? 0) > 0.4 || (incoming.leadingSilenceSeconds ?? 0) > 0.4 {
            return .silenceTrimGainMatched
        }
        return .equalPowerCrossfade
    }

    public static func plan(
        outgoing: AETrackTransitionProfile,
        incoming: AETrackTransitionProfile,
        compatibility: AECompatibilityVector,
        choreography: AEChoreography,
        settings: AETransitionSettings = .standard
    ) throws(AEError) -> AETransitionPlan {
        let barSeconds = secondsPerBar(
            outgoing: outgoing,
            incoming: incoming,
            compatibility: compatibility,
            settings: settings
        )
        let requestedBars: Int
        switch choreography {
        case .gaplessPurist: requestedBars = 0
        case .filterSweepEchoOut: requestedBars = settings.filterSweepBars
        case .silenceTrimGainMatched: requestedBars = 0
        default: requestedBars = settings.crossfadeBars
        }
        let crossfade = min(max(barSeconds * Double(requestedBars), 0), max(0.5, outgoing.durationSeconds - 0.05))

        // Outgoing cue: the last downbeat that leaves room for the blend.
        let desiredOut = max(0, outgoing.durationSeconds - max(crossfade, 0.01))
        let outgoingCue = snapOutgoing(desired: desiredOut, profile: outgoing)
        let incomingCue = choreography == .silenceTrimGainMatched
            ? max(0, incoming.leadingSilenceSeconds ?? 0)
            : snapIncoming(desired: 0, profile: incoming)

        var notes: [String] = []
        if outgoingCue < desiredOut - 0.25 {
            notes.append("Mix-out moved to the preceding downbeat to stay on the grid.")
        }

        // Bass swap at a bar boundary inside the blend.
        var bassSwap: Double?
        if choreography == .bassSwapEQ || choreography == .stemAware {
            if let bpm = outgoing.bpm ?? incoming.bpm, bpm > 0, crossfade >= barSeconds {
                let swapOffset = min(Double(settings.bassSwapBarOffset) * barSeconds, crossfade * 0.5)
                bassSwap = snapOutgoing(desired: outgoingCue + swapOffset, profile: outgoing)
            } else {
                bassSwap = outgoingCue + crossfade * 0.5
                notes.append("No beat grid: bass swap placed at the midpoint of the blend.")
            }
        }

        var vocalFadeOut: ClosedRange<Double>?
        var vocalFadeIn: ClosedRange<Double>?
        if choreography == .stemAware {
            let fade = min(max(crossfade * 0.5, 1), 8)
            vocalFadeOut = max(0, outgoingCue - fade * 0.25)...min(outgoing.durationSeconds, outgoingCue + fade)
            vocalFadeIn = incomingCue...min(incoming.durationSeconds, incomingCue + fade)
            notes.append("Vocal stems are faded across the blend; drums and bass carry the groove.")
        }

        if choreography == .filterSweepEchoOut {
            notes.append("No safe blend: outgoing material is swept and echoed out over \(Int(requestedBars)) bars.")
        }

        if choreography == .gaplessPurist {
            let boundary = outgoing.durationSeconds
            return AETransitionPlan(
                outgoingTrackID: outgoing.trackID,
                incomingTrackID: incoming.trackID,
                choreography: choreography,
                compatibility: compatibility,
                outgoingCueSeconds: boundary,
                incomingCueSeconds: max(0, incoming.leadingSilenceSeconds ?? 0),
                crossfadeSeconds: 0,
                bassSwapCueSeconds: nil,
                gainMatchDB: CompatibilityScorer.gainMatchDB(outgoing: outgoing, incoming: incoming),
                tempoRatio: compatibility.tempoRatio,
                isTempoLocked: false,
                isPitchPreserved: true,
                notes: notes
            )
        }

        let gain = CompatibilityScorer.gainMatchDB(outgoing: outgoing, incoming: incoming)
        let willStretch = settings.allowTempoStretch
            && compatibility.isTempoCompatible
            && (compatibility.tempoRatio.map { abs($0 - 1) > 0.0005 } ?? false)

        return AETransitionPlan(
            outgoingTrackID: outgoing.trackID,
            incomingTrackID: incoming.trackID,
            choreography: choreography,
            compatibility: compatibility,
            outgoingCueSeconds: outgoingCue,
            incomingCueSeconds: incomingCue,
            crossfadeSeconds: crossfade,
            bassSwapCueSeconds: bassSwap,
            vocalFadeOut: vocalFadeOut,
            vocalFadeIn: vocalFadeIn,
            gainMatchDB: gain,
            tempoRatio: compatibility.tempoRatio,
            isTempoLocked: willStretch,
            isPitchPreserved: !settings.allowPitchChange,
            loopBars: choreography == .filterSweepEchoOut ? settings.filterSweepBars : nil,
            notes: notes
        )
    }

    // MARK: Helpers

    public static func secondsPerBar(
        outgoing: AETrackTransitionProfile,
        incoming: AETrackTransitionProfile,
        compatibility: AECompatibilityVector,
        settings: AETransitionSettings
    ) -> Double {
        var bpm = outgoing.bpm ?? incoming.bpm ?? 120
        if let ratio = compatibility.tempoRatio, ratio > 0 {
            bpm *= ratio
        }
        guard bpm > 0 else { return 2 }
        return 60 / bpm * Double(settings.beatsPerBar)
    }

    /// Snaps to the last downbeat at or before `desired`, else the last beat, else the raw time.
    public static func snapOutgoing(desired: Double, profile: AETrackTransitionProfile) -> Double {
        if let downbeat = profile.downbeats.last(where: { $0 <= desired + 1e-6 }) {
            return downbeat
        }
        if let beat = profile.beats.last(where: { $0 <= desired + 1e-6 }) {
            return beat
        }
        return max(0, min(desired, profile.durationSeconds))
    }

    /// Snaps to the first downbeat at or after `desired`, else the first beat, else the raw time.
    public static func snapIncoming(desired: Double, profile: AETrackTransitionProfile) -> Double {
        if let downbeat = profile.downbeats.first(where: { $0 >= desired - 1e-6 }) {
            return downbeat
        }
        if let beat = profile.beats.first(where: { $0 >= desired - 1e-6 }) {
            return beat
        }
        return max(0, min(desired, profile.durationSeconds))
    }

    /// True when `time` is within `tolerance` of a real beat.
    public static func isOnBeat(_ time: Double, profile: AETrackTransitionProfile, tolerance: Double = 0.03) -> Bool {
        profile.beats.contains { abs($0 - time) <= tolerance }
            || profile.downbeats.contains { abs($0 - time) <= tolerance }
    }
}
