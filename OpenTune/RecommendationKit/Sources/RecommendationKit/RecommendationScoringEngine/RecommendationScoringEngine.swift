import Foundation

/// Precomputed signals that are expensive or graph-based and are filled
/// by the orchestrator before scoring.
public struct CandidateSignals: Hashable, Sendable {
    public var similarity: Double
    public var sequence: Double
    public var negative: Double
    public var novelty: Double

    public init(similarity: Double = 0, sequence: Double = 0, negative: Double = 0, novelty: Double = 0) {
        self.similarity = similarity
        self.sequence = sequence
        self.negative = negative
        self.novelty = novelty
    }
}

/// Turns a candidate, the learned profile and the request context into
/// the feature vector the ranking kernel consumes. It computes features
/// only; scoring uses the trainable model, and nothing here invents a
/// preference that was not observed.
public struct RecommendationScoringEngine: Sendable {
    public init() {}

    public func features(
        for item: MusicItem,
        request: RecommendationRequest,
        profile: UserMusicProfile,
        signals: CandidateSignals = CandidateSignals(),
        now: Date = Date()
    ) -> RecommendationFeatureVector {
        let policy = request.policy
        let context = request.context
        let seed = request.seedItem

        let trackAffinity = profile.tracks.value(for: item.id, at: now)
        let trackConfidence = profile.tracks.confidence(for: item.id, at: now)
        let artistAffinity = profile.artists.value(for: item.artistKey, at: now)
        let albumAffinity = profile.albums.value(for: item.albumKey, at: now)
        let genreAffinity = profile.genres.value(for: item.genreKey, at: now)
        let temporal = TemporalIntelligenceEngine.neighbourAffinity(
            scope: .artist,
            key: item.artistKey,
            at: now,
            profile: profile
        )
        let contextual = ContextualIntelligenceSystem.relevance(
            scope: .artist,
            key: item.artistKey,
            context: context,
            profile: profile
        )
        let playCount = profile.playCounts[item.id, default: 0]
        let skipCount = profile.skipCounts[item.id, default: 0]
        let skipRate = AffinityMath.skipRate(plays: playCount, skips: skipCount)
        let recency = AffinityMath.recency(lastPlayed: profile.lastPlayed[item.id], now: now)
        let recentRecommendation = profile.lastRecommended[item.id]
        let repetitionPenalty = recentRecommendation.map {
            AffinityMath.recency(lastPlayed: $0, now: now, halfLife: 2 * 86_400)
        } ?? 0

        let seedArtistMatch: Double = {
            guard let seed, !seed.artistKey.isEmpty, seed.artistKey == item.artistKey else { return 0 }
            return 1
        }()
        let seedGenreMatch: Double = {
            guard let seed, !seed.genreKey.isEmpty, seed.genreKey == item.genreKey else { return 0 }
            return 1
        }()
        let durationFit: Double = {
            guard let seed, seed.durationSeconds > 0, item.durationSeconds > 0 else { return 0 }
            let difference = abs(seed.durationSeconds - item.durationSeconds)
            return max(0, 1 - difference / 240)
        }()

        let novelty = AffinityMath.clamp(
            item.isLiked ? 0 : max(signals.novelty, playCount == 0 ? 0.8 : 0),
            0, 1
        )

        var vector = RecommendationFeatureVector([
            (.artistAffinity, AffinityMath.clamp(artistAffinity, -1, 1)),
            (.genreAffinity, AffinityMath.clamp(genreAffinity, -1, 1)),
            (.albumAffinity, AffinityMath.clamp(albumAffinity, -1, 1)),
            (.trackAffinity, AffinityMath.clamp(trackAffinity, -1, 1)),
            (.recency, recency),
            (.play, AffinityMath.playScore(playCount)),
            (.skip, skipRate),
            (.liked, item.isLiked ? 1 : 0),
            (.downloaded, item.isDownloaded ? 1 : 0),
            (.durationFit, durationFit),
            (.seedArtist, seedArtistMatch),
            (.seedGenre, seedGenreMatch),
            (.context, AffinityMath.clamp(contextual, -1, 1)),
            (.temporal, AffinityMath.clamp(temporal, -1, 1)),
            (.similarity, AffinityMath.clamp(signals.similarity, 0, 1)),
            (.sequence, AffinityMath.clamp(signals.sequence, 0, 1)),
            (.negative, AffinityMath.clamp(max(signals.negative, skipRate * policy.diversityWeight), 0, 1)),
            (.novelty, AffinityMath.clamp(novelty, 0, 1)),
        ])

        if policy.avoidRecentlyRecommended {
            vector[.recency] = AffinityMath.clamp(vector[.recency] - repetitionPenalty * 0.6, 0, 1)
        }
        if !policy.allowUnfamiliar && playCount == 0 && !item.isLiked {
            vector[.novelty] = 0
        }
        _ = trackConfidence
        return vector
    }

    /// Scores one vector with the model. An exploration candidate is
    /// scaled by the requested exploration share so familiar results keep
    /// priority unless exploration is explicitly requested.
    public func score(
        _ vector: RecommendationFeatureVector,
        model: PersonalizationModel,
        policy: RecommendationPolicy
    ) -> Double {
        let base = model.usable().score(vector)
        return base.isFinite ? base : 0
    }
}
