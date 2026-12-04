import Foundation

/// Offline ranking metrics. All functions are pure and return 0 (or
/// nil-free neutral values) for inputs with no observable outcome; they
/// never extrapolate a metric from missing data.
public enum RecommendationMetricsSystem {
    /// Precision@k for a ranked list of relevance labels (1 = relevant).
    /// The standard denominator is `k`, so a list shorter than `k`
    /// counts its missing slots as irrelevant instead of inflating the
    /// metric.
    public static func precisionAtK(_ ranked: [Double], k: Int) -> Double {
        guard k > 0, !ranked.isEmpty else { return 0 }
        let slice = ranked.prefix(k)
        guard !slice.isEmpty else { return 0 }
        return slice.reduce(0, +) / Double(k)
    }

    /// Recall@k: relevant items found in the top k over all relevant
    /// items in the candidate set.
    public static func recallAtK(_ ranked: [Double], k: Int) -> Double {
        guard k > 0, !ranked.isEmpty else { return 0 }
        let totalRelevant = ranked.filter { $0 > 0 }.count
        guard totalRelevant > 0 else { return 0 }
        let found = ranked.prefix(k).filter { $0 > 0 }.count
        return Double(found) / Double(totalRelevant)
    }

    /// NDCG@k for graded relevance values.
    public static func ndcgAtK(_ ranked: [Double], k: Int) -> Double {
        guard k > 0, !ranked.isEmpty else { return 0 }
        func dcg(_ prefix: [Double]) -> Double {
            var sum = 0.0
            for (index, gain) in prefix.enumerated() {
                guard gain > 0 else { continue }
                sum += (pow(2, gain) - 1) / log2(Double(index) + 2)
            }
            return sum
        }
        let ideal = dcg(ranked.sorted(by: >).prefix(k).map { $0 })
        guard ideal > 0 else { return 0 }
        return dcg(Array(ranked.prefix(k))) / ideal
    }

    /// Mean reciprocal rank of the first relevant item.
    public static func meanReciprocalRank(_ ranked: [Double]) -> Double {
        guard let index = ranked.firstIndex(where: { $0 > 0 }) else { return 0 }
        return 1.0 / Double(index + 1)
    }

    /// Catalog coverage: distinct recommended ids over catalog size.
    public static func catalogCoverage(recommended: [String], catalogSize: Int) -> Double {
        guard catalogSize > 0 else { return 0 }
        return Double(Set(recommended).count) / Double(catalogSize)
    }

    /// Recommendation diversity: distinct artists over recommendations.
    public static func diversity(artistKeys: [String]) -> Double {
        let nonEmpty = artistKeys.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return 0 }
        return Double(Set(nonEmpty).count) / Double(nonEmpty.count)
    }

    /// Artist concentration (1 - diversity), for auditing repetition.
    public static func artistConcentration(artistKeys: [String]) -> Double {
        1 - diversity(artistKeys: artistKeys)
    }
}
