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

/// One scored candidate, with the confidence value that decided whether it
/// survived `minimumConfidence` and the exploration flag that says whether
/// the selected set reserved a slot for it.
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

/// Turns a candidate, the learned profile and the request context into
/// the feature vector the ranking kernel consumes. It computes features
/// only; scoring uses the trainable model, and nothing here invents a
/// preference that was not observed.
///
/// Training features never depend on a ranking-time policy knob: a skip is
/// penalised once (through `.skip`), explicit negative evidence once
/// (through `.negative`), and `diversityWeight` is not multiplied into
/// any feature, so the same (item, outcome) pair trains the same vector
/// under every policy.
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

        // Novelty comes from observed signals (relationship distance of
        // unplayed material), never from a fixed constant keyed on the
        // library state.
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

        if policy.avoidRecentlyRecommended {
            vector[.recency] = AffinityMath.clamp(vector[.recency] - repetitionPenalty * 0.6, 0, 1)
        }
        if !policy.allowUnfamiliar && playCount == 0 && !item.isLiked {
            vector[.novelty] = 0
        }
        return vector
    }

    /// Scores one vector with the model. The trained score is the only
    /// per-item score: policy thresholding and the exploration quota
    /// operate on the whole candidate list in `scored(_:model:policy:)`,
    /// because they cannot be expressed by one candidate on its own.
    public func score(
        _ vector: RecommendationFeatureVector,
        model: PersonalizationModel,
        policy: RecommendationPolicy
    ) -> Double {
        let base = model.usable().score(vector)
        return base.isFinite ? base : 0
    }

    /// Applies the request policy to a whole candidate set: it drops
    /// candidates below `minimumConfidence` when confident alternatives
    /// remain (never returning an empty set from thresholding alone) and
    /// reserves `explorationRate` of the selected slots for the
    /// best-scoring unfamiliar candidates. Selection is deterministic and
    /// never invents a preference: exploratory slots are filled only from
    /// candidates the catalog actually returned.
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

    /// The number of selected slots reserved for unfamiliar material, or
    /// zero when exploration is disabled. A non-zero rate without any
    /// unfamiliar candidate simply yields fewer exploratory slots.
    public static func explorationQuota(limit: Int, rate: Double) -> Int {
        guard limit > 0, rate.isFinite, rate > 0 else { return 0 }
        return min(limit, Int((min(rate, 1) * Double(limit)).rounded()))
    }

    /// Whether a candidate is unfamiliar material: no observed play in the
    /// profile and no explicit like. It is a data question, not a policy
    /// knob.
    public static func isExploration(_ candidate: ScoredCandidate) -> Bool {
        candidate.vector[.novelty] >= 0.5
            && candidate.vector[.play] <= 0
            && candidate.vector[.liked] == 0
    }
}
