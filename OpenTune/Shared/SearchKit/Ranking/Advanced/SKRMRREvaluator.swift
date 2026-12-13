import Foundation

/// Mean reciprocal rank of a ranking against a set of relevant ids.
///
/// MRR answers "how high was the first right answer". It is the right metric
/// for the Top Result decision, where one hit is enough, and it is cheap to
/// compute for every query in the evaluation sample.
enum SKRMRREvaluator {
    /// `1 / rank` of the first relevant hit, `0` when none is found.
    static func reciprocalRank(ranking: [String], relevant: Set<String>) -> Double {
        for (index, id) in ranking.enumerated() where relevant.contains(id) {
            return 1 / Double(index + 1)
        }
        return 0
    }

    /// Mean over many queries. Queries with no relevant ids are skipped, so a
    /// lazy label set cannot drag the mean to zero.
    static func mean(_ rankings: [[String]], relevant: [Set<String>]) -> Double {
        var total = 0.0
        var count = 0
        for (index, ranking) in rankings.enumerated() {
            guard index < relevant.count, !relevant[index].isEmpty else { continue }
            total += reciprocalRank(ranking: ranking, relevant: relevant[index])
            count += 1
        }
        return count > 0 ? total / Double(count) : 0
    }

    /// The rank of the first hit, 1-based; `nil` when nothing matched.
    static func firstHitRank(ranking: [String], relevant: Set<String>) -> Int? {
        ranking.firstIndex { relevant.contains($0) }.map { $0 + 1 }
    }

    /// Fraction of queries whose first hit landed in the top `k`.
    static func topKHitRate(_ rankings: [[String]], relevant: [Set<String>], k: Int) -> Double {
        var hits = 0
        var count = 0
        for (index, ranking) in rankings.enumerated() {
            guard index < relevant.count, !relevant[index].isEmpty else { continue }
            count += 1
            if let rank = firstHitRank(ranking: ranking, relevant: relevant[index]), rank <= k {
                hits += 1
            }
        }
        return count > 0 ? Double(hits) / Double(count) : 0
    }
}
