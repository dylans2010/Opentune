import Foundation

/// Builds an explanation only from the signal that actually drove the
/// ranking. It never writes a reason after the fact: the reason is the
/// highest contribution, compared against a threshold relative to that
/// contribution (not a fixed value that most features can never reach),
/// and every claim in its text is checked against the profile. When no
/// verified claim is strong enough it returns `nil` and the UI shows no
/// explanation. An explanation describes the feature evidence, not the
/// final order: the diversity floor and confidence scaling are ranking
/// decisions that no single feature describes.
public struct RecommendationExplanationEngine: Sendable {
    public struct Context: Hashable, Sendable {
        public var seed: MusicItem?
        public var profile: UserMusicProfile
        public var sources: Set<CandidateSource>
        public var objective: RecommendationObjective?
        public var now: Date

        public init(
            seed: MusicItem? = nil,
            profile: UserMusicProfile,
            sources: Set<CandidateSource> = [],
            objective: RecommendationObjective? = nil,
            now: Date = Date()
        ) {
            self.seed = seed
            self.profile = profile
            self.sources = sources
            self.objective = objective
            self.now = now
        }
    }

    /// A feature only explains when it reaches this share of the top
    /// contribution.
    public static let relativeThreshold = 0.25

    public init() {}

    public func explain(
        candidate: MusicItem,
        features: RecommendationFeatureVector,
        model: PersonalizationModel,
        context: Context
    ) -> RecommendationExplanation? {
        let weights = model.usable().weights
        guard weights.count == features.values.count else { return nil }

        if context.objective == .rediscovery {
            let affinity = context.profile.tracks.value(for: candidate.id, at: context.now)
            let recency = AffinityMath.recency(
                lastPlayed: context.profile.lastPlayed[candidate.id],
                now: context.now,
                halfLife: 14 * 86_400
            )
            let plays = context.profile.playCounts[candidate.id, default: 0]
            if affinity > 0, plays >= 1, recency < 0.5 {
                return RecommendationExplanation(reason: .rediscoveredFavorite(candidate.title))
            }
        }

        var ranked: [(feature: ScoringFeature, contribution: Double)] = []
        for feature in ScoringFeature.allCases {
            let contribution = features[feature] * weights[feature.rawValue]
            guard contribution.isFinite, contribution > 0 else { continue }
            ranked.append((feature, contribution))
        }
        ranked.sort { lhs, rhs in
            if lhs.contribution != rhs.contribution { return lhs.contribution > rhs.contribution }
            return lhs.feature.rawValue < rhs.feature.rawValue
        }
        guard let top = ranked.first else { return nil }
        let threshold = top.contribution * Self.relativeThreshold

        for entry in ranked where entry.contribution >= threshold {
            if let explanation = explain(feature: entry.feature, candidate: candidate, context: context) {
                return explanation
            }
        }
        return nil
    }

    /// The reason for one contributing feature, only when the claim its
    /// text makes is true for this profile.
    private func explain(
        feature: ScoringFeature,
        candidate: MusicItem,
        context: Context
    ) -> RecommendationExplanation? {
        let profile = context.profile
        let now = context.now
        switch feature {
        case .artistAffinity:
            guard profile.artists.value(for: candidate.artistKey, at: now) >= 0.5,
                  profile.artists.confidence(for: candidate.artistKey, at: now) >= 0.3 else { return nil }
            let name = candidate.artistName ?? candidate.artistKey
            return name.isEmpty ? nil : RecommendationExplanation(reason: .favoriteArtist(name))
        case .genreAffinity:
            guard profile.genres.value(for: candidate.genreKey, at: now) >= 0.4 else { return nil }
            let genre = candidate.genreKey
            return genre.isEmpty ? nil : RecommendationExplanation(reason: .favoriteGenre(genre))
        case .albumAffinity:
            guard profile.albums.value(for: candidate.albumKey, at: now) > 0.2 else { return nil }
            let album = candidate.albumName ?? candidate.albumKey
            return album.isEmpty ? nil : RecommendationExplanation(reason: .previouslyEnjoyed(album))
        case .trackAffinity:
            guard profile.tracks.value(for: candidate.id, at: now) > 0.2 else { return nil }
            return RecommendationExplanation(reason: .previouslyEnjoyed(candidate.title))
        case .liked:
            guard candidate.isLiked else { return nil }
            return RecommendationExplanation(reason: .previouslyEnjoyed(candidate.title))
        case .seedArtist, .seedGenre:
            guard let seed = context.seed, seed.id != candidate.id else { return nil }
            guard profile.playCounts[seed.id, default: 0] >= 3 else { return nil }
            return RecommendationExplanation(reason: .similarTo(seed.title))
        case .similarity:
            guard let seed = context.seed, seed.id != candidate.id else { return nil }
            guard profile.playCounts[seed.id, default: 0] >= 3 else { return nil }
            return RecommendationExplanation(reason: .similarTo(seed.title))
        case .context:
            let source = context.sources.contains(.library) ? "library" : "discovery"
            return RecommendationExplanation(reason: .listeningContext(source))
        case .temporal:
            return RecommendationExplanation(reason: .listeningContext(Self.dayPart(now)))
        case .novelty, .sequence:
            return RecommendationExplanation(reason: .controlledDiscovery)
        case .recency, .play, .skip, .downloaded, .durationFit, .negative:
            return nil
        }
    }

    private static func dayPart(_ date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        case 17..<22: return "evening"
        default: return "late-night"
        }
    }
}
