import Foundation

/// Blends personal popularity signals into a single prior in [0, 1].
///
/// Play count saturates logarithmically (~100 plays ≈ full), while like /
/// download / library-membership flags add flat evidence. The prior only
/// ever lifts a candidate: blending adds `weight * prior` of the remaining
/// relevance headroom.
enum SearchPopularityPrior {
    /// log10 divisor at which the play-count term saturates (10^2 ≈ 100 plays).
    static let playCountSaturation = 2.0

    static func prior(signals: SearchPersonalSignals) -> Double {
        var score = 0.0
        if signals.playCount > 0 {
            score += 0.45 * min(1, log10(Double(signals.playCount) + 1) / playCountSaturation)
        }
        if signals.isLiked { score += 0.25 }
        if signals.isDownloaded { score += 0.15 }
        if signals.isInLibrary { score += 0.1 }
        score += 0.05 * min(1, Double(signals.historySelections) / 5)
        return min(1, score)
    }

    /// Multiplicative blend of a textual relevance with the popularity
    /// prior. The prior fills relevance headroom only.
    static func blend(relevance: Double, signals: SearchPersonalSignals, weight: Double = 0.3) -> Double {
        relevance + (1 - relevance) * weight * prior(signals: signals)
    }

    /// Applies the blend to a ranked list in place order.
    static func blend(into ranked: [SearchRankedResult], weight: Double = 0.3) -> [SearchRankedResult] {
        ranked.map { result in
            var result = result
            result.relevance = SearchRelevanceScorer.clamp(
                blend(relevance: result.relevance, signals: result.candidate.signals, weight: weight)
            )
            return result
        }
    }
}
