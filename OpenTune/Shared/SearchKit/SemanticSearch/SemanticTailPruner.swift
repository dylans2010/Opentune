import Foundation

/// Adaptive pruning of semantic-only tail candidates.
///
/// Semantic matches arrive with heterogeneous scores and a long noisy
/// tail; this pruner keeps only semantic-sourced candidates within a
/// fraction of the list's top semantic score (with a hard floor), leaving
/// non-semantic candidates untouched.
enum SemanticTailPruner {
    /// Keep candidates scoring at least this fraction of the top score.
    static let minimumFraction = 0.55
    /// Absolute floor below which no semantic candidate survives.
    static let hardFloor = 0.3

    static func prune(_ candidates: [SearchCandidate]) -> [SearchCandidate] {
        let topScore = candidates.compactMap(\.semanticScore).max() ?? 0
        guard topScore > 0 else { return candidates }
        let threshold = max(hardFloor, topScore * minimumFraction)
        return candidates.filter { candidate in
            guard candidate.sources.contains(.semantic) else { return true }
            return (candidate.semanticScore ?? 0) >= threshold
        }
    }
}
