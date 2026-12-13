import Foundation

/// Per-candidate score explainability record.
///
/// Diagnostics can record WHY a result ranked where it did: each named
/// contribution mirrors one term of the effective order score plus the
/// auxiliary signals the engine consulted.
struct SearchScoreExplanation: Sendable {
    var entityID: String
    var tier: SearchRelevanceTier
    var relevance: Double
    var boost: Double
    var contributions: [(feature: String, value: Double)]

    /// Sum of all recorded feature contributions.
    var total: Double { contributions.reduce(0) { $0 + $1.value } }
}

enum SearchScoreExplainer {
    /// Decomposes a ranked result into named feature contributions
    /// matching `SearchRankingOrder.score`'s weights plus auxiliaries.
    static func explain(_ result: SearchRankedResult) -> SearchScoreExplanation {
        var contributions: [(feature: String, value: Double)] = []
        contributions.append((
            "tier", Double(SearchRelevanceTier.allCases.count - result.tier.rawValue)
        ))
        contributions.append((
            "relevance", min(1, max(0, result.relevance)) * SearchRankingOrder.relevanceWeight
        ))
        contributions.append((
            "boost", min(1, max(0, result.boost)) * SearchRankingOrder.boostWeight
        ))
        contributions.append((
            "provider", SearchRankingOrder.providerSignal(result.candidate) * SearchRankingOrder.providerWeight
        ))
        contributions.append((
            "popularityPrior", SearchPopularityPrior.prior(signals: result.candidate.signals)
        ))
        contributions.append((
            "corroboration", min(1, Double(result.candidate.sources.count) / 3)
        ))
        contributions.append((
            "completeness", SearchRelevanceScorer.completeness(result.entity)
        ))
        return SearchScoreExplanation(
            entityID: result.id, tier: result.tier, relevance: result.relevance,
            boost: result.boost, contributions: contributions
        )
    }

    /// Explains every result of a ranked list.
    static func explain(_ ranked: [SearchRankedResult]) -> [SearchScoreExplanation] {
        ranked.map(explain)
    }
}
