import Foundation

/// Cross-provider corroboration bonus.
///
/// An entity confirmed by two or more INDEPENDENT providers (e.g. library
/// + catalog, or catalog + musicBrainz) is much likelier real than a
/// single-source hit. On-device sources count as one authority — they all
/// describe the same local copy.
enum SearchProviderCorroborator {
    /// Local-source set: together they form a single authority.
    static let localSources: Set<SearchSourceID> = [.library, .downloads, .localIndex]

    /// Number of independent authorities confirming the candidate.
    static func authorities(_ candidate: SearchCandidate) -> Int {
        let hasLocal = !candidate.sources.intersection(localSources).isEmpty
        let remote = candidate.sources.subtracting(localSources).count
        return (hasLocal ? 1 : 0) + remote
    }

    /// Additive corroboration bonus in [0, 0.2].
    static func bonus(_ candidate: SearchCandidate) -> Double {
        let count = authorities(candidate)
        guard count > 1 else { return candidate.sources.count > 1 ? 0.05 : 0 }
        return min(0.2, 0.1 + 0.05 * Double(count - 2))
    }

    /// Applies the corroboration bonus to a ranked list's relevances.
    static func apply(to ranked: [SearchRankedResult]) -> [SearchRankedResult] {
        ranked.map { result in
            var result = result
            result.relevance = SearchRelevanceScorer.clamp(
                result.relevance + bonus(result.candidate)
            )
            return result
        }
    }
}
