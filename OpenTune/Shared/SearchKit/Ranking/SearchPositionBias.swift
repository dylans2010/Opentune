import Foundation

/// Position-bias correction for provider ranks.
///
/// Provider result lists carry a strong positional prior (users pick the
/// first rows). Treating raw provider rank as an unbiased signal
/// over-trusts head rows; this converts rank into a debiased propensity
/// following the standard inverse-position examination model.
enum SearchPositionBias {
    /// Examination probability of row `rank` (0-based) under the
    /// inverse-log click model: rank 0 → 1, rank 3 → 0.5, rank 7 → ~0.33.
    static func examination(rank: Int) -> Double {
        1.0 / (1.0 + log2(Double(max(rank, 0)) + 1))
    }

    /// Debiased provider signal in [0, 1]. A mid-list provider hit is
    /// stronger evidence than linear rank models assume.
    static func debiased(_ candidate: SearchCandidate) -> Double {
        if candidate.providerMarkedTop { return 1.0 }
        guard let rank = candidate.providerRank else { return 0 }
        return examination(rank: rank)
    }

    /// Correction factor between the linear model
    /// (`SearchRankingOrder.providerSignal`) and the examination model;
    /// useful to rescale existing scores without re-deriving them.
    static func lift(_ candidate: SearchCandidate) -> Double {
        let linear = SearchRankingOrder.providerSignal(candidate)
        guard linear > 0 else { return 1 }
        return min(1.5, examination(rank: candidate.providerRank ?? 0) / linear)
    }
}
