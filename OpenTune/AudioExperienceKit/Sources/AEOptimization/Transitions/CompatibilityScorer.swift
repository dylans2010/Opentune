import AEFoundation
import AEDSP
import AEIntelligence
import Foundation

// MARK: - Track features for transitions

/// The subset of musical intelligence a transition needs, detached from the full analysis record.
public struct AETrackTransitionProfile: Codable, Sendable, Hashable {
    public var trackID: String
    public var bpm: Double?
    public var camelot: String?
    public var musicalKey: String?
    public var loudnessLUFS: Double?
    public var truePeakDBTP: Double?
    public var beats: [Double]
    public var downbeats: [Double]
    public var durationSeconds: Double
    public var vocalMask: AEVocalActivityMap?
    public var energyCurve: [Double]
    public var hasNativeStems: Bool
    public var leadingSilenceSeconds: Double?
    public var trailingSilenceSeconds: Double?

    public init(
        trackID: String,
        bpm: Double? = nil,
        camelot: String? = nil,
        musicalKey: String? = nil,
        loudnessLUFS: Double? = nil,
        truePeakDBTP: Double? = nil,
        beats: [Double] = [],
        downbeats: [Double] = [],
        durationSeconds: Double = 0,
        vocalMask: AEVocalActivityMap? = nil,
        energyCurve: [Double] = [],
        hasNativeStems: Bool = false,
        leadingSilenceSeconds: Double? = nil,
        trailingSilenceSeconds: Double? = nil
    ) {
        self.trackID = trackID
        self.bpm = bpm
        self.camelot = camelot
        self.musicalKey = musicalKey
        self.loudnessLUFS = loudnessLUFS
        self.truePeakDBTP = truePeakDBTP
        self.beats = beats
        self.downbeats = downbeats
        self.durationSeconds = durationSeconds
        self.vocalMask = vocalMask
        self.energyCurve = energyCurve
        self.hasNativeStems = hasNativeStems
        self.leadingSilenceSeconds = leadingSilenceSeconds
        self.trailingSilenceSeconds = trailingSilenceSeconds
    }

    public init(
        track: AETrackDescriptor,
        intelligence: AEMusicalIntelligence,
        hasNativeStems: Bool = false,
        leadingSilenceSeconds: Double? = nil,
        trailingSilenceSeconds: Double? = nil
    ) {
        let energy = intelligence.loudness.map { loudness in
            loudness.shortTermEnvelope.isEmpty ? [max(0, 1 + loudness.integratedLUFS / 60)] : loudness.shortTermEnvelope.map { max(0, min(1, (($0 + 60) / 60))) }
        } ?? []
        self.init(
            trackID: track.id,
            bpm: intelligence.tempo?.bpm,
            camelot: intelligence.key?.camelot,
            musicalKey: intelligence.key?.displayName,
            loudnessLUFS: intelligence.loudness?.integratedLUFS,
            truePeakDBTP: intelligence.loudness?.truePeakDBTP,
            beats: intelligence.beats,
            downbeats: intelligence.downbeats,
            durationSeconds: intelligence.durationSeconds > 0 ? intelligence.durationSeconds : track.durationSeconds,
            vocalMask: intelligence.vocalActivity,
            energyCurve: energy,
            hasNativeStems: hasNativeStems,
            leadingSilenceSeconds: leadingSilenceSeconds,
            trailingSilenceSeconds: trailingSilenceSeconds
        )
    }

    public var secondsPerBeat: Double? {
        guard let bpm, bpm > 0 else { return nil }
        return 60 / bpm
    }

    public func energy(atSeconds seconds: Double) -> Double? {
        guard !energyCurve.isEmpty else { return nil }
        let normalized: Double
        if energyCurve.count == 1 {
            normalized = 0.5
        } else {
            normalized = max(0, min(1, seconds / max(durationSeconds, 1e-6))) * Double(energyCurve.count - 1)
        }
        let lower = Int(normalized.rounded(.down))
        let upper = min(lower + 1, energyCurve.count - 1)
        let fraction = normalized - Double(lower)
        return energyCurve[lower] * (1 - fraction) + energyCurve[upper] * fraction
    }
}

