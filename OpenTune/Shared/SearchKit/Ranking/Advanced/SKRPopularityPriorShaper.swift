import Foundation

/// Shapes a popularity prior before it joins the relevance score.
///
/// Raw play counts span many orders of magnitude, and adding them directly
/// makes the most popular item always win. The shaper compresses them
/// logarithmically, caps the influence and supports an explicit off switch for
/// searches that must not be steered by popularity (lyric lookups).
enum SKRPopularityPriorShaper {
    enum Compression: Sendable {
        case logarithmic
        case squareRoot
        case linear
    }

    /// `0...1` prior for a count, relative to `expectedPeak`.
    static func prior(
        count: Double,
        expectedPeak: Double = 1_000_000,
        compression: Compression = .logarithmic,
        weight: Double = 1
    ) -> Double {
        guard count > 0 else { return 0 }
        let peak = max(expectedPeak, 1)
        let normalised: Double
        switch compression {
        case .logarithmic:
            normalised = log1p(count) / log1p(peak)
        case .squareRoot:
            normalised = sqrt(count / peak)
        case .linear:
            normalised = count / peak
        }
        return min(1, max(0, normalised)) * min(max(weight, 0), 1)
    }

    /// Blends relevance and prior: `relevance + priorBoost · prior`.
    static func blend(relevance: Double, prior: Double, priorBoost: Double = 0.12) -> Double {
        min(1, max(0, relevance + prior * max(0, priorBoost)))
    }

    /// Compresses a whole count list to `0...1` using the observed maximum,
    /// which keeps small libraries meaningful.
    static func compress(_ counts: [Double], compression: Compression = .logarithmic) -> [Double] {
        guard let peak = counts.max(), peak > 0 else {
            return Array(repeating: 0, count: counts.count)
        }
        return counts.map { prior(count: $0, expectedPeak: peak, compression: compression) }
    }
}
