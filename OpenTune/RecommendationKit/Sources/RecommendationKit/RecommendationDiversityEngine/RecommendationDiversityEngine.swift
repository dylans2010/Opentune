import Foundation

/// Applies diversity constraints to the ranked list: artist, album and
/// genre repetition are penalised, and recently recommended tracks are
/// pushed down. It never forces diversity beyond the user's explicit
/// intent: a `.similar` request keeps its narrow selection.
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
    }

    public init() {}

    public func rerank(
        _ ranked: [RecommendationRankingEngine.Ranked],
        limit: Int,
        policy: RecommendationPolicy,
        weights: Weights = Weights(),
        recentlyRecommended: Set<String> = []
    ) -> [RecommendationRankingEngine.Ranked] {
        guard limit > 0, !ranked.isEmpty else { return [] }
        let strength = policy.diversityWeight
        guard strength > 0 else { return Array(ranked.prefix(limit)) }
        if policy.objective == .similar && policy.diversityWeight < 0.25 {
            return Array(ranked.prefix(limit))
        }

        var remaining = ranked
        var selected: [RecommendationRankingEngine.Ranked] = []
        var artistCounts: [String: Int] = [:]
        var albumCounts: [String: Int] = [:]
        var genreCounts: [String: Int] = [:]
        var seenTracks = Set<String>()

        while selected.count < limit, !remaining.isEmpty {
            var bestIndex = 0
            var bestScore = -Double.infinity
            for index in remaining.indices {
                let candidate = remaining[index]
                guard !seenTracks.contains(candidate.item.id) else { continue }
                var penalty = 0.0
                if !candidate.item.artistKey.isEmpty {
                    penalty += Double(artistCounts[candidate.item.artistKey, default: 0]) * weights.artist
                }
                if !candidate.item.albumKey.isEmpty {
                    penalty += Double(albumCounts[candidate.item.albumKey, default: 0]) * weights.album
                }
                if !candidate.item.genreKey.isEmpty {
                    penalty += Double(genreCounts[candidate.item.genreKey, default: 0]) * weights.genre
                }
                if recentlyRecommended.contains(candidate.item.id) {
                    penalty += weights.track
                }
                let adjusted = candidate.score - strength * penalty
                if adjusted > bestScore + 1e-12
                    || (abs(adjusted - bestScore) <= 1e-12 && candidate.item.id < remaining[bestIndex].item.id) {
                    bestScore = adjusted
                    bestIndex = index
                }
            }
            let chosen = remaining.remove(at: bestIndex)
            guard seenTracks.insert(chosen.item.id).inserted else { continue }
            selected.append(chosen)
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
