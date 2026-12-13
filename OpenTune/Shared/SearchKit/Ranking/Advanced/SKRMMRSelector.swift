import Foundation

/// Maximal marginal relevance selection.
///
/// Picks results that are relevant but not near-duplicates of each other.
/// `similarity` is supplied by the caller (token overlap, same artist, same
/// album), so this type stays pure and testable.
enum SKRMMRSelector {
    struct Item: Equatable, Sendable {
        var id: String
        var relevance: Double
    }

    /// `lambda` 1 = pure relevance, 0 = pure diversity.
    static func select(
        _ items: [Item],
        limit: Int,
        lambda: Double = 0.7,
        similarity: (String, String) -> Double
    ) -> [Item] {
        guard limit > 0, !items.isEmpty else { return [] }
        let pool = items.sorted { lhs, rhs in
            if lhs.relevance != rhs.relevance { return lhs.relevance > rhs.relevance }
            return lhs.id < rhs.id
        }
        let clamped = min(max(lambda, 0), 1)
        var chosen: [Item] = []
        var remaining = pool
        while chosen.count < limit, !remaining.isEmpty {
            var bestIndex = 0
            var bestScore = -Double.infinity
            for (index, candidate) in remaining.enumerated() {
                let redundancy = chosen.map { similarity(candidate.id, $0.id) }.max() ?? 0
                let score = clamped * candidate.relevance - (1 - clamped) * redundancy
                if score > bestScore {
                    bestScore = score
                    bestIndex = index
                }
            }
            chosen.append(remaining.remove(at: bestIndex))
        }
        return chosen
    }

    /// Jaccard overlap of two token sets — a ready-made similarity function.
    static func tokenSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let left = Set(lhs.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let right = Set(rhs.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        guard !left.isEmpty || !right.isEmpty else { return 0 }
        let union = left.union(right).count
        guard union > 0 else { return 0 }
        return Double(left.intersection(right).count) / Double(union)
    }
}
