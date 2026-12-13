import Foundation

/// Breaks a final score into named, weighted contributions.
///
/// The rank explainer needs to answer "why is this third". This type takes the
/// components with their weights, normalises the weights to 1, and returns
/// both the contributions and the dominant reason — which the UI shows as a
/// short line under a result in the diagnostics page.
enum SKRScoreContributionExplainer {
    struct Component: Equatable, Sendable {
        var name: String
        var value: Double
        var weight: Double
    }

    struct Contribution: Equatable, Sendable {
        var name: String
        var value: Double
        var weighted: Double
        var share: Double
    }

    struct Explanation: Equatable, Sendable {
        var total: Double
        var contributions: [Contribution]
        var dominant: String?
        var summary: String
    }

    static func explain(_ components: [Component]) -> Explanation {
        let weightSum = components.reduce(0) { $0 + abs($1.weight) }
        let divisor = weightSum > 0 ? weightSum : 1
        let contributions = components.map { component -> Contribution in
            let weighted = component.value * component.weight
            return Contribution(
                name: component.name,
                value: component.value,
                weighted: weighted,
                share: abs(weighted) / divisor
            )
        }
        let total = contributions.reduce(0) { $0 + $1.weighted }
        let dominant = contributions.max { abs($0.weighted) < abs($1.weighted) }?.name
        let parts = contributions
            .filter { $0.share >= 0.05 }
            .sorted { $0.share > $1.share }
            .prefix(3)
            .map { "\($0.name) \(Int(($0.share * 100).rounded()))%" }
        let summary = parts.isEmpty ? "no contribution above 5%" : parts.joined(separator: ", ")
        return Explanation(total: total, contributions: contributions, dominant: dominant, summary: summary)
    }

    /// Contributions sorted by absolute size — the order the UI draws them.
    static func ranked(_ explanation: Explanation) -> [Contribution] {
        explanation.contributions.sorted { abs($0.weighted) > abs($1.weighted) }
    }
}
