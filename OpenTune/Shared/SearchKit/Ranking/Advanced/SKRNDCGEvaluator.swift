import Foundation

/// NDCG@k for one ranked list against graded relevance labels.
///
/// Used by the offline evaluation harness and by the ranking regression check.
/// The implementation is by the book: gain `2^rel - 1`, discount `log2(i+1)`,
/// ideal list from the labels sorted descending.
enum SKRNDCGEvaluator {
    struct Result: Equatable, Sendable {
        var value: Double
        var dcg: Double
        var idealDCG: Double
    }

    /// `relevance` maps an id to a grade. Missing ids count as 0.
    static func evaluate(ranking: [String], relevance: [String: Double], k: Int) -> Result {
        let cut = min(max(k, 1), ranking.count)
        guard cut > 0 else { return Result(value: 0, dcg: 0, idealDCG: 0) }
        var dcg = 0.0
        for index in 0..<cut {
            let grade = relevance[ranking[index]] ?? 0
            dcg += gain(grade) / discount(index + 1)
        }
        let idealGrades = relevance.values.sorted(by: >).prefix(cut)
        var ideal = 0.0
        for (index, grade) in idealGrades.enumerated() {
            ideal += gain(grade) / discount(index + 1)
        }
        return Result(value: ideal > 0 ? dcg / ideal : 0, dcg: dcg, idealDCG: ideal)
    }

    static func discount(_ position: Int) -> Double {
        log2(Double(position) + 1)
    }

    static func gain(_ grade: Double) -> Double {
        pow(2, max(0, grade)) - 1
    }

    /// Binary relevance convenience: 1 for ids in `relevant`, 0 otherwise.
    static func evaluate(ranking: [String], relevant: Set<String>, k: Int) -> Result {
        var grades: [String: Double] = [:]
        for id in relevant { grades[id] = 1 }
        return evaluate(ranking: ranking, relevance: grades, k: k)
    }
}
