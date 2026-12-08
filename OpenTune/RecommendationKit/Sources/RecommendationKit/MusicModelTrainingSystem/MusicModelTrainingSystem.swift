import Foundation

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

    public func activeModels() -> [PersonalizationModel] {
        active.values.sorted { $0.objective.rawValue < $1.objective.rawValue }
    }

    public func model(for objective: RecommendationObjective) async -> PersonalizationModel {
        if let active = active[objective] { return active }
        if let stored = await registry.activeModel(for: objective) {
            active[objective] = stored
            return stored
        }
        return .untrained(objective: objective)
    }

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

    public func scheduleTraining(objectives: [RecommendationObjective]? = nil) {
        guard reserveSchedulingSlot() else { return }
        let slogger = logger
        trainingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.trainNow(objectives: objectives)
            slogger.log("training", "pass finished")
        }
    }

    public func trainNow(objectives: [RecommendationObjective]? = nil) async {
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

    public func scheduleTrainingRespectingResources(objectives: [RecommendationObjective]? = nil) {
        guard reserveSchedulingSlot() else { return }
        scheduler.schedule { [weak self] in
            await self?.trainNow(objectives: objectives)
        }
    }

    public func purge() async {
        trainingTask?.cancel()
        trainingTask = nil
        active.removeAll()
        lastReport = nil
        isTraining = false
        isScheduled = false
        scheduledAt = nil
    }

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
