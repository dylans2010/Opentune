import Foundation

/// Compares two strategies on the same chronological holdout and only
/// recommends activating a change when it measurably improves ranking
/// without regressing any tracked metric. Evaluation is offline; no
/// experiment alters what the user hears.
public struct RecommendationExperimentSystem: Sendable {
    public struct Comparison: Hashable, Sendable {
        public var baseline: EvaluationResult
        public var candidate: EvaluationResult
        public var improvements: [String: Double]
        public var shouldActivate: Bool
        public var reason: String
    }

    public init() {}

    public func compare(
        baseline: EvaluationResult,
        candidate: EvaluationResult,
        minimumImprovement: Double = 0.01,
        maximumRegression: Double = 0.0
    ) -> Comparison {
        guard candidate.exampleCount > 0, baseline.exampleCount > 0 else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: [:],
                shouldActivate: false,
                reason: "no evaluation data"
            )
        }
        var improvements: [String: Double] = [:]
        var hasImprovement = false
        for (key, candidateValue) in candidate.metrics {
            guard let baselineValue = baseline.metrics[key] else { continue }
            let delta = candidateValue - baselineValue
            improvements[key] = delta
            if delta >= minimumImprovement { hasImprovement = true }
        }
        let regressions = improvements.filter { $0.value < -maximumRegression }
        guard hasImprovement else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: improvements,
                shouldActivate: false,
                reason: "no metric improved by at least \(minimumImprovement)"
            )
        }
        guard regressions.isEmpty else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: improvements,
                shouldActivate: false,
                reason: "regressed: \(regressions.keys.sorted().joined(separator: ", "))"
            )
        }
        return Comparison(
            baseline: baseline,
            candidate: candidate,
            improvements: improvements,
            shouldActivate: true,
            reason: "improved without regression"
        )
    }
}
