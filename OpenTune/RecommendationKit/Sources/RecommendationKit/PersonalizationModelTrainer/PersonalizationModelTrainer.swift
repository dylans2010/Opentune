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
        let scoped = records.filter { $0.feedback.objective == objective }
        let positives = scoped.filter(\.isPositive)
        // Explicit negatives (skipped/rejected) plus implicit negatives:
        // recommendations that were displayed and left unchosen. An item
        // that was never displayed is never a negative (exposure bias),
        // and a positive-only listener can still train from the implicit
        // negatives instead of falling back to zero examples.
        let negatives = scoped.filter { $0.isNegative || Self.isImplicitNegative($0) }
        guard !positives.isEmpty, !negatives.isEmpty else { return [] }

        var examples: [TrainingExample] = []
        examples.reserveCapacity(min(maximumPairs, positives.count * 2))
        for (index, positive) in positives.suffix(max(1, maximumPairs)).enumerated() {
            // Per-positive negative sampling spreads over the whole
            // negative pool instead of reusing the same two most recent
            // negatives for every positive.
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

    /// A displayed recommendation that was never chosen is weak
    /// evidence; an explicit skip or rejection is strong evidence.
    static func negativeStrength(_ record: RecommendationFeedbackRecord) -> Double {
        switch record.feedback.outcome {
        case .skippedEarly: return 1
        case .skipped: return 0.7
        case .rejected: return 1.2
        case .displayed, .ignored: return 0.4
        default: return 0
        }
    }

    /// Only a displayed (or explicitly ignored) recommendation can be a
    /// negative; an item that was never shown is unlabelled, not disliked.
    static func isImplicitNegative(_ record: RecommendationFeedbackRecord) -> Bool {
        record.feedback.outcome == .displayed || record.feedback.outcome == .ignored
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
