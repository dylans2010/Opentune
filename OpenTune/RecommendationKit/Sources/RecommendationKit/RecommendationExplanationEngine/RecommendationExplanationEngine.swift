import Foundation

/// Builds an explanation only from the signal that actually drove the
/// ranking. It never writes a reason after the fact: when no positive
/// signal is strong enough, it returns `nil` and the UI shows no
/// explanation.
public struct RecommendationExplanationEngine: Sendable {
    public struct Context: Hashable, Sendable {
        public var seed: MusicItem?
        public var profile: UserMusicProfile
        public var sources: Set<CandidateSource>
        public var now: Date

        public init(
            seed: MusicItem? = nil,
            profile: UserMusicProfile,
            sources: Set<CandidateSource> = [],
            now: Date = Date()
        ) {
            self.seed = seed
            self.profile = profile
            self.sources = sources
            self.now = now
        }
    }

    public init() {}

    public func explain(
        candidate: MusicItem,
        features: RecommendationFeatureVector,
        model: PersonalizationModel,
        context: Context
    ) -> RecommendationExplanation? {
        let weights = model.usable().weights
        guard weights.count == features.values.count else { return nil }
        var bestFeature: ScoringFeature?
        var bestContribution = 0.35
        for feature in ScoringFeature.allCases {
            let contribution = features[feature] * weights[feature.rawValue]
            guard contribution > bestContribution else { continue }
            bestContribution = contribution
            bestFeature = feature
        }
        guard let feature = bestFeature else { return nil }

        switch feature {
        case .artistAffinity:
            let name = candidate.artistName ?? candidate.artistKey
            return name.isEmpty ? nil : RecommendationExplanation(reason: .favoriteArtist(name))
        case .genreAffinity:
            let genre = candidate.genreKey
            return genre.isEmpty ? nil : RecommendationExplanation(reason: .favoriteGenre(genre))
        case .albumAffinity:
            let album = candidate.albumName ?? candidate.albumKey
            return album.isEmpty ? nil : RecommendationExplanation(reason: .previouslyEnjoyed(album))
        case .trackAffinity:
            return RecommendationExplanation(reason: .previouslyEnjoyed(candidate.title))
        case .liked:
            return RecommendationExplanation(reason: .previouslyEnjoyed(candidate.title))
        case .seedArtist, .seedGenre, .similarity:
            if let seed = context.seed, seed.id != candidate.id {
                return RecommendationExplanation(reason: .similarTo(seed.title))
            }
            return nil
        case .context:
            let source = context.sources.contains(.library) ? "library" : "discovery"
            return RecommendationExplanation(reason: .listeningContext(source))
        case .temporal:
            let hour = Calendar.current.component(.hour, from: context.now)
            let band: String
            switch hour {
            case 5..<12: band = "morning"
            case 12..<17: band = "afternoon"
            case 17..<21: band = "evening"
            default: band = "late-night"
            }
            return RecommendationExplanation(reason: .listeningContext(band))
        case .novelty, .sequence:
            return RecommendationExplanation(reason: .controlledDiscovery)
        case .recency, .play, .skip, .downloaded, .durationFit, .negative:
            return nil
        }
    }
}
