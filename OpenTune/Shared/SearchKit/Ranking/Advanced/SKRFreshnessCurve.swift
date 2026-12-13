import Foundation

/// Freshness curve for release dates and "recently added" boost.
///
/// Search mixes catalogue content that never goes stale with library content
/// that is only interesting while it is new. The curve maps an age in days to
/// a `0...1` boost with a configurable half-life, and a small floor so old
/// favourites never disappear.
enum SKRFreshnessCurve {
    enum Shape: Sendable {
        case exponential(halfLifeDays: Double)
        case linear(windowDays: Double)
        case step(freshDays: Double, boost: Double)
    }

    static func boost(ageDays: Double, shape: Shape, floor: Double = 0.05) -> Double {
        let age = max(0, ageDays)
        switch shape {
        case let .exponential(halfLifeDays):
            let halfLife = max(halfLifeDays, 0.5)
            return max(floor, pow(0.5, age / halfLife))
        case let .linear(windowDays):
            guard windowDays > 0 else { return floor }
            return max(floor, 1 - age / windowDays)
        case let .step(freshDays, boost):
            return age <= freshDays ? max(floor, boost) : floor
        }
    }

    /// Convenience for a date and a reference date.
    static func boost(from date: Date?, now: Date = Date(), shape: Shape, floor: Double = 0.05) -> Double {
        guard let date else { return floor }
        let days = now.timeIntervalSince(date) / 86_400
        return boost(ageDays: days, shape: shape, floor: floor)
    }

    /// Multiplies a base score by `1 + strength·(boost - 0.5)`, keeping the
    /// result in the same range as the input.
    static func apply(to score: Double, boost: Double, strength: Double = 0.2) -> Double {
        let scaled = 1 + strength * (boost - 0.5)
        return max(0, score * scaled)
    }

    /// Human label for a release age, used by the year row in the UI.
    static func label(ageDays: Double) -> String {
        switch ageDays {
        case ..<30: return "This month"
        case ..<365: return "This year"
        case ..<(365 * 2): return "Last year"
        case ..<(365 * 5): return "Recent"
        default: return "Classic"
        }
    }
}
