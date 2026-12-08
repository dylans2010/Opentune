import Foundation

public actor ContinuousLearningSystem {
    public nonisolated let learning: UserMusicLearningSystem
    private nonisolated let patterns: ListeningPatternEngine
    private nonisolated let sequence: MusicSequencePredictionEngine
    private nonisolated let eventStore: ListeningEventStore
    private nonisolated let sessionTracker: ListeningSessionTracker
    private nonisolated let graph: MusicRelationshipGraph
    private nonisolated let scheduler: any RecommendationWorkScheduler
    private nonisolated let training: MusicModelTrainingSystem
    private nonisolated let persistence: RecommendationPersistenceSystem
    private nonisolated let diagnostics: RecommendationDiagnosticsSystem
    private nonisolated let safeUserScope: String
    private let trainingThreshold: Int
    private let flushEventInterval: Int
    private let snapshotEventWindow: Int
    private var pendingEvents = 0
    private var eventsSinceFlush = 0

    public init(
        learning: UserMusicLearningSystem,
        patterns: ListeningPatternEngine,
        sequence: MusicSequencePredictionEngine,
        eventStore: ListeningEventStore = ListeningEventStore(),
        sessionTracker: ListeningSessionTracker = ListeningSessionTracker(),
        graph: MusicRelationshipGraph = MusicRelationshipGraph(),
        training: MusicModelTrainingSystem,
        persistence: RecommendationPersistenceSystem,
        diagnostics: RecommendationDiagnosticsSystem,
        safeUserScope: String,
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler(),
        trainingThreshold: Int = 40,
        flushEventInterval: Int = 120,
        snapshotEventWindow: Int = 1_000
    ) {
        self.learning = learning
        self.patterns = patterns
        self.sequence = sequence
        self.eventStore = eventStore
        self.sessionTracker = sessionTracker
        self.graph = graph
        self.training = training
        self.persistence = persistence
        self.diagnostics = diagnostics
        self.safeUserScope = safeUserScope
        self.scheduler = scheduler
        self.trainingThreshold = max(5, trainingThreshold)
        self.flushEventInterval = max(0, flushEventInterval)
        self.snapshotEventWindow = min(max(0, snapshotEventWindow), 4_000)
    }

    public func restoreEvents(_ events: [ListeningEvent]) async {
        for event in events {
            _ = await eventStore.ingest(event)
        }
    }

    public func ingest(_ event: ListeningEvent) async {
        guard await eventStore.ingest(event) else {
            await diagnostics.recordDuplicateEvent()
            return
        }
        _ = await learning.learn(from: event)
        await patterns.ingest(event)
        await sequence.ingest(event)
        await graph.observe(event)
        if let summary = await sessionTracker.record(event) {
            await learning.consolidateSession(summary)
        }
        await diagnostics.recordLearnedEvent()
        pendingEvents += 1
        eventsSinceFlush += 1
        if pendingEvents >= trainingThreshold {
            pendingEvents = 0
            await training.scheduleTrainingRespectingResources()
            await diagnostics.recordTrainingPass()
        }
        if flushEventInterval > 0, eventsSinceFlush >= flushEventInterval {
            await flush()
        }
    }

    public func ingest(_ events: [ListeningEvent]) async {
        for event in events { await ingest(event) }
    }

    public nonisolated var relationshipGraph: MusicRelationshipGraph { graph }

    public func recentEvents(limit: Int = 500) async -> [ListeningEvent] {
        await eventStore.recentEvents(limit: limit)
    }

    public func sessionSummaries(limit: Int = 20) async -> [ListeningSessionSummary] {
        await sessionTracker.recentSummaries(limit: limit)
    }

    public func flush() async {
        for summary in await sessionTracker.flush(at: Date()) {
            await learning.consolidateSession(summary)
        }
        let profile = await learning.snapshot()
        let models = await training.activeModels()
        _ = await persistence.save(
            profile: profile,
            models: models,
            safeUserScope: safeUserScope,
            events: snapshotEventWindow > 0
                ? await eventStore.recentEvents(limit: snapshotEventWindow)
                : nil
        )
        eventsSinceFlush = 0
    }

    @discardableResult
    public func flushIfNeeded() async -> Bool {
        guard eventsSinceFlush > 0 else { return false }
        await flush()
        return true
    }

    public func unsavedEventCount() -> Int { eventsSinceFlush }

    public func consume(_ summary: ListeningSessionSummary) async {
        await learning.consolidateSession(summary)
        await flush()
    }

    public func clearReplayWindow() async {
        await eventStore.clear()
        await sessionTracker.clear()
        pendingEvents = 0
    }

    public func reset() async {
        pendingEvents = 0
        eventsSinceFlush = 0
        await learning.reset()
        await patterns.reset()
        await sequence.reset()
        await eventStore.clear()
        await sessionTracker.clear()
        await graph.removeAll()
        await flush()
    }
}
