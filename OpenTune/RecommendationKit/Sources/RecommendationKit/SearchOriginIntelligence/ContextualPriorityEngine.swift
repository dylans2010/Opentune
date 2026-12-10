import Foundation
import RecommendationNative

public struct AnchorRelevanceSignals: Hashable, Sendable {
    public var musicalFlow: Double?
    public var genreCompatibility: Double?
    public var artistRelationship: Double?
    public var moodEnergyCompatibility: Double?
    public var transitionCompatibility: Double?
    public var tempoRhythmCompatibility: Double?
    public var historicalPreference: Double?

    public init(
        musicalFlow: Double? = nil,
        genreCompatibility: Double? = nil,
        artistRelationship: Double? = nil,
        moodEnergyCompatibility: Double? = nil,
        transitionCompatibility: Double? = nil,
        tempoRhythmCompatibility: Double? = nil,
        historicalPreference: Double? = nil
    ) {
        self.musicalFlow = Self.sanitize(musicalFlow)
        self.genreCompatibility = Self.sanitize(genreCompatibility)
        self.artistRelationship = Self.sanitize(artistRelationship)
        self.moodEnergyCompatibility = Self.sanitize(moodEnergyCompatibility)
        self.transitionCompatibility = Self.sanitize(transitionCompatibility)
        self.tempoRhythmCompatibility = Self.sanitize(tempoRhythmCompatibility)
        self.historicalPreference = Self.sanitize(historicalPreference)
    }

    private static func sanitize(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return AffinityMath.clamp(value, 0, 1)
    }
}

public struct ContextualPriorityWeights: Hashable, Codable, Sendable {
    public var musicalFlow: Double
    public var genre: Double
    public var artistRelationship: Double
    public var moodEnergy: Double
    public var transition: Double
    public var tempoRhythm: Double
    public var historicalPreference: Double

    public init(
        musicalFlow: Double = 0.30,
        genre: Double = 0.20,
        artistRelationship: Double = 0.15,
        moodEnergy: Double = 0.15,
        transition: Double = 0.10,
        tempoRhythm: Double = 0.05,
        historicalPreference: Double = 0.05
    ) {
        self.musicalFlow = Self.valid(musicalFlow, fallback: 0.30)
        self.genre = Self.valid(genre, fallback: 0.20)
        self.artistRelationship = Self.valid(artistRelationship, fallback: 0.15)
        self.moodEnergy = Self.valid(moodEnergy, fallback: 0.15)
        self.transition = Self.valid(transition, fallback: 0.10)
        self.tempoRhythm = Self.valid(tempoRhythm, fallback: 0.05)
        self.historicalPreference = Self.valid(historicalPreference, fallback: 0.05)
    }

    public static let searchOrigin = ContextualPriorityWeights()

    public var total: Double {
        musicalFlow + genre + artistRelationship + moodEnergy + transition + tempoRhythm + historicalPreference
    }

    private static func valid(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite, value >= 0 else { return fallback }
        return min(value, 1)
    }
}

public struct ContextualPriorityScore: Hashable, Sendable {
    public var score: Double
    public var evidenceCoverage: Double
    public var usedSignals: Int

    public init(score: Double, evidenceCoverage: Double, usedSignals: Int) {
        self.score = score.isFinite ? AffinityMath.clamp(score, 0, 1) : 0
        self.evidenceCoverage = evidenceCoverage.isFinite ? AffinityMath.clamp(evidenceCoverage, 0, 1) : 0
        self.usedSignals = max(0, usedSignals)
    }
}

public enum ContextualPriorityEngine {
    public static func score(
        signals: AnchorRelevanceSignals,
        weights: ContextualPriorityWeights = .searchOrigin
    ) -> ContextualPriorityScore {
        let entries: [(value: Double?, weight: Double, contextual: Bool)] = [
            (signals.musicalFlow, weights.musicalFlow, true),
            (signals.genreCompatibility, weights.genre, true),
            (signals.artistRelationship, weights.artistRelationship, true),
            (signals.moodEnergyCompatibility, weights.moodEnergy, true),
            (signals.transitionCompatibility, weights.transition, true),
            (signals.tempoRhythmCompatibility, weights.tempoRhythm, true),
            (signals.historicalPreference, weights.historicalPreference, false),
        ]
        var weightedTotal = 0.0
        var availableWeight = 0.0
        var contextualAvailableWeight = 0.0
        var contextualPossibleWeight = 0.0
        var count = 0
        for entry in entries {
            if entry.contextual { contextualPossibleWeight += entry.weight }
            guard let value = entry.value, entry.weight > 0 else { continue }
            weightedTotal += value * entry.weight
            availableWeight += entry.weight
            if entry.contextual { contextualAvailableWeight += entry.weight }
            count += 1
        }
        guard availableWeight > 0 else {
            return ContextualPriorityScore(score: 0, evidenceCoverage: 0, usedSignals: 0)
        }
        return ContextualPriorityScore(
            score: weightedTotal / availableWeight,
            evidenceCoverage: contextualPossibleWeight > 0
                ? contextualAvailableWeight / contextualPossibleWeight
                : 0,
            usedSignals: count
        )
    }

