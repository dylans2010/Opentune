import Foundation

/// Applies diversity constraints to the ranked list: artist, album and
/// genre repetition are penalised, and recently recommended tracks are
/// pushed down. It never forces diversity beyond the user's explicit
/// intent: a `.similar` request keeps its narrow selection. A relevance
/// floor keeps a genuinely strong track from being displaced by mediocre
/// but diverse ones, and the same implementation produces both the order
/// and the adjusted score, so `Ranked.score` stays order-determining.
public struct RecommendationDiversityEngine: Sendable {
    public struct Weights: Sendable, Hashable {
        public var artist: Double
        public var album: Double
        public var genre: Double
        public var track: Double

        public init(artist: Double = 0.9, album: Double = 0.55, genre: Double = 0.35, track: Double = 1) {
            self.artist = artist
            self.album = album
            self.genre = genre
            self.track = track
        }

        public static let none = Weights(artist: 0, album: 0, genre: 0, track: 0)

        /// The weights used for a narrow (`.similar`) selection.
        public static let narrow = Weights(artist: 0.6, album: 0.4, genre: 0.2, track: 1)
    }

    /// The default strength of the diversity pass: a relevance floor of
    /// 25% of the strongest candidate score. It is a designed total, not
    /// a per-call tuning value.
    public static let defaultRelevanceFloor = 0.25

    /// The diversity strength below which a `.similar` policy is treated
    /// as intentionally narrow. It matches the narrow default policy
    /// strength, rather than an unrelated magic number.
    public static let narrowPolicyStrength = 0.2

    public init() {}

    private struct Picked {
        var ranked: RecommendationRankingEngine.Ranked
        var adjusted: Double
    }

    /// Reorders the ranked list. The returned items carry their original
    /// (pre-diversity) scores; use `rerankWithScores` when the final,
    /// order-determining score is needed.
    public func rerank(
        _ ranked: [RecommendationRankingEngine.Ranked],
        limit: Int,
        policy: RecommendationPolicy,
        weights: Weights = Weights(),
        recentlyRecommended: Set<String> = [],
        relevanceFloor: Double = RecommendationDiversityEngine.defaultRelevanceFloor
    ) -> [RecommendationRankingEngine.Ranked] {
        selection(
            ranked,
            limit: limit,
            policy: policy,
            weights: weights,
            recentlyRecommended: recentlyRecommended,
            relevanceFloor: relevanceFloor
        ).map(\.ranked)
    }

    /// Reorders the ranked list and returns the adjusted, order-determining
    /// score for every result: the score after the single diversity pass,
    /// bounded below by the relevance floor.
    public func rerankWithScores(
        _ ranked: [RecommendationRankingEngine.Ranked],
        limit: Int,
        policy: RecommendationPolicy,
        weights: Weights = Weights(),
        recentlyRecommended: Set<String> = [],
        sequentialAlbumKeys: Set<String> = [],
        relevanceFloor: Double = RecommendationDiversityEngine.defaultRelevanceFloor
    ) -> [RecommendationRankingEngine.Ranked] {
        selection(
            ranked,
            limit: limit,
            policy: policy,
            weights: weights,
            recentlyRecommended: recentlyRecommended,
            sequentialAlbumKeys: sequentialAlbumKeys,
            relevanceFloor: relevanceFloor
        ).map { picked in
            RecommendationRankingEngine.Ranked(
                item: picked.ranked.item,
                score: picked.adjusted,
                vector: picked.ranked.vector
            )
        }
    }

    private func selection(
        _ ranked: [RecommendationRankingEngine.Ranked],
        limit: Int,
        policy: RecommendationPolicy,
        weights: Weights,
        recentlyRecommended: Set<String>,
        sequentialAlbumKeys: Set<String> = [],
        relevanceFloor: Double
    ) -> [Picked] {
        guard limit > 0, !ranked.isEmpty else { return [] }
        let strength = AffinityMath.clamp(policy.diversityWeight, 0, 1)
        if strength == 0 {
            return ranked.prefix(limit).map { Picked(ranked: $0, adjusted: $0.score) }
        }
        if policy.objective == .similar && strength <= Self.narrowPolicyStrength {
            return ranked.prefix(limit).map { Picked(ranked: $0, adjusted: $0.score) }
        }

        let bestBase = ranked.reduce(-Double.infinity) { max($0, $1.score) }
        let floor = AffinityMath.clamp(relevanceFloor, 0, 1) * max(bestBase, 0)
        var used = [Bool](repeating: false, count: ranked.count)
        var seenTracks = Set<String>()
        var artistCounts: [String: Int] = [:]
        var albumCounts: [String: Int] = [:]
        var genreCounts: [String: Int] = [:]
        var selected: [Picked] = []
        selected.reserveCapacity(min(limit, ranked.count))

        while selected.count < limit, selected.count < ranked.count {
            var bestIndex: Int?
            var bestID: String?
            var bestAdjusted = -Double.infinity
            for index in ranked.indices where !used[index] {
                let candidate = ranked[index]
                guard !seenTracks.contains(candidate.item.id) else { continue }
                var penalty = 0.0
                if !candidate.item.artistKey.isEmpty {
                    penalty += Double(artistCounts[candidate.item.artistKey, default: 0]) * weights.artist
                }
                if !candidate.item.albumKey.isEmpty,
                   !sequentialAlbumKeys.contains(candidate.item.albumKey) {
                    // A learned album run keeps its tracks adjacent (the
                    // user demonstrably plays that album in order).
                    penalty += Double(albumCounts[candidate.item.albumKey, default: 0]) * weights.album
                }
                if !candidate.item.genreKey.isEmpty {
                    penalty += Double(genreCounts[candidate.item.genreKey, default: 0]) * weights.genre
                }
                if recentlyRecommended.contains(candidate.item.id) {
                    penalty += weights.track
                }
                let room = max(0, candidate.score - floor)
                let applied = min(strength * penalty, room)
                let adjusted = candidate.score - applied
                let better: Bool
                if adjusted > bestAdjusted + 1e-12 {
                    better = true
                } else if abs(adjusted - bestAdjusted) <= 1e-12 {
                    better = bestID.map { candidate.item.id < $0 } ?? true
                } else {
                    better = false
                }
                if better {
                    bestAdjusted = adjusted
                    bestIndex = index
                    bestID = candidate.item.id
                }
            }
            guard let chosenIndex = bestIndex else { break }
            used[chosenIndex] = true
            let chosen = ranked[chosenIndex]
            _ = seenTracks.insert(chosen.item.id)
            selected.append(Picked(ranked: chosen, adjusted: bestAdjusted))
            if !chosen.item.artistKey.isEmpty {
                artistCounts[chosen.item.artistKey, default: 0] += 1
            }
            if !chosen.item.albumKey.isEmpty {
                albumCounts[chosen.item.albumKey, default: 0] += 1
            }
            if !chosen.item.genreKey.isEmpty {
                genreCounts[chosen.item.genreKey, default: 0] += 1
            }
        }
        return selected
    }
}
