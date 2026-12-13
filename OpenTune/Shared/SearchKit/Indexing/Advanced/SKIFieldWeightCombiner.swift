import Foundation

/// Combines per-field scores into one document score with configurable field
/// weights. Title matches should outrank a lyric mention, and this is the one
/// place that decides how much.
struct SKIFieldWeightCombiner: Sendable {
    /// Field name → weight. Fields that are missing fall back to `defaultWeight`.
    var weights: [String: Double]
    var defaultWeight: Double
    /// Clamp so a single field cannot run away with the score.
    var maximumContributionPerField: Double?

    init(
        weights: [String: Double],
        defaultWeight: Double = 1,
        maximumContributionPerField: Double? = nil
    ) {
        self.weights = weights
        self.defaultWeight = defaultWeight
        self.maximumContributionPerField = maximumContributionPerField
    }

    func combine(_ fieldScores: [String: Double]) -> Double {
        fieldScores.reduce(0) { total, pair in
            let weight = weights[pair.key] ?? defaultWeight
            var contribution = max(0, pair.value) * weight
            if let maximumContributionPerField {
                contribution = min(contribution, maximumContributionPerField)
            }
            return total + contribution
        }
    }

    /// The field that contributed most — useful for explaining a result.
    func dominantField(_ fieldScores: [String: Double]) -> String? {
        fieldScores.max { lhs, rhs in
            lhs.value * (weights[lhs.key] ?? defaultWeight) < rhs.value * (weights[rhs.key] ?? defaultWeight)
        }?.key
    }

    static func standard() -> SKIFieldWeightCombiner {
        SKIFieldWeightCombiner(
            weights: ["title": 3.0, "artist": 2.2, "album": 1.6, "genre": 1.2, "lyrics": 0.8],
            defaultWeight: 1
        )
    }
}