// MARK: - Compatibility

/// A composite compatibility vector. Every component is measured from real features or reported as
/// an explicit unknown (0.5) when the underlying analysis is absent.
public struct AECompatibilityVector: Codable, Sendable, Hashable {
    public var total: Double
    public var tempo: Double
    public var harmonic: Double
    public var vocalOverlap: Double
    public var phrase: Double
    public var energy: Double
    /// Effective ratio after considering half/double time, or nil when either tempo is unknown.
    public var tempoRatio: Double?
    /// True when the ratio is within the allowed stretch window (or an exact 2x/0.5x).
    public var isTempoCompatible: Bool
    /// Camelot wheel distance in 0...6, or nil when unknown.
    public var camelotDistance: Int?
    public var isHarmonicallyCompatible: Bool

    public init(
        total: Double,
        tempo: Double,
        harmonic: Double,
        vocalOverlap: Double,
        phrase: Double,
        energy: Double,
        tempoRatio: Double?,
        isTempoCompatible: Bool,
        camelotDistance: Int?,
        isHarmonicallyCompatible: Bool
    ) {
        self.total = total
        self.tempo = tempo
        self.harmonic = harmonic
        self.vocalOverlap = vocalOverlap
        self.phrase = phrase
        self.energy = energy
        self.tempoRatio = tempoRatio
        self.isTempoCompatible = isTempoCompatible
        self.camelotDistance = camelotDistance
        self.isHarmonicallyCompatible = isHarmonicallyCompatible
    }

    public var summary: String {
        String(
            format: "%.2f · tempo %.2f · key %.2f · vocal %.2f",
            total, tempo, harmonic, vocalOverlap
        )
    }
}

public enum CompatibilityScorer {
    /// Allowed tempo adjustment without a pitch change when the host supports stretching.
    public static let maximumStretch = 0.06
    /// Below this compatibility the planner prefers a filter-sweep / echo-out transition.
    public static let minimumBlendCompatibility = 0.35

    public static func score(
        outgoing: AETrackTransitionProfile,
        incoming: AETrackTransitionProfile,
        maximumStretch: Double = CompatibilityScorer.maximumStretch
    ) -> AECompatibilityVector {
        let tempo = tempoScore(outgoing: outgoing, incoming: incoming, maximumStretch: maximumStretch)
        let harmonic = harmonicScore(outgoing.camelot, incoming.camelot)
        let vocal = vocalScore(outgoing: outgoing, incoming: incoming)
        let phrase = phraseScore(outgoing: outgoing, incoming: incoming)
        let energy = energyScore(outgoing: outgoing, incoming: incoming)
        let total = 0.35 * tempo.score + 0.25 * harmonic.score + 0.15 * vocal + 0.10 * phrase + 0.15 * energy

        return AECompatibilityVector(
            total: min(max(total, 0), 1),
            tempo: tempo.score,
            harmonic: harmonic.score,
            vocalOverlap: vocal,
            phrase: phrase,
            energy: energy,
            tempoRatio: tempo.ratio,
            isTempoCompatible: tempo.isCompatible,
            camelotDistance: harmonic.distance,
            isHarmonicallyCompatible: (harmonic.distance ?? 0) <= 2
        )
    }

    // MARK: Tempo

    public static func tempoScore(
        outgoing: AETrackTransitionProfile,
        incoming: AETrackTransitionProfile,
        maximumStretch: Double = CompatibilityScorer.maximumStretch
    ) -> (score: Double, ratio: Double?, isCompatible: Bool) {
        guard let a = outgoing.bpm, let b = incoming.bpm, a > 0, b > 0 else {
            return (0.5, nil, false)
        }
        // Consider half and double time; a 2x relationship is mixable without stretching but is not
        // an exact tempo match.
        let candidates = [b / a, (b / 2) / a, (b * 2) / a]
        var best = candidates[0]
        for candidate in candidates where abs(log(candidate)) < abs(log(best)) {
            best = candidate
        }
        if abs(best - 1) <= maximumStretch {
            let normalized = abs(best - 1) / maximumStretch
            return (1 - 0.25 * normalized, best, true)
        }
        if abs(best - 1) <= 0.001 {
            return (1, best, true)
        }
        let octave = abs(log2(best))
        if abs(octave - 1) < 1e-6 {
            return (0.68, best, false)
        }
        let penalty = min(0.6, 0.18 * octave + 0.2)
        return (max(0.05, 0.7 - penalty), best, false)
    }

