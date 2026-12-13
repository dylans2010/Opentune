import Foundation

/// Fully deterministic ordering cascade for ranked results.
///
/// `SearchRankingOrder.precedes` leaves equal-score results ordered by
/// title then id; this cascade adds metadata completeness and provider
/// rank ahead of the id fallback so richer/corroborated results win ties.
enum SearchTieBreakCascade {
    static func precedes(_ a: SearchRankedResult, _ b: SearchRankedResult) -> Bool {
        if a.tier != b.tier { return a.tier < b.tier }
        if a.relevance != b.relevance { return a.relevance > b.relevance }
        if a.boost != b.boost { return a.boost > b.boost }
        let completenessA = SearchRelevanceScorer.completeness(a.entity)
        let completenessB = SearchRelevanceScorer.completeness(b.entity)
        if completenessA != completenessB { return completenessA > completenessB }
        let rankA = a.candidate.providerRank ?? Int.max
        let rankB = b.candidate.providerRank ?? Int.max
        if rankA != rankB { return rankA < rankB }
        if a.entity.kind != b.entity.kind {
            return SearchRankingOrder.kindOrder(a.entity.kind) < SearchRankingOrder.kindOrder(b.entity.kind)
        }
        return a.id < b.id
    }

    static func sort(_ ranked: [SearchRankedResult]) -> [SearchRankedResult] {
        ranked.sorted(by: precedes)
    }
}
