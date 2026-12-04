import Foundation

/// Pure, deterministic affinity arithmetic. Every value used by the
/// learning systems goes through these functions so clamping, decay and
/// confidence stay consistent and invalid numbers never enter a profile.
public enum AffinityMath {
    public static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        guard value.isFinite else { return lower }
        return min(max(value, lower), upper)
    }

    /// Exponential decay of a learned value with a true half-life: after
    /// `halfLife` seconds the value is exactly halved, and it halves again
    /// every further half-life. A larger half-life keeps preferences
    /// longer. A future timestamp decays nothing.
    public static func decay(
        _ value: Double,
        from lastUpdated: Date,
        to now: Date,
        halfLife: TimeInterval
    ) -> Double {
        guard value.isFinite, halfLife > 0 else { return 0 }
        let elapsed = now.timeIntervalSince(lastUpdated)
        guard elapsed > 0 else { return value }
        return value * pow(0.5, elapsed / halfLife)
    }

    /// Observation count → confidence in [0, 1). Asymptotic: a handful
    /// of observations never produce full confidence.
    public static func confidence(observations: Double, mass: Double = 6) -> Double {
        guard observations.isFinite, observations > 0, mass > 0 else { return 0 }
        return 1 - exp(-observations / mass)
    }

    /// Weighted exponential moving average. The update `rate` *decreases*
    /// as confidence grows: the first few observations move a value
    /// quickly, while a well-established value (many observations) moves
    /// only a small step, so one session cannot overwrite long-held taste.
    public static func blend(
        current: Double,
        target: Double,
        confidence: Double,
        baseRate: Double = 0.25
    ) -> Double {
        let safeTarget = target.isFinite ? min(max(target, -1), 1) : 0
        let safeCurrent = current.isFinite ? min(max(current, -1), 1) : 0
        let safeBase = baseRate.isFinite ? clamp(baseRate, 0, 1) : 0.25
        let rate = safeBase * (1 - clamp(confidence, 0, 1))
        return clamp(safeCurrent + rate * (safeTarget - safeCurrent), -1, 1)
    }

    /// Weighted mean of labelled values, ignoring non-finite inputs.
    public static func weightedMean(_ pairs: [(value: Double, weight: Double)]) -> Double? {
        var sum = 0.0
        var weight = 0.0
        for pair in pairs where pair.value.isFinite && pair.weight.isFinite && pair.weight > 0 {
            sum += pair.value * pair.weight
            weight += pair.weight
        }
        guard weight > 0 else { return nil }
        return sum / weight
    }

    /// Log-scaled play count in [0, 1).
    public static func playScore(_ plays: Int) -> Double {
        guard plays > 0 else { return 0 }
        return min(1, log1p(Double(plays)) / log1p(50))
    }

    /// Skip rate in [0, 1] with a minimum sample size, so one skip does
    /// not define a dislike.
    public static func skipRate(plays: Int, skips: Int, minimumSamples: Int = 3) -> Double {
        let total = plays + skips
        guard total >= minimumSamples, skips > 0 else { return 0 }
        return min(1, Double(skips) / Double(total))
    }

    /// Recency in [0, 1]: 1 right now, exactly 0.5 after one
    /// `halfLife`, then halving again every further half-life.
    public static func recency(lastPlayed: Date?, now: Date, halfLife: TimeInterval = 14 * 86_400) -> Double {
        guard let lastPlayed, halfLife > 0 else { return 0 }
        let elapsed = now.timeIntervalSince(lastPlayed)
        guard elapsed > 0 else { return 1 }
        return pow(0.5, elapsed / halfLife)
    }
}
