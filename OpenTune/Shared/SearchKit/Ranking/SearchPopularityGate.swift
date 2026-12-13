import Foundation

/// Popularity buckets (head / torso / tail) with tier gating.
///
/// Head candidates (liked/frequently played) may surface on any tier;
/// torso need an ordinary match; tail candidates (unknown to the user,
/// deep provider rank) must clear a higher textual bar to be shown.
struct SearchPopularityGate: Sendable {
    enum Bucket: Int, Sendable {
        case head = 0
        case torso = 1
        case tail = 2
    }

    static func bucket(_ candidate: SearchCandidate) -> Bucket {
        if candidate.signals.playCount >= 10 || candidate.signals.isLiked {
            return .head
        }
        if candidate.signals.isInLibrary || candidate.signals.playCount > 0 {
            return .torso
        }
        if candidate.providerMarkedTop || (candidate.providerRank ?? 99) < 10 {
            return .torso
        }
        return .tail
    }

    /// Whether a result's evidence clears its bucket's bar.
    static func allows(_ result: SearchRankedResult) -> Bool {
        switch bucket(result.candidate) {
        case .head:
            return true
        case .torso:
            return result.tier <= .fuzzy || result.relevance >= 0.4
        case .tail:
            return result.tier <= .strongMetadata
        }
    }

    /// Filters a ranked list through the bucket gates.
    static func filter(_ ranked: [SearchRankedResult]) -> [SearchRankedResult] {
        ranked.filter(allows)
    }
}
