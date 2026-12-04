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
    /// Per-example metric values, in the same order as the dataset. The
    /// experiment system needs these to test whether a difference is
    /// statistically meaningful; an aggregate alone cannot.
    public var perExample: [String: [Double]]

    public init(
        metrics: [String: Double],
        exampleCount: Int,
        evaluatedAt: Date = Date(),
        perExample: [String: [Double]] = [:]
    ) {
        self.metrics = metrics
        self.exampleCount = exampleCount
        self.evaluatedAt = evaluatedAt
        self.perExample = perExample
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

    /// Ranks each example with `score` and computes ranking metrics plus
    /// the per-example values those aggregates came from.
    public func evaluate(
        dataset: EvaluationDataset,
        score: (RecommendationFeatureVector) -> Double
    ) -> EvaluationResult {
        guard !dataset.examples.isEmpty else {
            return EvaluationResult(metrics: [:], exampleCount: 0)
        }
        var precision = [Double]()
        var ndcg = [Double]()
        var reciprocalRank = [Double]()
        precision.reserveCapacity(dataset.examples.count)
        ndcg.reserveCapacity(dataset.examples.count)
        reciprocalRank.reserveCapacity(dataset.examples.count)

        for example in dataset.examples {
            let scored = ([example.positive] + example.negatives).enumerated().map { offset, vector in
                (vector: vector, score: score(vector), relevant: offset == 0 ? 1.0 : 0.0)
            }
            let ranked = scored.sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.vector.values.lexicographicallyPrecedes($1.vector.values)
            }
            let labels = ranked.map(\.relevant)
            precision.append(RecommendationMetricsSystem.precisionAtK(labels, k: 1))
            ndcg.append(RecommendationMetricsSystem.ndcgAtK(labels, k: min(5, labels.count)))
            reciprocalRank.append(RecommendationMetricsSystem.meanReciprocalRank(labels))
        }

        func mean(_ values: [Double]) -> Double {
            values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }

        return EvaluationResult(
            metrics: [
                "precision@1": mean(precision),
                "ndcg@5": mean(ndcg),
                "mrr": mean(reciprocalRank),
            ],
            exampleCount: dataset.examples.count,
            perExample: [
                "precision@1": precision,
                "ndcg@5": ndcg,
                "mrr": reciprocalRank,
            ]
        )
    }

    /// The simple baselines a learned model must beat: the untrained
    /// objective defaults, play-count, recency, and a content-based
    /// ranker (embedding similarity plus learned affinity, no trained
    /// parameters — the strongest model that ignores outcomes).
    /// No baseline is scored
    /// with the live model, so the evaluation holdout never trains the
    /// model it is compared against.
    public func baselineResults(
        dataset: EvaluationDataset,
        model: PersonalizationModel
    ) -> [String: EvaluationResult] {
        let untrained = PersonalizationModel.untrained(objective: model.objective)
        let algorithm = PersonalizationAlgorithmEngine()
        return [
            "untrained": evaluate(dataset: dataset) { untrained.score($0) },
            "play-count": evaluate(dataset: dataset) { $0[.play] },
            "recency": evaluate(dataset: dataset) { $0[.recency] },
            "content": evaluate(dataset: dataset) { vector in
                algorithm.contentBasedScore(
                    similarity: vector[.similarity],
                    profileAffinity: max(
                        vector[.trackAffinity],
                        vector[.artistAffinity],
                        vector[.genreAffinity]
                    ),
                    exploration: vector[.novelty]
                )
            },
        ]
    }
}
