import Foundation

/// Min-max normalisation of an arbitrary score list into `0...1`.
///
/// Ranking tiers compare raw provider scores that live on different scales.
/// Normalising first keeps a personal boost from drowning a weak local hit
/// and keeps a strong catalogue hit from swamping everything else. A flat
/// list (all scores equal) maps to a constant `fallback` so callers never see
/// a division by zero or a meaningless spread.
enum SKRScoreNormalizer {
    struct Result: Equatable, Sendable {
        var values: [Double]
        var minimum: Double
        var maximum: Double
        var spread: Double
    }

    /// Normalises in place order; IDs are not touched by this type.
    static func normalise(_ scores: [Double], fallback: Double = 0.5) -> Result {
        guard let minimum = scores.min(), let maximum = scores.max() else {
            return Result(values: [], minimum: 0, maximum: 0, spread: 0)
        }
        let spread = maximum - minimum
        guard spread > 0 else {
            return Result(
                values: Array(repeating: fallback, count: scores.count),
                minimum: minimum,
                maximum: maximum,
                spread: 0
            )
        }
        return Result(
            values: scores.map { ($0 - minimum) / spread },
            minimum: minimum,
            maximum: maximum,
            spread: spread
        )
    }

    /// Robust variant that clamps outliers before normalising, so one runaway
    /// provider score cannot flatten every other candidate to nearly zero.
    static func robustNormalise(_ scores: [Double], outlierFraction: Double = 0.05) -> Result {
        guard !scores.isEmpty else { return normalise(scores) }
        let sorted = scores.sorted()
        let cut = max(0, Int(Double(sorted.count) * min(max(outlierFraction, 0), 0.4)))
        let low = sorted[cut]
        let high = sorted[sorted.count - 1 - cut]
        let clamped = scores.map { min(max($0, low), high) }
        return normalise(clamped)
    }
}
