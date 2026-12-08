import Foundation

public struct PersonalizationModelTrainer: Sendable {
    public init() {}

    public func examples(
        from records: [RecommendationFeedbackRecord],
        objective: RecommendationObjective,
        maximumPairs: Int = 2_000
    ) -> [TrainingExample] {
        let scoped = records.filter { $0.feedback.objective == objective }
        let positives = scoped.filter(\.isPositive)
        let negatives = scoped.filter { $0.isNegative || Self.isImplicitNegative($0) }
        guard !positives.isEmpty, !negatives.isEmpty else { return [] }

        var examples: [TrainingExample] = []
        examples.reserveCapacity(min(maximumPairs, positives.count * 2))
        for (index, positive) in positives.suffix(max(1, maximumPairs)).enumerated() {
            for offset in 0..<2 where !negatives.isEmpty {
                let negative = negatives[(index * 7 + offset * 3) % negatives.count]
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
                        weight: outcomeWeight * Self.negativeStrength(negative)
                    )
                )
                if examples.count >= maximumPairs { return examples }
            }
        }
        return examples
    }

    static func negativeStrength(_ record: RecommendationFeedbackRecord) -> Double {
        switch record.feedback.outcome {
        case .skippedEarly: return 1
        case .skipped: return 0.7
        case .rejected: return 1.2
        case .displayed, .ignored: return 0.4
        default: return 0
        }
    }

    static func isImplicitNegative(_ record: RecommendationFeedbackRecord) -> Bool {
        record.feedback.outcome == .displayed || record.feedback.outcome == .ignored
    }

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
