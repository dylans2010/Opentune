import Foundation

public struct EvaluationExample: Hashable, Sendable {
    public var positive: RecommendationFeatureVector
    public var negatives: [RecommendationFeatureVector]

    public init(positive: RecommendationFeatureVector, negatives: [RecommendationFeatureVector]) {
        self.positive = positive
        self.negatives = negatives
    }
}

public struct EvaluationDataset: Hashable, Sendable {
    public var examples: [EvaluationExample]
    public var createdAt: Date

    public init(examples: [EvaluationExample], createdAt: Date = Date()) {
        self.examples = examples
        self.createdAt = createdAt
    }

    public var isEmpty: Bool { examples.isEmpty }
}

public struct EvaluationResult: Hashable, Sendable {
    public var metrics: [String: Double]
    public var exampleCount: Int
    public var evaluatedAt: Date

    public init(metrics: [String: Double], exampleCount: Int, evaluatedAt: Date = Date()) {
        self.metrics = metrics
        self.exampleCount = exampleCount
        self.evaluatedAt = evaluatedAt
    }
}

/// Evaluates whether personalization actually improves ranking.
///
/// The split is chronological: earlier feedback trains, later feedback
/// evaluates, so a model is never evaluated on the same interactions it
/// was trained on. Metrics are computed only when the outcome exists;
/// nothing is extrapolated.
public struct RecommendationEvaluationSystem: Sendable {
    public init() {}

    /// Chronological split of real feedback records.
    public func split(
        _ records: [RecommendationFeedbackRecord],
        objective: RecommendationObjective,
        evaluationShare: Double = 0.2
    ) -> (training: [RecommendationFeedbackRecord], evaluation: EvaluationDataset) {
        let scoped = records
            .filter { $0.feedback.objective == objective && ($0.isPositive || $0.isNegative) }
            .sorted { $0.feedback.occurredAt < $1.feedback.occurredAt }
        guard scoped.count >= 4 else {
            return (scoped, EvaluationDataset(examples: []))
        }
        let cutoff = max(1, Int(Double(scoped.count) * (1 - AffinityMath.clamp(evaluationShare, 0, 0.5))))
        let training = Array(scoped.prefix(cutoff))
        let evaluationRecords = Array(scoped.suffix(from: cutoff))
        let negatives = training.filter(\.isNegative).suffix(5)
        guard !negatives.isEmpty else {
            return (training, EvaluationDataset(examples: []))
        }
        let examples = evaluationRecords.filter(\.isPositive).map { record in
            EvaluationExample(
                positive: record.features,
                negatives: negatives.map(\.features)
            )
        }
        return (training, EvaluationDataset(examples: examples))
    }

    /// Ranks each example with `score` and computes ranking metrics.
    public func evaluate(
        dataset: EvaluationDataset,
        score: (RecommendationFeatureVector) -> Double
    ) -> EvaluationResult {
        guard !dataset.examples.isEmpty else {
            return EvaluationResult(metrics: [:], exampleCount: 0)
        }
        var precisionSum = 0.0
        var ndcgSum = 0.0
        var mrrSum = 0.0
        for example in dataset.examples {
            let candidateScores = ([example.positive] + example.negatives)
                .map { (vector: $0, score: score($0)) }
                .sorted {
                    if $0.score != $1.score { return $0.score > $1.score }
                    return $0.vector.values.lexicographicallyPrecedes($1.vector.values)
                }
            let labels = candidateScores.map {
                $0.vector.values == example.positive.values ? 1.0 : 0.0
            }
            precisionSum += RecommendationMetricsSystem.precisionAtK(labels, k: 1)
            ndcgSum += RecommendationMetricsSystem.ndcgAtK(labels, k: min(5, labels.count))
            mrrSum += RecommendationMetricsSystem.meanReciprocalRank(labels)
        }
        let count = Double(dataset.examples.count)
        return EvaluationResult(
            metrics: [
                "precision@1": precisionSum / count,
                "ndcg@5": ndcgSum / count,
                "mrr": mrrSum / count,
            ],
            exampleCount: dataset.examples.count
        )
    }

    /// The simple baselines a learned model must beat: most played,
    /// recently played, and the untrained defaults.
    public func baselineResults(
        dataset: EvaluationDataset,
        profile: UserMusicProfile,
        model: PersonalizationModel
    ) -> [String: EvaluationResult] {
        let untrained = PersonalizationModel.untrained(objective: model.objective)
        return [
            "untrained": evaluate(dataset: dataset) { untrained.score($0) },
            "play-count": evaluate(dataset: dataset) { $0[.play] },
            "recency": evaluate(dataset: dataset) { $0[.recency] },
        ]
    }
}
