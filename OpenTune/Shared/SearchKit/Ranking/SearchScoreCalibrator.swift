import Foundation

/// Calibrates the heterogeneous scores providers attach to a candidate
/// onto a common [0, 1] scale, then fuses them into one score.
///
/// Provider ranks are positional (rank 0 ≈ best), while lyrics/semantic
/// scores are already relative qualities; each source gets its own
/// normalization before fusion.
enum SearchScoreCalibrator {
    /// Rank horizon: rank 0 → 1.0, rank >= horizon → ~0.
    static let rankHorizon = 25.0

    static func calibratedRank(_ rank: Int?) -> Double {
        guard let rank else { return 0 }
        return max(0, 1 - Double(max(rank, 0)) / rankHorizon)
    }

    /// Normalized score each single source would have assigned.
    static func sourceScore(_ source: SearchSourceID, candidate: SearchCandidate) -> Double {
        switch source {
        case .library, .downloads:
            return 1.0
        case .localIndex:
            return 0.8
        case .catalog:
            return candidate.providerMarkedTop ? 1.0 : calibratedRank(candidate.providerRank) * 0.9
        case .radio:
            return 0.6
        case .lyrics:
            return SearchRelevanceScorer.clamp(candidate.lyricMatchQuality ?? 0.4)
        case .semantic:
            return SearchRelevanceScorer.clamp(candidate.semanticScore ?? 0.4)
        case .musicBrainz:
            return 0.5
        }
    }

    /// Fused calibrated score: best source score blended with the mean,
    /// so corroboration by a second provider lifts but never saturates.
    static func calibrated(_ candidate: SearchCandidate) -> Double {
        guard !candidate.sources.isEmpty else { return 0 }
        var best = 0.0
        var sum = 0.0
        for source in candidate.sources {
            let score = sourceScore(source, candidate: candidate)
            best = max(best, score)
            sum += score
        }
        let mean = sum / Double(candidate.sources.count)
        return min(1, 0.7 * best + 0.3 * mean)
    }
}
