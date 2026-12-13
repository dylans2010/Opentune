import Foundation

public actor MusicRecommendationsSystem {
    public nonisolated let orchestrator: RecommendationOrchestrator
    public nonisolated let searchSessions: SearchSessionIntelligenceEngine
    private let predictions: PredictiveRecommendationSystem
    private var updatedAt: Date = Date()

    public init(
        orchestrator: RecommendationOrchestrator,
        searchSessions: SearchSessionIntelligenceEngine? = nil
    ) {
        self.orchestrator = orchestrator
        self.searchSessions = searchSessions ?? SearchSessionIntelligenceEngine(
            storage: orchestrator.storage,
            scopeIdentifier: orchestrator.scopeIdentifier
        )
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
            ),
            searchSessions: SearchSessionIntelligenceEngine(
                storage: storage,
                scopeIdentifier: scopeIdentifier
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

    @discardableResult
    public func establishSearchSession(
        anchor item: MusicItem,
        origin: PlaybackOriginMetadata,
        at date: Date = Date()
    ) async -> SearchSessionAnchor {
        updatedAt = date
        await predictions.invalidate(consumer: .automaticQueue)
        return await searchSessions.establish(anchor: item, origin: origin, at: date)
    }

    @discardableResult
    public func establishSearchSessionIfNeeded(
        anchor item: MusicItem,
        origin: PlaybackOriginMetadata,
        at date: Date = Date()
    ) async -> SearchSessionAnchor {
        updatedAt = Date()
        let prior = await searchSessions.currentAnchor()
        let anchor = await searchSessions.establishIfNeeded(anchor: item, origin: origin, at: date)
        if prior?.sessionID != anchor.sessionID || prior?.generation != anchor.generation {
            await predictions.invalidate(consumer: .automaticQueue)
        }
        return anchor
    }

    public func currentSearchSession() async -> SearchSessionAnchor? {
        await searchSessions.currentAnchor()
    }

    /// Counts a meaningful early skip of a session recommendation against the
    /// current search session. Returns the session's rejection total.
    @discardableResult
    public func noteSearchSessionRejection(sessionID: UUID) async -> Int {
        updatedAt = Date()
        let count = await searchSessions.noteRecommendationRejection(sessionID: sessionID)
        await predictions.invalidate(consumer: .automaticQueue)
        return count
    }

    public func clearSearchSession(sessionID: UUID? = nil) async {
        updatedAt = Date()
        if let sessionID {
            await searchSessions.clearIfCurrent(sessionID: sessionID)
        } else {
            await searchSessions.clear()
        }
        await predictions.invalidate(consumer: .automaticQueue)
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
        await searchSessions.clear()
        await predictions.invalidate()
    }

    public func diagnostics() async -> RecommendationDiagnosticsSystem.Snapshot {
        await orchestrator.diagnosticsSnapshot()
    }

    public var lastUsedAt: Date { updatedAt }
}
