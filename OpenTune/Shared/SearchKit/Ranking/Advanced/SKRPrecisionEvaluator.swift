import Foundation

/// Precision@k and recall@k for a ranking.
///
/// The pair is reported together: precision without recall hides a ranker that
/// returns two perfect hits, and recall without precision hides a ranker that
/// returns everything. The type also offers the F1 shortcut.
enum SKRPrecisionEvaluator {
    struct Result: Equatable, Sendable {
        var precision: Double
        var recall: Double
        var hits: Int
        var k: Int

        var f1: Double {
            guard precision + recall > 0 else { return 0 }
            return 2 * precision * recall / (precision + recall)
        }
    }

    static func evaluate(ranking: [String], relevant: Set<String>, k: Int) -> Result {
        guard k > 0, !ranking.isEmpty else {
            return Result(precision: 0, recall: 0, hits: 0, k: max(0, k))
        }
        let cut = min(k, ranking.count)
        let hits = ranking.prefix(cut).filter { relevant.contains($0) }.count
        let precision = Double(hits) / Double(cut)
        let recall = relevant.isEmpty ? 0 : Double(hits) / Double(relevant.count)
        return Result(precision: precision, recall: recall, hits: hits, k: k)
    }

    /// Average precision: mean of precision at every relevant hit position.
    static func averagePrecision(ranking: [String], relevant: Set<String>) -> Double {
        guard !relevant.isEmpty else { return 0 }
        var hits = 0
        var total = 0.0
        for (index, id) in ranking.enumerated() where relevant.contains(id) {
            hits += 1
            total += Double(hits) / Double(index + 1)
        }
        return hits > 0 ? total / Double(relevant.count) : 0
    }

    /// Mean average precision across sampled queries.
    static func meanAveragePrecision(_ rankings: [[String]], relevant: [Set<String>]) -> Double {
        var total = 0.0
        var count = 0
        for (index, ranking) in rankings.enumerated() {
            guard index < relevant.count, !relevant[index].isEmpty else { continue }
            total += averagePrecision(ranking: ranking, relevant: relevant[index])
            count += 1
        }
        return count > 0 ? total / Double(count) : 0
    }
}
