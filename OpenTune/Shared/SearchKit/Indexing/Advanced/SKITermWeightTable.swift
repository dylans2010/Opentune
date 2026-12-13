import Foundation

/// Per-term weights for one query. Long, rare and quoted terms weigh more than
/// filler words, and the table is normalized so scores stay comparable across
/// queries of different length.
struct SKITermWeightTable: Sendable {
    private(set) var weights: [String: Double] = [:]

    init() {}

    init(terms: [String], documentFrequencies: [String: Int] = [:], documentCount: Int = 0) {
        for term in terms {
            let key = term.lowercased()
            guard !key.isEmpty else { continue }
            var weight = 1.0
            if key.count >= 8 { weight += 0.4 }
            if key.contains(" ") { weight += 0.6 }
            if documentCount > 0, let frequency = documentFrequencies[key], frequency > 0 {
                weight += log(Double(documentCount) / Double(frequency)) * 0.25
            }
            weights[key] = max(weights[key] ?? 0, weight)
        }
    }

    func weight(for term: String) -> Double {
        weights[term.lowercased()] ?? 0
    }

    /// Sum of the weights — the denominator for a normalized score.
    var total: Double { weights.values.reduce(0, +) }

    /// Score in 0...1 for the terms a candidate matched.
    func normalizedScore(matched: [String]) -> Double {
        guard total > 0 else { return 0 }
        let matchedWeight = matched.reduce(0) { $0 + weight(for: $1) }
        return min(1, matchedWeight / total)
    }

    /// Terms that carry the most weight, in order.
    func dominantTerms(limit: Int = 3) -> [String] {
        weights.sorted { $0.value > $1.value }.prefix(limit).map(\.key)
    }
}
