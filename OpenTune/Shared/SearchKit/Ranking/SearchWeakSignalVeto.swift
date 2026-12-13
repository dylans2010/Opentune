import Foundation

/// Veto rules for results that only carry weak corroboration.
///
/// Weak/semantic tail entries with no personal signal, poor metadata
/// completeness and no provider corroboration are noise more often than
/// signal; this guard removes them before they leak into the sections.
enum SearchWeakSignalVeto {
    static let minimumRelevance = 0.15
    static let minimumSemanticRelevance = 0.5

    static func shouldKeep(_ result: SearchRankedResult) -> Bool {
        switch result.tier {
        case .weak:
            guard result.relevance >= minimumRelevance else { return false }
            return result.candidate.sources.count > 1
                || result.candidate.signals.isInLibrary
                || SearchRelevanceScorer.completeness(result.entity) >= 0.5
        case .semantic:
            return result.relevance >= minimumSemanticRelevance || result.candidate.signals.isInLibrary
        case .fuzzy:
            return result.relevance >= minimumRelevance || result.candidate.signals.isInLibrary
        default:
            return true
        }
    }

    static func filter(_ ranked: [SearchRankedResult]) -> (kept: [SearchRankedResult], dropped: Int) {
        var kept: [SearchRankedResult] = []
        kept.reserveCapacity(ranked.count)
        var dropped = 0
        for result in ranked {
            if shouldKeep(result) {
                kept.append(result)
            } else {
                dropped += 1
            }
        }
        return (kept, dropped)
    }
}
