import Foundation

/// Deterministic multi-key sorting for ranked candidates.
///
/// Equal scores are common (exact title matches, ties inside a tier). A stable
/// cascade keeps the same order on every run and on every device, which makes
/// the ordering testable. The final key is always the id, so a comparator can
/// never be inconsistent.
enum SKRTieBreakSorter {
    struct Candidate: Equatable, Sendable {
        var id: String
        var score: Double
        /// 0 = best. Used as the second key.
        var tier: Int = 0
        /// Higher wins. Third key.
        var popularity: Double = 0
        /// Higher (newer) wins. Fourth key.
        var freshness: Double = 0
        /// Higher wins. Fifth key.
        var affinity: Double = 0
    }

    enum Key: Sendable {
        case score, tier, popularity, freshness, affinity
    }

    static func sorted(_ candidates: [Candidate], keys: [Key] = [.score, .tier, .popularity, .freshness, .affinity]) -> [Candidate] {
        candidates.sorted { lhs, rhs in
            for key in keys {
                let comparison = compare(lhs, rhs, key: key)
                if comparison != 0 { return comparison > 0 }
            }
            return lhs.id < rhs.id
        }
    }

    /// `1` when lhs wins on this key, `-1` when rhs wins, `0` on a tie.
    static func compare(_ lhs: Candidate, _ rhs: Candidate, key: Key) -> Int {
        switch key {
        case .score:
            return sign(lhs.score - rhs.score)
        case .tier:
            // Lower tier index is better, so invert.
            return sign(Double(rhs.tier) - Double(lhs.tier))
        case .popularity:
            return sign(lhs.popularity - rhs.popularity)
        case .freshness:
            return sign(lhs.freshness - rhs.freshness)
        case .affinity:
            return sign(lhs.affinity - rhs.affinity)
        }
    }

    private static func sign(_ value: Double) -> Int {
        if value > 0 { return 1 }
        if value < 0 { return -1 }
        return 0
    }

    /// True when two orderings agree, used by tests and the stability guard.
    static func orderingMatches(_ lhs: [Candidate], _ rhs: [Candidate]) -> Bool {
        lhs.map(\.id) == rhs.map(\.id)
    }
}
