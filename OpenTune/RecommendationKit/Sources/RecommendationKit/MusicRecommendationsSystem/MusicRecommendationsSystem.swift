import Foundation

/// The unified recommendation system consumed by the application.
///
/// Quick Picks is the first migrated surface: Home merges its Quick Picks
/// cards with the engine's own and reports what the user did with them.
/// Every other surface (Home, For You Right Now, DJ, Intelligent
/// Shuffle, Discover, Rediscover, Mood Stations, Search, related
/// artists/albums/tracks, playlist generation/completion, Intelligent
/// Downloads, Offline Mix, the automatic queue, and the Library
/// Intelligence / Music Memory / OCUserMusicChoices hooks) still runs on
/// the legacy stack and migrates one at a time, keeping the legacy path
/// until its replacement is verified. Once migrated, consumers differ
/// only in policy (objective, limit, exploration, diversity); they never
/// maintain a separate preference model.
public actor MusicRecommendationsSystem {
    public nonisolated let orchestrator: RecommendationOrchestrator
    private let predictions: PredictiveRecommendationSystem
    private var updatedAt: Date = Date()

    public init(orchestrator: RecommendationOrchestrator) {
        self.orchestrator = orchestrator
        // Prepared predictions address the package through the public
        // surface, so the first request after a prepare is a cache hit
        // rather than a second generation.
        self.predictions = PredictiveRecommendationSystem(loader: { [orchestrator] request in
            await orchestrator.recommend(request)
        })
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
    /// policy (or the supplied override). A previously prepared,
    /// still-valid prediction for the same consumer, model and context
    /// is served when one exists.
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
        // A prepared prediction may only answer a request that matches
        // what was prepared: the consumer's default policy and the exact
        // exclusion set. Anything else regenerates.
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

    /// Prepares predictions for the given consumers ahead of a request
    /// (launch, context change). Expensive generation then happens once,
    /// off the UI path, and a later matching request is served from the
    /// prepared bundle. Each consumer is keyed with the version of the
    /// model its own objective uses.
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

    /// Drops prepared predictions (all, or for one consumer).
    public func invalidatePredictions(for consumer: RecommendationConsumer? = nil) async {
        await predictions.invalidate(consumer: consumer)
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

    /// The catalog changed shape (items added or removed): cached
    /// bundles are stale from this moment on.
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
