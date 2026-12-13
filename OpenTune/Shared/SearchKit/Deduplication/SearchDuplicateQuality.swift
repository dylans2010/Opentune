import Foundation

/// Candidate-level quality for choosing a dup-group representative.
///
/// Where `SearchBestVariant` scores the entity's metadata alone, this
/// scores the whole candidate: metadata completeness + provider
/// corroboration + personal signals, so the surviving representative
/// keeps the richest merged state.
enum SearchDuplicateQuality {
    static func quality(_ candidate: SearchCandidate) -> Double {
        var score = 0.4 * SearchRelevanceScorer.completeness(candidate.entity)
        score += 0.2 * min(1, Double(candidate.sources.count) / 3)
        score += 0.2 * SearchPopularityPrior.prior(signals: candidate.signals)
        if candidate.providerMarkedTop { score += 0.1 }
        if candidate.lyricSnippet != nil { score += 0.05 }
        if candidate.semanticScore != nil { score += 0.05 }
        return min(1, score)
    }

    /// The candidate that should represent a dup pair.
    static func representative(_ a: SearchCandidate, _ b: SearchCandidate) -> SearchCandidate {
        quality(a) >= quality(b) ? a : b
    }

    /// The representative of a whole dup group (order-preserving winner).
    static func representative(_ candidates: [SearchCandidate]) -> SearchCandidate? {
        candidates.reduce(nil) { best, candidate in
            guard let best else { return candidate }
            return representative(best, candidate)
        }
    }
}
