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
    /// Optional quality gate: when set, a pass is registered only when it
    /// returns true, so a worsening update is never deployed. Nil keeps
    /// the documented behaviour (register on a meaningful change) until
    /// the evaluation pipeline can supply a holdout comparison.
    public var activationGate: (@Sendable (TrainingReport) -> Bool)?
    private var isScheduled = false
    private var scheduledAt: Date?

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
                featureVersion: RecommendationPipeline.featureVersion
            ) {
                _ = await registry.register(best, activating: false)
                active[model.objective] = best
            }
        }
    }

    /// Schedules a training pass. Repeated calls coalesce into one
    /// in-flight pass instead of spawning parallel trainers.
    public func scheduleTraining(objectives: [RecommendationObjective]? = nil) {
        guard reserveSchedulingSlot() else { return }
        let slogger = logger
        trainingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.trainNow(objectives: objectives)
            slogger.log("training", "pass finished")
        }
    }

    /// Runs one bounded training pass immediately.
    public func trainNow(objectives: [RecommendationObjective]? = nil) async {
        // Re-entry guard lives inside the actor, not only in the
        // scheduling wrappers, so a second caller cannot start a
        // concurrent pass over the same models.
        guard !isTraining else { return }
        isTraining = true
        defer {
            isTraining = false
            trainingTask = nil
            isScheduled = false
            scheduledAt = nil
        }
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

            if let activationGate, !activationGate(report) {
                logger.log("training", "pass rejected by the activation gate for \(objective.rawValue)")
                continue
            }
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
    /// playback and thermal/energy conditions. Exactly one pass is
    /// scheduled per trigger: the scheduler is the only invocation path.
    public func scheduleTrainingRespectingResources(objectives: [RecommendationObjective]? = nil) {
        guard reserveSchedulingSlot() else { return }
        scheduler.schedule { [weak self] in
            await self?.trainNow(objectives: objectives)
        }
    }

    /// Removes every in-memory model and pending pass. The delete path
    /// calls this so a later flush cannot resurrect models a user asked
    /// to delete.
    public func purge() async {
        trainingTask?.cancel()
        trainingTask = nil
        active.removeAll()
        lastReport = nil
        isTraining = false
        isScheduled = false
        scheduledAt = nil
    }

    /// Reserves the single scheduling slot, resetting a stale reservation
    /// whose scheduler never ran the work.
    private func reserveSchedulingSlot() -> Bool {
        if isTraining { return false }
        if isScheduled {
            let age = scheduledAt.map { Date().timeIntervalSince($0) } ?? .infinity
            guard age > 120 else { return false }
        }
        isScheduled = true
        scheduledAt = Date()
        return true
    }
}
