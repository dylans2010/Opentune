import Foundation

/// Turns observed outcomes into pairwise examples and trains one
/// objective's model. Only real outcomes are used; exposure is not
/// counted as a positive (a displayed recommendation is not a success),
/// and a never-displayed item never becomes a negative.
public struct PersonalizationModelTrainer: Sendable {
    public init() {}

    /// Builds paired examples from feedback records of one objective.
    /// Positive outcomes are paired with the most recent negative
    /// outcomes, so the model learns a relative preference.
    public func examples(
        from records: [RecommendationFeedbackRecord],
        objective: RecommendationObjective,
        maximumPairs: Int = 2_000
    ) -> [TrainingExample] {
        let scoped = records.filter {
            $0.feedback.objective == objective && ($0.isPositive || $0.isNegative)
        }
        let positives = scoped.filter(\.isPositive)
        let negatives = scoped.filter(\.isNegative)
        guard !positives.isEmpty, !negatives.isEmpty else { return [] }

        var examples: [TrainingExample] = []
        examples.reserveCapacity(min(maximumPairs, positives.count * 2))
        for positive in positives.suffix(max(1, maximumPairs)) {
            for negative in negatives.suffix(2) {
                let outcomeWeight: Double
                switch positive.feedback.outcome {
                case .favorited: outcomeWeight = 2
                case .completed: outcomeWeight = 1.5
                case .selected, .played: outcomeWeight = 1
                default: outcomeWeight = 0.5
                }
                examples.append(
                    TrainingExample(
                        positive: positive.features,
                        negative: negative.features,
                        weight: outcomeWeight
                    )
                )
                if examples.count >= maximumPairs { return examples }
            }
        }
        return examples
    }

    /// Trains one objective's model incrementally.
    public func train(
        model: inout PersonalizationModel,
        records: [RecommendationFeedbackRecord],
        learningRate: Double = 0.05,
        epochs: Int = 1
    ) -> TrainingReport {
        let trainingExamples = examples(from: records, objective: model.objective)
        return IncrementalModelTrainer().train(
            model: &model,
            examples: trainingExamples,
            learningRate: learningRate,
            epochs: epochs
        )
    }
}
