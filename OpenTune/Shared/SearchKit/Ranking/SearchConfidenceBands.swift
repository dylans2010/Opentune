import Foundation

/// Confidence bands over (tier, relevance) pairs.
///
/// The ranking engine emits a tier plus a continuous relevance; this
/// folds them into coarse bands so consumers (top-result gating, section
/// trimming, diagnostics) can reason about certainty without re-deriving
/// thresholds everywhere.
enum SearchTitleConfidence: Int, Sendable, Comparable {
    /// Identity-verified or title+artist lock.
    case definitive = 0
    /// Exact name or strong metadata coverage.
    case strong = 1
    /// Prefix/token or high-quality fuzzy match.
    case plausible = 2
    /// Low fuzzy, semantic-only or weak tail.
    case weak = 3

    static func < (lhs: SearchTitleConfidence, rhs: SearchTitleConfidence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    static func band(tier: SearchRelevanceTier, relevance: Double) -> SearchTitleConfidence {
        switch tier {
        case .verifiedEntity, .titleAndArtist:
            return .definitive
        case .exactName:
            return relevance >= 0.9 ? .definitive : .strong
        case .strongMetadata:
            return .strong
        case .prefixOrToken:
            return relevance >= 0.6 ? .strong : .plausible
        case .fuzzy:
            return relevance >= 0.8 ? .plausible : .weak
        case .semantic:
            return relevance >= 0.75 ? .plausible : .weak
        case .weak:
            return .weak
        }
    }

    static func band(for result: SearchRankedResult) -> SearchTitleConfidence {
        band(tier: result.tier, relevance: result.relevance)
    }

    /// Whether results in this band may be promoted to the top result.
    var allowsTopResult: Bool { self <= .strong }
}
