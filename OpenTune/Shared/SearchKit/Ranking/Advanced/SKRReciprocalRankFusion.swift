import Foundation

/// Reciprocal rank fusion (RRF) of several ranked lists.
///
/// Each provider returns its own order. RRF blends them without trusting any
/// provider's raw score scale: an item scores `sum(1 / (k + rank))` across the
/// lists that contain it. `k` damps the influence of the top positions
/// (60 is the conventional value).
enum SKRReciprocalRankFusion {
    struct Contribution: Equatable, Sendable {
        var id: String
        var rank: Int
        var weight: Double
    }

    struct Blended: Equatable, Sendable {
        var id: String
        var score: Double
        var contributions: [Contribution]
    }

    /// `lists` holds ordered id arrays. `weights` must match `lists` in count;
    /// a list with no weight is treated as weight 1.
    static func fuse(_ lists: [[String]], k: Double = 60, weights: [Double] = []) -> [Blended] {
        var totals: [String: Double] = [:]
        var parts: [String: [Contribution]] = [:]
        for (listIndex, list) in lists.enumerated() {
            let weight = listIndex < weights.count ? weights[listIndex] : 1
            guard weight > 0 else { continue }
            for (position, id) in list.enumerated() {
                let rank = position + 1
                let value = weight / (k + Double(rank))
                totals[id, default: 0] += value
                parts[id, default: []].append(Contribution(id: id, rank: rank, weight: weight))
            }
        }
        return totals
            .map { Blended(id: $0.key, score: $0.value, contributions: parts[$0.key] ?? []) }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.id < rhs.id
            }
    }

    /// Best rank an id reached in any single list — useful for explaining why
    /// an item won fusion even when it appears in only one provider.
    static func bestRank(of id: String, in blended: [Blended]) -> Int? {
        blended.first { $0.id == id }?.contributions.map(\.rank).min()
    }
}
