import Foundation
import RecommendationRankingCXX

/// One pairwise training example: `positive` should outrank `negative`.
public struct TrainingExample: Hashable, Sendable {
    public var positive: RecommendationFeatureVector
    public var negative: RecommendationFeatureVector
    public var weight: Double

    public init(positive: RecommendationFeatureVector, negative: RecommendationFeatureVector, weight: Double = 1) {
        self.positive = positive
        self.negative = negative
        self.weight = weight.isFinite ? max(0, weight) : 0
    }
}

public struct TrainingReport: Hashable, Sendable {
    public var examples: Int
    public var epochs: Int
    public var finalLoss: Double
    public var changeMagnitude: Double
    public var durationSeconds: Double
    public var cancelled: Bool

    public init(
        examples: Int,
        epochs: Int,
        finalLoss: Double,
        changeMagnitude: Double,
        durationSeconds: Double,
        cancelled: Bool
    ) {
        self.examples = examples
        self.epochs = epochs
        self.finalLoss = finalLoss.isFinite ? finalLoss : .infinity
        self.changeMagnitude = changeMagnitude.isFinite ? changeMagnitude : 0
        self.durationSeconds = durationSeconds.isFinite ? durationSeconds : 0
        self.cancelled = cancelled
    }
}

/// Incremental pairwise logistic training: one bounded pass per call,
/// with regularization, weight bounds and cancellation. It never
/// retrains from scratch after every interaction and never blocks the
/// main actor — callers run it off the recommendation path.
public struct IncrementalModelTrainer: Sendable {
    public init() {}

    public func train(
        model: inout PersonalizationModel,
        examples: [TrainingExample],
        learningRate: Double = 0.05,
        l2: Double = 0.001,
        epochs: Int = 1,
        maximumExamples: Int = 512
    ) -> TrainingReport {
        let started = Date()
        guard !examples.isEmpty, learningRate.isFinite, learningRate > 0, epochs > 0 else {
            return TrainingReport(examples: 0, epochs: 0, finalLoss: .infinity, changeMagnitude: 0, durationSeconds: 0, cancelled: false)
        }
        let bounded = Array(examples.suffix(max(1, maximumExamples)))

        var weights = model.weights
        var bias = model.bias
        var loss = 0.0
        var cancelled = false

        for _ in 0..<epochs {
            loss = 0
            for example in bounded {
                if Task.isCancelled { cancelled = true; break }
                guard example.weight > 0 else { continue }
                let step = weights.withUnsafeMutableBufferPointer { weightBuffer in
                    example.positive.values.withUnsafeBufferPointer { positive in
                        example.negative.values.withUnsafeBufferPointer { negative in
                            rk_train_step(
                                weightBuffer.baseAddress,
                                &bias,
                                positive.baseAddress,
                                negative.baseAddress,
                                learningRate * example.weight,
                                l2
                            )
                        }
                    }
                }
                if step.isFinite { loss += step }
            }
            if cancelled { break }
        }

        let previous = model.weights
        // A non-finite result means the step was invalid (e.g. overflow),
        // so that weight and the bias keep their previous value instead
        // of being silently reset to zero.
        weights = zip(weights, previous).map { value, prior in
            value.isFinite ? AffinityMath.clamp(value, -4, 4) : AffinityMath.clamp(prior, -4, 4)
        }
        let change = zip(weights, previous).reduce(0.0) { $0 + abs($1.0 - $1.1) }
        model.weights = weights
        model.bias = bias.isFinite ? AffinityMath.clamp(bias, -4, 4) : AffinityMath.clamp(model.bias, -4, 4)
        model.trainedExamples += bounded.count
        model.updatedAt = Date()
        model.version += 1

        return TrainingReport(
            examples: bounded.count,
            epochs: epochs,
            finalLoss: loss / Double(max(1, bounded.count)),
            changeMagnitude: change,
            durationSeconds: Date().timeIntervalSince(started),
            cancelled: cancelled
        )
    }
}
