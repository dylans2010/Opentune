import Foundation

/// Trains the personalization models off the recommendation path.
///
/// It only trains from real feedback records of the current profile,
/// bounds the work per pass, yields to playback through the injected
/// scheduler, and registers a new model only after training produced a
/// meaningful change. It never fabricates training data or model
/// parameters.
public actor MusicModelTrainingSystem {
    public static let minimumTrainingExamples = 8

    private let feedback: RecommendationFeedbackSystem
    private let registry: RecommendationModelRegistry
    private let persistence: RecommendationPersistenceSystem
    private let logger: any RecommendationLogger
    private let scheduler: any RecommendationWorkScheduler
    private var active: [RecommendationObjective: PersonalizationModel] = [:]
    private var trainingTask: Task<Void, Never>?
    public private(set) var lastReport: TrainingReport?
    public private(set) var isTraining = false

    public init(
        feedback: RecommendationFeedbackSystem,
        registry: RecommendationModelRegistry,
        persistence: RecommendationPersistenceSystem,
        logger: any RecommendationLogger = NoRecommendationLogger(),
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler()
    ) {
        self.feedback = feedback
        self.registry = registry
        self.persistence = persistence
        self.logger = logger
        self.scheduler = scheduler
    }

    /// Every active model, for persistence.
    public func activeModels() -> [PersonalizationModel] {
        active.values.sorted { $0.objective.rawValue < $1.objective.rawValue }
    }

    /// The active model for an objective, or the untrained defaults.
    public func model(for objective: RecommendationObjective) async -> PersonalizationModel {
        if let active = active[objective] { return active }
        if let stored = await registry.activeModel(for: objective) {
            active[objective] = stored
            return stored
        }
        return .untrained(objective: objective)
    }

    /// Restores a previously persisted model at launch.
    public func restore(from models: [PersonalizationModel]) async {
        for model in models {
            if let best = ModelVersioningSystem.best(
                in: models.filter { $0.objective == model.objective },
                objective: model.objective,
                featureVersion: model.featureVersion
            ) {
                _ = await registry.register(best, activating: false)
                active[model.objective] = best
            }
        }
    }

    /// Schedules a training pass. Repeated calls coalesce into one
    /// in-flight task instead of spawning parallel trainers.
    public func scheduleTraining(objectives: [RecommendationObjective]? = nil) {
        guard trainingTask == nil else { return }
        let slogger = logger
        trainingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.trainNow(objectives: objectives)
            slogger.log("training", "pass finished")
        }
    }

    /// Runs one bounded training pass immediately.
    public func trainNow(objectives: [RecommendationObjective]? = nil) async {
        isTraining = true
        defer { isTraining = false; trainingTask = nil }
        let records = await feedback.trainingRecords(limit: 5_000)
        let targets = objectives ?? Array(Set(records.map(\.feedback.objective)))
        guard !targets.isEmpty else { return }

        for objective in targets {
            if Task.isCancelled { return }
            var model = await model(for: objective)
            let examples = PersonalizationModelTrainer().examples(
                from: records,
                objective: objective
            )
            guard examples.count >= Self.minimumTrainingExamples else { continue }

            let report = IncrementalModelTrainer().train(
                model: &model,
                examples: examples,
                learningRate: 0.05,
                l2: 0.001,
                epochs: 1,
                maximumExamples: 512
            )
            guard !report.cancelled, report.changeMagnitude > 1e-6 else { continue }

            let compatibility = await registry.register(model, activating: true)
            guard compatibility == .compatible else {
                logger.log("training", "rejected incompatible model: \(compatibility.rawValue)")
                continue
            }
            active[objective] = model
            lastReport = report
            await persistence.save(models: Array(active.values))
            logger.log("training", "registered model v\(model.version) for \(objective.rawValue)")
        }
    }

    /// Runs training through the injected scheduler so it respects
    /// playback and thermal/energy conditions.
    public func scheduleTrainingRespectingResources(objectives: [RecommendationObjective]? = nil) {
        guard trainingTask == nil else { return }
        let slogger = logger
        trainingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.trainNow(objectives: objectives)
            slogger.log("training", "scheduled pass finished")
        }
        scheduler.schedule { [weak self] in
            await self?.trainNow(objectives: objectives)
        }
    }
}
