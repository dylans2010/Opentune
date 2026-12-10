import Foundation

public enum RecommendationRejectionReason: String, Codable, Hashable, Sendable, CaseIterable {
    case sameTrack
    case unavailable
    case explicitContent
    case insufficientEvidence
    case incompatibleGenre
    case lowContextualRelevance
    case abruptTransition
    case duplicate
}

public struct RecommendationRelevanceAssessment: Hashable, Sendable {
    public var score: Double
    public var evidenceCoverage: Double
    public var passes: Bool
    public var rejectionReasons: [RecommendationRejectionReason]
    public var signals: AnchorRelevanceSignals

    public init(
        score: Double,
        evidenceCoverage: Double,
        passes: Bool,
        rejectionReasons: [RecommendationRejectionReason],
        signals: AnchorRelevanceSignals
    ) {
        self.score = score.isFinite ? AffinityMath.clamp(score, 0, 1) : 0
        self.evidenceCoverage = evidenceCoverage.isFinite ? AffinityMath.clamp(evidenceCoverage, 0, 1) : 0
        self.passes = passes
        self.rejectionReasons = rejectionReasons
        self.signals = signals
    }
}

public enum RecommendationRelevanceGuard {
    public static let minimumContextualScore = 0.28

    public static func assess(
        anchor: MusicItem,
        candidate: MusicItem,
        signals: AnchorRelevanceSignals,
        sources: Set<CandidateSource>,
        weights: ContextualPriorityWeights = .searchOrigin,
        minimumScore: Double = RecommendationRelevanceGuard.minimumContextualScore
    ) -> RecommendationRelevanceAssessment {
        var reasons: [RecommendationRejectionReason] = []
        if candidate.id == anchor.id { reasons.append(.sameTrack) }
        if candidate.id.isEmpty || !candidate.isTrack { reasons.append(.unavailable) }

        let priority = ContextualPriorityEngine.score(signals: signals, weights: weights)
        let sameArtist = !anchor.artistKey.isEmpty && anchor.artistKey == candidate.artistKey
        let genre = signals.genreCompatibility
        let musicalFlow = signals.musicalFlow ?? 0
        let transition = signals.transitionCompatibility ?? 0
        let acousticMood = signals.moodEnergyCompatibility ?? 0
        let tempo = signals.tempoRhythmCompatibility ?? 0
        let providerSeedEvidence = sources.contains(.relatedToSeed)

        if genre == 0, !sameArtist, musicalFlow < 0.25, transition < 0.3 {
            reasons.append(.incompatibleGenre)
        }

        let directEvidence = sameArtist
            || providerSeedEvidence
            || (genre ?? 0) >= 0.5
            || musicalFlow >= 0.35
            || transition >= 0.4
            || acousticMood >= 0.55
            || tempo >= 0.55
        let providerSupportedEvidence = providerSeedEvidence
            && ((genre ?? 0) > 0 || musicalFlow >= 0.2 || transition >= 0.25)
        guard directEvidence || providerSupportedEvidence else {
            reasons.append(.insufficientEvidence)
            return RecommendationRelevanceAssessment(
                score: priority.score,
                evidenceCoverage: priority.evidenceCoverage,
                passes: false,
                rejectionReasons: reasons,
                signals: signals
            )
        }

        if SongFlowEngine.assess(signals: signals).isAbrupt {
            reasons.append(.abruptTransition)
        }

        let threshold = max(0, min(1, minimumScore))
        if priority.score < threshold {
            reasons.append(.lowContextualRelevance)
        }

        return RecommendationRelevanceAssessment(
            score: priority.score,
            evidenceCoverage: priority.evidenceCoverage,
            passes: reasons.isEmpty,
            rejectionReasons: reasons,
            signals: signals
        )
    }

    public static func historicalPreference(
        candidate: MusicItem,
        profile: UserMusicProfile,
        now: Date
    ) -> Double? {
        let hasEvidence = profile.tracks.entries[candidate.id] != nil
            || (!candidate.artistKey.isEmpty && profile.artists.entries[candidate.artistKey] != nil)
            || (!candidate.genreKey.isEmpty && profile.genres.entries[candidate.genreKey] != nil)
        guard hasEvidence else { return nil }
        let track = max(0, profile.tracks.value(for: candidate.id, at: now))
        let artist = max(0, profile.artists.value(for: candidate.artistKey, at: now))
        let genre = max(0, profile.genres.value(for: candidate.genreKey, at: now))
        return AffinityMath.clamp(track * 0.5 + artist * 0.3 + genre * 0.2, 0, 1)
    }
}
