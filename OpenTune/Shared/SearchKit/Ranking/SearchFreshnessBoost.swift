import Foundation

/// Freshness boost for newly released albums.
///
/// An album released within `freshnessWindow` years of `currentYear`
/// gets a small additive lift that decays linearly with age — a new
/// release matching the query should surface above equally-scored
/// catalogue results.
enum SearchFreshnessBoost {
    /// Release-age window (in years) that still counts as fresh.
    static let freshnessWindow = 3

    /// Additive lift in [0, 0.15]; 0 outside the window or for non-albums.
    static func boost(entity: SearchEntity, currentYear: Int) -> Double {
        guard entity.kind == .album, let year = entity.releaseYear else { return 0 }
        let age = currentYear - year
        guard age >= 0, age <= freshnessWindow else { return 0 }
        return 0.15 * (1 - Double(age) / Double(freshnessWindow + 1))
    }

    /// Applies the freshness lift to a ranked list.
    static func apply(to ranked: [SearchRankedResult], currentYear: Int) -> [SearchRankedResult] {
        ranked.map { result in
            var result = result
            result.relevance = SearchRelevanceScorer.clamp(
                result.relevance + boost(entity: result.entity, currentYear: currentYear)
            )
            return result
        }
    }
}
