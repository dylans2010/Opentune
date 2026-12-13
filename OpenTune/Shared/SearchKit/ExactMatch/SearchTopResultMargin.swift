import Foundation

/// Confidence margin between the top-1 and top-2 ranked results.
///
/// A top result should only be presented when it clearly beats the
/// runner-up; this computes a tier-aware margin for that gate.
enum SearchTopResultMargin {
    /// Effective score: tier dominates (one tier step ≈ 1.0 of score),
    /// relevance refines within the tier.
    static func effective(_ result: SearchRankedResult) -> Double {
        Double(SearchRelevanceTier.allCases.count - result.tier.rawValue) + result.relevance
    }

    /// Gap in effective score between the first and second results.
    static func margin(_ ranked: [SearchRankedResult]) -> Double {
        guard ranked.count > 1 else { return ranked.isEmpty ? 0 : 1 }
        return effective(ranked[0]) - effective(ranked[1])
    }

    /// The top result is confident when it leads by a clear margin, or
    /// when it is the sole result at a top-eligible tier.
    static func isConfident(_ ranked: [SearchRankedResult], threshold: Double = 0.15) -> Bool {
        guard let first = ranked.first else { return false }
        let sameTierCount = ranked.filter { $0.tier == first.tier }.count
        if sameTierCount == 1 { return first.tier <= .exactName }
        return margin(ranked) >= threshold
    }
}
