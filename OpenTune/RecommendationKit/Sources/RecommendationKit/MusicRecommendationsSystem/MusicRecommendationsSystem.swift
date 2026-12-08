import Foundation

public actor MusicRecommendationsSystem {
    public nonisolated let orchestrator: RecommendationOrchestrator
    private let predictions: PredictiveRecommendationSystem
    private var updatedAt: Date = Date()

    public init(orchestrator: RecommendationOrchestrator) {
        self.orchestrator = orchestrator
        self.predictions = PredictiveRecommendationSystem(loader: { [orchestrator] request in
            await orchestrator.recommend(request)
        })
    }

    public static func make(
        catalog: any RecommendationCatalog,
        storage: any RecommendationStorageLocation,
        scopeIdentifier: String = "default",
        logger: any RecommendationLogger = NoRecommendationLogger(),
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler()
    ) -> MusicRecommendationsSystem {
        MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: catalog,
                storage: storage,
                scopeIdentifier: scopeIdentifier,
                logger: logger,
                scheduler: scheduler
            )
        )
    }

    public func start() async {
        await orchestrator.start()
    }

    public func recommend(
        consumer: RecommendationConsumer,
        context: RecommendationContextSnapshot = RecommendationContextSnapshot(),
        seed: MusicItem? = nil,
        policy: RecommendationPolicy? = nil,
        excluding: Set<String> = []
    ) async -> RecommendationResultBundle {
        let request = RecommendationRequest(
            consumer: consumer,
            policy: policy ?? consumer.defaultPolicy,
            context: context,
            seedItem: seed,
            excludedItemIDs: excluding
        )
        updatedAt = Date()
        if policy == nil, let prepared = await predictions.bundle(
            for: consumer,
            context: request.context,
            profileRevision: await orchestrator.profileRevision,
            modelVersion: (await orchestrator.model(for: request.policy.objective)).version,
            exclusions: excluding
        ) {
            await orchestrator.noteServed(prepared, for: request)
            return prepared
        }
        return await orchestrator.recommend(request)
    }

    public func recommend(_ request: RecommendationRequest) async -> RecommendationResultBundle {
        updatedAt = Date()
        return await orchestrator.recommend(request)
    }

    public func prepare(
        consumers: [RecommendationConsumer],
        context: RecommendationContextSnapshot = RecommendationContextSnapshot(),
        excluding: Set<String> = []
    ) async {
        for consumer in consumers {
            let model = await orchestrator.model(for: consumer.defaultPolicy.objective)
            await predictions.prepare(
                consumers: [consumer],
                context: context,
                profileRevision: await orchestrator.profileRevision,
                modelVersion: model.version,
                excluded: excluding
            )
        }
    }

    public func invalidatePredictions(for consumer: RecommendationConsumer? = nil) async {
        await predictions.invalidate(consumer: consumer)
    }

    public func handle(_ event: ListeningEvent) async {
        updatedAt = Date()
        await orchestrator.learn(event)
    }

    public func handle(_ events: [ListeningEvent]) async {
        updatedAt = Date()
        await orchestrator.learn(events)
    }

    @discardableResult
    public func recordFeedback(_ feedback: RecommendationFeedback) async -> Bool {
        await orchestrator.record(feedback)
    }

    public func feedbackStatistics() async -> RecommendationFeedbackSystem.Statistics {
        await orchestrator.feedbackStatistics()
    }

    public func learningProfile() async -> UserMusicProfile {
        await orchestrator.learning.snapshot()
    }

    public func activeModel(for objective: RecommendationObjective) async -> PersonalizationModel {
        await orchestrator.model(for: objective)
    }

    public func evaluate(_ objective: RecommendationObjective) async -> RecommendationExperimentSystem.Comparison? {
        await orchestrator.evaluate(objective)
    }

    public func flush() async {
        await orchestrator.flush()
    }

    public func catalogDidChange() async {
        await orchestrator.catalogDidChange()
        await predictions.invalidate()
    }

    public func deleteAllLearning() async {
        await orchestrator.deleteAllLearning()
        await predictions.invalidate()
    }

    public func diagnostics() async -> RecommendationDiagnosticsSystem.Snapshot {
        await orchestrator.diagnosticsSnapshot()
    }

    public var lastUsedAt: Date { updatedAt }
}