    // MARK: Harmonic

    /// Parses Camelot codes such as `8A` / `12B`. Returns (number 1...12, isMinor).
    public static func parseCamelot(_ code: String?) -> (number: Int, isMinor: Bool)? {
        guard let code else { return nil }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count >= 2 else { return nil }
        let letter = trimmed.last
        guard letter == "A" || letter == "B" else { return nil }
        guard let number = Int(trimmed.dropLast()), (1...12).contains(number) else { return nil }
        return (number, letter == "A")
    }

    /// Camelot distance: adjacent wheels are 1 apart; switching letter costs one step.
    public static func camelotDistance(_ a: String?, _ b: String?) -> Int? {
        guard let first = parseCamelot(a), let second = parseCamelot(b) else { return nil }
        let raw = abs(first.number - second.number)
        let wheel = min(raw, 12 - raw)
        return wheel + (first.isMinor == second.isMinor ? 0 : 1)
    }

    public static func harmonicScore(_ a: String?, _ b: String?) -> (score: Double, distance: Int?) {
        guard let distance = camelotDistance(a, b) else { return (0.5, nil) }
        switch distance {
        case 0: return (1.0, distance)
        case 1: return (0.86, distance)
        case 2: return (0.62, distance)
        case 3: return (0.38, distance)
        default: return (0.18, distance)
        }
    }

    // MARK: Vocal

    /// Returns a *discomfort* score: 1 means both tracks sing throughout the overlap.
    /// Unknown masks are treated as neutral (0.5).
    public static func vocalOverlapScore(outgoing: AETrackTransitionProfile, incoming: AETrackTransitionProfile) -> Double {
        guard let a = outgoing.vocalMask, let b = incoming.vocalMask, !a.mask.isEmpty, !b.mask.isEmpty else {
            return 0.5
        }
        let tailStart = max(0, outgoing.durationSeconds - 16)
        let headEnd = min(incoming.durationSeconds, 16)
        var samples = 0
        var conflicts = 0
        var time = tailStart
        while time < outgoing.durationSeconds {
            let incomingTime = time - tailStart
            guard incomingTime < headEnd else { break }
            if a.isVocal(atSeconds: time) && b.isVocal(atSeconds: incomingTime) { conflicts += 1 }
            samples += 1
            time += 0.25
        }
        guard samples > 0 else { return 0.5 }
        return Double(conflicts) / Double(samples)
    }

    private static func vocalScore(outgoing: AETrackTransitionProfile, incoming: AETrackTransitionProfile) -> Double {
        1 - vocalOverlapScore(outgoing: outgoing, incoming: incoming)
    }

    // MARK: Phrase and energy

    public static func phraseScore(outgoing: AETrackTransitionProfile, incoming: AETrackTransitionProfile) -> Double {
        if !outgoing.downbeats.isEmpty && !incoming.downbeats.isEmpty { return 1 }
        if !outgoing.beats.isEmpty && !incoming.beats.isEmpty { return 0.7 }
        return 0.3
    }

    public static func energyScore(outgoing: AETrackTransitionProfile, incoming: AETrackTransitionProfile) -> Double {
        guard let a = outgoing.loudnessLUFS, let b = incoming.loudnessLUFS else { return 0.5 }
        return exp(-abs(a - b) / 6)
    }

    /// Gain that makes the incoming track match the outgoing track's integrated loudness.
    public static func gainMatchDB(outgoing: AETrackTransitionProfile, incoming: AETrackTransitionProfile) -> Double {
        guard let a = outgoing.loudnessLUFS, let b = incoming.loudnessLUFS else { return 0 }
        return min(max(a - b, -12), 12)
    }
}
