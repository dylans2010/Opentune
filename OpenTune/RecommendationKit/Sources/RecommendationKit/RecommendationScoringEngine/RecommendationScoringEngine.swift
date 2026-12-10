import Foundation

public struct CandidateSignals: Hashable, Sendable {
    public var similarity: Double
    public var sequence: Double
    public var negative: Double
    public var novelty: Double
    public var acousticSimilarity: Double?
    public var moodEnergyCompatibility: Double?
    public var tempoRhythmCompatibility: Double?

    public init(
        similarity: Double = 0,
        sequence: Double = 0,
        negative: Double = 0,
        novelty: Double = 0,
        acousticSimilarity: Double? = nil,
        moodEnergyCompatibility: Double? = nil,
        tempoRhythmCompatibility: Double? = nil
    ) {
        self.similarity = similarity
        self.sequence = sequence
        self.negative = negative
        self.novelty = novelty
        self.acousticSimilarity = acousticSimilarity
        self.moodEnergyCompatibility = moodEnergyCompatibility
        self.tempoRhythmCompatibility = tempoRhythmCompatibility
    }
}

public struct ScoredCandidate: Hashable, Sendable {
    public var item: MusicItem
    public var score: Double
    public var vector: RecommendationFeatureVector
    public var confidence: Double
    public var isExploration: Bool

    public init(
        item: MusicItem,
        score: Double,
        vector: RecommendationFeatureVector,
        confidence: Double,
        isExploration: Bool = false
    ) {
        self.item = item
        self.score = score.isFinite ? score : 0
        self.vector = vector
        self.confidence = confidence.isFinite ? AffinityMath.clamp(confidence, 0, 1) : 0
        self.isExploration = isExploration
    }
}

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
        let artistAffinity = profile.artists.value(for: item.artistKey, at: now)
        let albumAffinity = profile.albums.value(for: item.albumKey, at: now)
        let genreAffinity = profile.genres.value(for: item.genreKey, at: now)
        let artistTemporal = TemporalIntelligenceEngine.neighbourAffinity(
            scope: .artist,
            key: item.artistKey,
            at: now,
            profile: profile
        )
        let trackTemporal = TemporalIntelligenceEngine.neighbourAffinity(
            scope: .track,
            key: item.id,
            at: now,
            profile: profile
        )
        let temporal = abs(trackTemporal) > abs(artistTemporal) ? trackTemporal : artistTemporal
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

        let novelty = AffinityMath.clamp(signals.novelty, 0, 1)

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
            (.negative, AffinityMath.clamp(max(signals.negative, 0), 0, 1)),
            (.novelty, novelty),
        ])

        // Replays and deliberate rewinds are stronger evidence of affinity than
        // ordinary plays, so they intensify the play feature beyond the raw count.
        let replays = profile.replayCounts[item.id, default: 0]
        let relistens = profile.relistenCounts[item.id, default: 0]
        if playCount > 0 {
            let intensity = min(1, Double(replays) / 3) * 0.2
                + min(1, Double(relistens) / 6) * 0.1
            if intensity > 0 {
                vector[.play] = AffinityMath.clamp(vector[.play] + intensity, 0, 1)
            }
        }

        if policy.avoidRecentlyRecommended {
            vector[.recency] = AffinityMath.clamp(vector[.recency] - repetitionPenalty * 0.6, 0, 1)
        }
        if !policy.allowUnfamiliar && playCount == 0 && !item.isLiked {
            vector[.novelty] = 0
        }
        return vector
    }

    public func score(
        _ vector: RecommendationFeatureVector,
        model: PersonalizationModel,
        policy: RecommendationPolicy
    ) -> Double {
        let base = model.usable().score(vector)
        return base.isFinite ? base : 0
    }

    public func scored(
        _ candidates: [(item: MusicItem, vector: RecommendationFeatureVector, confidence: Double)],
        model: PersonalizationModel,
        policy: RecommendationPolicy
    ) -> [ScoredCandidate] {
        guard !candidates.isEmpty else { return [] }
        let all = candidates
            .map { candidate in
                ScoredCandidate(
                    item: candidate.item,
                    score: score(candidate.vector, model: model, policy: policy),
                    vector: candidate.vector,
                    confidence: candidate.confidence
                )
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.id < rhs.item.id
            }

        var pool = all
        if policy.minimumConfidence > 0 {
            let confident = all.filter { $0.confidence >= policy.minimumConfidence }
            if !confident.isEmpty { pool = confident }
        }

        let limit = policy.limit > 0 ? min(policy.limit, pool.count) : pool.count
        guard limit > 0 else { return [] }
        let quota = Self.explorationQuota(limit: limit, rate: policy.explorationRate)
        guard quota > 0 else { return Array(pool.prefix(limit)) }

        var selected = Array(pool.prefix(limit))
        var exploratory = selected.filter(Self.isExploration).count
        guard exploratory < quota else { return selected }

        var outside = pool.dropFirst(limit).filter { Self.isExploration($0) }
        while exploratory < quota, !outside.isEmpty {
            let candidate = outside.removeFirst()
            guard let replacement = selected.lastIndex(where: { !Self.isExploration($0) }) else { break }
            selected[replacement] = ScoredCandidate(
                item: candidate.item,
                score: candidate.score,
                vector: candidate.vector,
                confidence: candidate.confidence,
                isExploration: true
            )
            exploratory += 1
        }
        return selected.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.id < rhs.item.id
        }
    }

    public static func explorationQuota(limit: Int, rate: Double) -> Int {
        guard limit > 0, rate.isFinite, rate > 0 else { return 0 }
        return min(limit, Int((min(rate, 1) * Double(limit)).rounded()))
    }

    public static func isExploration(_ candidate: ScoredCandidate) -> Bool {
        candidate.vector[.novelty] >= 0.5
            && candidate.vector[.play] <= 0
            && candidate.vector[.liked] == 0
    }
}
