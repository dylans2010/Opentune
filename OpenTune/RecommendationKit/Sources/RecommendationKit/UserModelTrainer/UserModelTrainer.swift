import Foundation

/// Trains the model of exactly one user from exactly that user's
/// feedback. It refuses to train (and never borrows another user's
/// history) when there is not enough evidence for a meaningful update.
public struct UserModelTrainer: Sendable {
    public struct Result: Hashable, Sendable {
        public var trained: Bool
        public var model: PersonalizationModel?
        public var report: TrainingReport?
        public var reason: String
    }

    public init() {}

    public func train(
        model: PersonalizationModel,
        records: [RecommendationFeedbackRecord],
        minimumExamples: Int = 8
    ) -> Result {
        let examples = PersonalizationModelTrainer().examples(
            from: records,
            objective: model.objective
        )
        guard examples.count >= minimumExamples else {
            return Result(
                trained: false,
                model: nil,
                report: nil,
                reason: "not enough real feedback (\(examples.count) < \(minimumExamples))"
            )
        }
        var working = model
        let report = IncrementalModelTrainer().train(
            model: &working,
            examples: examples,
            epochs: 1
        )
        guard !report.cancelled, report.changeMagnitude > 1e-6 else {
            return Result(
                trained: false,
                model: nil,
                report: report,
                reason: "training produced no meaningful change"
            )
        }
        return Result(trained: true, model: working, report: report, reason: "trained")
    }
}
