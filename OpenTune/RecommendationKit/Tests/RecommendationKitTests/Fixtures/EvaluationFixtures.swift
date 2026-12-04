import Foundation
import RecommendationKit

/// Deterministic evaluation examples used by the test suite. These are a
/// fixed, hand-built fixture — not measurements of the live model and not
/// benchmark numbers. Each example has one positive vector and two
/// negatives; the positive is distinguishable by feature value alone so
/// the expected metrics are known.
enum EvaluationFixtures {
    static func vector(_ value: Double) -> RecommendationFeatureVector {
        RecommendationFeatureVector([(ScoringFeature.trackAffinity, value)])
    }

    static func dataset(examples: Int) -> EvaluationDataset {
        EvaluationDataset(
            examples: (0..<examples).map { index in
                EvaluationExample(
                    positive: vector(0.8),
                    negatives: [vector(-0.2 - Double(index % 3) * 0.1), vector(-0.5)]
                )
            },
            createdAt: Date(timeIntervalSince1970: 0)
        )
    }

    static func aggregate(
        metric: Double,
        perExample: [Double]
    ) -> EvaluationResult {
        EvaluationResult(
            metrics: ["precision@1": metric],
            exampleCount: perExample.count,
            perExample: ["precision@1": perExample]
        )
    }
}
