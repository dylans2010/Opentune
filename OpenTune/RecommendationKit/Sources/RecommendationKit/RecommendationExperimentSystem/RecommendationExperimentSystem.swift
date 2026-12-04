import Foundation

/// Compares two strategies on the same chronological holdout and only
/// recommends activating a change when it measurably improves ranking
/// without regressing any tracked metric. A difference is only treated as
/// real when there are enough paired examples and a sign test over the
/// per-example deltas is significant; an aggregate delta on its own can
/// be noise.
public struct RecommendationExperimentSystem: Sendable {
    public struct Comparison: Hashable, Sendable {
        public var baseline: EvaluationResult
        public var candidate: EvaluationResult
        public var improvements: [String: Double]
        public var shouldActivate: Bool
        public var reason: String
        /// Paired examples the significance test ran on.
        public var sampleCount: Int
        /// One-sided sign-test p-value for the strongest improving
        /// metric, when per-example data was available.
        public var pValue: Double?
    }

    public init() {}

    public func compare(
        baseline: EvaluationResult,
        candidate: EvaluationResult,
        minimumImprovement: Double = 0,
        maximumRegression: Double = 0,
        minimumExamples: Int = 30,
        significanceLevel: Double = 0.05
    ) -> Comparison {
        guard candidate.exampleCount > 0, baseline.exampleCount > 0 else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: [:],
                shouldActivate: false,
                reason: "no evaluation data",
                sampleCount: 0,
                pValue: nil
            )
        }

        var improvements: [String: Double] = [:]
        for (key, candidateValue) in candidate.metrics {
            guard let baselineValue = baseline.metrics[key] else { continue }
            improvements[key] = candidateValue - baselineValue
        }

        let paired = Self.pairedDeltas(baseline: baseline, candidate: candidate)
        guard !paired.isEmpty, let sampleCount = paired.values.map(\.count).min(),
              sampleCount >= minimumExamples else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: improvements,
                shouldActivate: false,
                reason: "insufficient paired examples for significance (\(paired.values.first?.count ?? 0) < \(minimumExamples))",
                sampleCount: paired.values.first?.count ?? 0,
                pValue: nil
            )
        }

        var significantImprovement = false
        var bestPValue = 1.0
        for (_, deltas) in paired {
            let improved = deltas.filter { $0 > minimumImprovement }.count
            let pValue = Self.binomialTail(improved, deltas.count)
            bestPValue = min(bestPValue, pValue)
            if pValue <= significanceLevel && improved > 0 {
                significantImprovement = true
            }
        }

        let regressions = paired
            .filter { entry in
                guard !entry.value.isEmpty else { return false }
                let mean = entry.value.reduce(0, +) / Double(entry.value.count)
                return mean < -maximumRegression
            }
            .keys
            .sorted()

        guard significantImprovement else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: improvements,
                shouldActivate: false,
                reason: "no metric improved significantly (p=\(String(format: "%.4f", bestPValue)), n=\(sampleCount))",
                sampleCount: sampleCount,
                pValue: bestPValue
            )
        }
        guard regressions.isEmpty else {
            return Comparison(
                baseline: baseline,
                candidate: candidate,
                improvements: improvements,
                shouldActivate: false,
                reason: "regressed: \(regressions.joined(separator: ", "))",
                sampleCount: sampleCount,
                pValue: bestPValue
            )
        }
        return Comparison(
            baseline: baseline,
            candidate: candidate,
            improvements: improvements,
            shouldActivate: true,
            reason: "improved significantly (p=\(String(format: "%.4f", bestPValue)), n=\(sampleCount)) without regression",
            sampleCount: sampleCount,
            pValue: bestPValue
        )
    }

    /// Per-example metric deltas for metrics present in both results, aligned
    /// by example position. Empty when either side lacks per-example data.
    static func pairedDeltas(
        baseline: EvaluationResult,
        candidate: EvaluationResult
    ) -> [String: [Double]] {
        var deltas: [String: [Double]] = [:]
        for (key, candidateSamples) in candidate.perExample {
            guard let baselineSamples = baseline.perExample[key],
                  baselineSamples.count == candidateSamples.count else { continue }
            deltas[key] = zip(candidateSamples, baselineSamples).map { $0 - $1 }
        }
        return deltas
    }

    /// Exact one-sided sign-test p-value: P(X >= `atLeast` | n, p = 0.5),
    /// computed in log space so large samples do not overflow.
    static func binomialTail(_ atLeast: Int, _ n: Int) -> Double {
        guard n > 0 else { return 1 }
        let lower = min(max(atLeast, 0), n)
        let logHalf = -Double(n) * log(2)
        var terms = [Double]()
        terms.reserveCapacity(n - lower + 1)
        for successes in lower...n {
            let logCoefficient = lgamma(Double(n) + 1)
                - lgamma(Double(successes) + 1)
                - lgamma(Double(n - successes) + 1)
            terms.append(logCoefficient + logHalf)
        }
        guard let maximum = terms.max(), maximum.isFinite else { return 1 }
        let sum = terms.reduce(0) { $0 + exp($1 - maximum) }
        let probability = exp(maximum) * sum
        return probability.isFinite ? min(1, max(0, probability)) : 1
    }
}
