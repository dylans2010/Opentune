import Foundation

/// The unified recommendation system consumed by the application.
///
/// Every recommendation surface (Home, Quick Picks, For You Right Now,
/// DJ, Intelligent Shuffle, Discover, Rediscover, Mood Stations, Search,
/// related artists/albums/tracks, playlist generation/completion,
/// Intelligent Downloads, Offline Mix, the automatic queue, and the
/// existing Library Intelligence / Music Memory / OCUserMusicChoices
/// hooks) goes through this one system. Consumers differ only in policy
/// (objective, limit, exploration, diversity); they never maintain a
/// separate preference model.
public actor MusicRecommendationsSystem {
    public nonisolated let orchestrator: RecommendationOrchestrator
    private var updatedAt: Date = Date()

    public init(orchestrator: RecommendationOrchestrator) {
        self.orchestrator = orchestrator
    }

    /// Convenience factory: builds the full stack for one user scope.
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

    /// Generates recommendations for a consumer using its default
    /// policy (or the supplied override).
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
        return await orchestrator.recommend(request)
    }

    public func recommend(_ request: RecommendationRequest) async -> RecommendationResultBundle {
        updatedAt = Date()
        return await orchestrator.recommend(request)
    }

    /// Forwards a real listening event into continuous learning.
    public func handle(_ event: ListeningEvent) async {
        updatedAt = Date()
        await orchestrator.learn(event)
    }

    public func handle(_ events: [ListeningEvent]) async {
        updatedAt = Date()
        await orchestrator.learn(events)
    }

    /// Records the observed outcome of a recommendation (selection,
    /// completion, skip or rejection) for later learning and evaluation.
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

    public func deleteAllLearning() async {
        await orchestrator.deleteAllLearning()
    }

    public func diagnostics() async -> RecommendationDiagnosticsSystem.Snapshot {
        await orchestrator.diagnosticsSnapshot()
    }

    public var lastUsedAt: Date { updatedAt }
}
