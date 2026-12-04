import Foundation
import Testing
@testable import RecommendationKit

private struct TrainingTestStorage: RecommendationStorageLocation {
    let persistentRoot: URL
    var cacheRoot: URL { persistentRoot.appendingPathComponent("Caches", isDirectory: true) }
}

private func makeTrainingStorage() -> TrainingTestStorage {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("TrainingFixesTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return TrainingTestStorage(persistentRoot: root)
}

private func weights(_ value: Double) -> [Double] {
    [Double](repeating: value, count: RecommendationFeatureVector.count)
}

private func features(_ value: Double) -> RecommendationFeatureVector {
    RecommendationFeatureVector(values: weights(value))
}

private func feedbackRecord(
    _ id: String,
    outcome: RecommendationFeedback.Outcome,
    objective: RecommendationObjective = .forYou,
    value: Double
) -> RecommendationFeedbackRecord {
    RecommendationFeedbackRecord(
        feedback: RecommendationFeedback(
            recommendationID: "rec-\(id)",
            item: MusicItem(id: id, title: id),
            objective: objective,
            outcome: outcome,
            modelVersion: 1
        ),
        features: features(value)
    )
}

@Test("A model trained for a different feature schema is rejected")
func wrongFeatureSchemaIsRejected() async {
    let registry = RecommendationModelRegistry()
    let current = await registry.register(
        PersonalizationModel(objective: .forYou, weights: weights(0.5))
    )
    #expect(current == .compatible, "a current-schema model must register, got \(current)")

    let stale = PersonalizationModel(
        objective: .forYou,
        weights: weights(0.5),
        featureVersion: "features-v999"
    )
    let rejected = await registry.register(stale)
    #expect(rejected == .wrongFeatureSchema, "a stale feature schema must be rejected, got \(rejected)")
    #expect(await registry.activeModel(for: .forYou)?.featureVersion == RecommendationPipeline.featureVersion)
}

@Test("A model trained on the training floor is usable")
func usableMatchesTrainingFloor() {
    let trained = PersonalizationModel(
        objective: .forYou,
        weights: weights(0.5),
        trainedExamples: MusicModelTrainingSystem.minimumTrainingExamples
    )
    #expect(
        trained.usable().trainedExamples == MusicModelTrainingSystem.minimumTrainingExamples,
        "a model trained at the training floor must not be replaced by untrained defaults"
    )

    let underTrained = PersonalizationModel(
        objective: .forYou,
        weights: weights(0.5),
        trainedExamples: MusicModelTrainingSystem.minimumTrainingExamples - 1
    )
    #expect(underTrained.usable().trainedExamples == 0, "an under-trained model must fall back to untrained defaults")
}

@Test("An overflowed training step keeps finite weights and bias")
func overflowingStepKeepsFiniteWeights() {
    var model = PersonalizationModel(objective: .forYou, weights: weights(0.5), bias: 0.25)
    let examples = [
        TrainingExample(positive: features(1e308), negative: features(-1e308)),
        TrainingExample(positive: features(.greatestFiniteMagnitude), negative: features(-.greatestFiniteMagnitude)),
    ]
    _ = IncrementalModelTrainer().train(
        model: &model,
        examples: examples,
        learningRate: .greatestFiniteMagnitude
    )
    #expect(model.weights.allSatisfy { $0.isFinite }, "weights must stay finite after an invalid step")
    #expect(model.weights.allSatisfy { $0 >= -4 && $0 <= 4 }, "weights must stay inside their bounds")
    #expect(model.bias.isFinite, "bias must stay finite after an invalid step")
}

@Test("A positive-only listener still trains from implicit negatives")
func positiveOnlyListenerTrains() {
    let records = [
        feedbackRecord("p1", outcome: .completed, value: 0.9),
        feedbackRecord("p2", outcome: .favorited, value: 0.8),
        feedbackRecord("n1", outcome: .displayed, value: 0.1),
        feedbackRecord("n2", outcome: .ignored, value: 0.05),
    ]
    let examples = PersonalizationModelTrainer().examples(from: records, objective: .forYou)
    #expect(!examples.isEmpty, "a listener with only positives and displayed items must still train")
    #expect(examples.allSatisfy { $0.weight > 0 }, "implicit negatives must carry a positive pair weight")
}

@Test("Two scheduling calls produce exactly one training pass")
func schedulingCoalescesToOnePass() async {
    let feedbackSystem = RecommendationFeedbackSystem()
    for index in 0..<8 {
        let positive = "pos-\(index)"
        let negative = "neg-\(index)"
        for id in [positive, negative] {
            await feedbackSystem.noteDisplayed(
                RecommendationResult(
                    item: MusicItem(id: id, title: id),
                    score: 1,
                    confidence: 0.5,
                    recommendationID: "rec-\(id)",
                    modelVersion: 1
                )
            )
        }
        await feedbackSystem.record(
            RecommendationFeedback(
                recommendationID: "rec-\(positive)",
                item: MusicItem(id: positive, title: positive),
                objective: .forYou,
                outcome: .completed,
                modelVersion: 1
            ),
            features: features(0.9)
        )
        await feedbackSystem.record(
            RecommendationFeedback(
                recommendationID: "rec-\(negative)",
                item: MusicItem(id: negative, title: negative),
                objective: .forYou,
                outcome: .skipped,
                modelVersion: 1
            ),
            features: features(-0.9)
        )
    }

    let registry = RecommendationModelRegistry()
    let persistence = RecommendationPersistenceSystem(storage: makeTrainingStorage())
    let training = MusicModelTrainingSystem(
        feedback: feedbackSystem,
        registry: registry,
        persistence: persistence
    )

    await training.scheduleTraining(objectives: [.forYou])
    await training.scheduleTraining(objectives: [.forYou])
    await training.scheduleTrainingRespectingResources(objectives: [.forYou])

    var version: Int?
    for _ in 0..<100 {
        if let report = await training.lastReport, report.examples > 0 {
            version = await registry.activeModel(for: .forYou)?.version
            break
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    #expect(version == 2, "one trigger sequence must produce exactly one version bump, got \(String(describing: version))")
}

@Test("Recorded outcomes survive an export and restore")
func feedbackSurvivesRestore() async {
    let system = RecommendationFeedbackSystem()
    await system.noteDisplayed(
        RecommendationResult(
            item: MusicItem(id: "t1", title: "t1"),
            score: 1,
            confidence: 0.5,
            recommendationID: "rec-t1",
            modelVersion: 3
        )
    )
    let recorded = await system.record(
        RecommendationFeedback(
            recommendationID: "rec-t1",
            item: MusicItem(id: "t1", title: "t1"),
            objective: .forYou,
            outcome: .completed,
            modelVersion: 3
        ),
        features: features(0.5)
    )
    #expect(recorded)

    let state = await system.exportState()
    let restored = RecommendationFeedbackSystem()
    await restored.restore(state)
    #expect(await restored.count == 1, "a recorded outcome must survive a relaunch")
    #expect(
        await restored.trainingRecords().first?.feedback.modelVersion == 3,
        "the active model version must be preserved with the outcome"
    )
}

@Test("A training pass that did not train is not counted")
func diagnosticsCountOnlyRealPasses() async {
    let diagnostics = RecommendationDiagnosticsSystem()
    await diagnostics.recordTrainingPass(didTrain: false)
    #expect(await diagnostics.current().trainingPasses == 0)
    await diagnostics.recordTrainingPass(didTrain: true)
    #expect(await diagnostics.current().trainingPasses == 1)
}