    public static func acousticSimilarity(
        _ anchor: RKAudioFeatures?,
        _ candidate: RKAudioFeatures?
    ) -> Double? {
        guard let anchor, let candidate else { return nil }
        let components = [
            normalizedDistance(anchor.rms, candidate.rms, scale: 0.08),
            normalizedDistance(anchor.zero_crossing_rate, candidate.zero_crossing_rate, scale: 0.08),
            normalizedLogDistance(anchor.spectral_centroid_hz, candidate.spectral_centroid_hz, ratio: 1.8),
            normalizedLogDistance(anchor.spectral_rolloff_hz, candidate.spectral_rolloff_hz, ratio: 1.8),
            normalizedDistance(anchor.spectral_flux, candidate.spectral_flux, scale: 0.08),
            normalizedDistance(anchor.crest_factor_db, candidate.crest_factor_db, scale: 8),
        ].compactMap { $0 }
        guard !components.isEmpty else { return nil }
        return components.reduce(0, +) / Double(components.count)
    }

    public static func tempoRhythmCompatibility(
        _ anchor: RKAudioFeatures?,
        _ candidate: RKAudioFeatures?
    ) -> Double? {
        guard let anchor, let candidate, anchor.tempo_bpm > 0, candidate.tempo_bpm > 0 else { return nil }
        let direct = normalizedLogDistance(anchor.tempo_bpm, candidate.tempo_bpm, ratio: 1.35) ?? 0
        let halfTime = normalizedLogDistance(anchor.tempo_bpm * 2, candidate.tempo_bpm, ratio: 1.35) ?? 0
        let doubleTime = normalizedLogDistance(anchor.tempo_bpm, candidate.tempo_bpm * 2, ratio: 1.35) ?? 0
        return max(direct, halfTime, doubleTime)
    }

    public static func moodEnergyCompatibility(
        _ anchor: RKAudioFeatures?,
        _ candidate: RKAudioFeatures?
    ) -> Double? {
        guard let anchor, let candidate else { return nil }
        let energy = normalizedDistance(anchor.rms, candidate.rms, scale: 0.1) ?? 0
        let dynamics = normalizedDistance(anchor.crest_factor_db, candidate.crest_factor_db, scale: 9) ?? 0
        let brightness = normalizedLogDistance(anchor.spectral_centroid_hz, candidate.spectral_centroid_hz, ratio: 2.1) ?? 0
        return energy * 0.45 + dynamics * 0.25 + brightness * 0.3
    }

    public static func genreCompatibility(anchor: MusicItem, candidate: MusicItem) -> Double? {
        let anchorGenre = anchor.genreKey
        let candidateGenre = candidate.genreKey
        guard !anchorGenre.isEmpty, !candidateGenre.isEmpty else { return nil }
        if anchorGenre == candidateGenre { return 1 }
        let left = CandidateRetrievalEngine.genreComponents(anchorGenre)
        let right = CandidateRetrievalEngine.genreComponents(candidateGenre)
        guard !left.isEmpty, !right.isEmpty else { return nil }
        let overlap = left.intersection(right)
        if !overlap.isEmpty {
            return 0.55 + 0.45 * Double(overlap.count) / Double(max(left.count, right.count))
        }
        return 0
    }

    private static func normalizedDistance(_ left: Double, _ right: Double, scale: Double) -> Double? {
        guard left.isFinite, right.isFinite, scale > 0 else { return nil }
        return AffinityMath.clamp(1 - abs(left - right) / scale, 0, 1)
    }

    private static func normalizedLogDistance(_ left: Double, _ right: Double, ratio: Double) -> Double? {
        guard left.isFinite, right.isFinite, left > 0, right > 0, ratio > 1 else { return nil }
        let measured = max(left / right, right / left)
        return AffinityMath.clamp(1 - log(measured) / log(ratio), 0, 1)
    }
}
