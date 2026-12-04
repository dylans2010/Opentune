import Foundation

/// Keeps the profile learning continuously and schedules model training in
/// batches, off the playback path.
///
/// - Every event passes the duplicate guard first: an interaction whose
///   identifier was already ingested (a bus replay, a retry after an
///   interrupted flush) never teaches twice.
/// - Closed listening sessions consolidate artist reputation through
///   `UserMusicLearningSystem.consolidateSession`; a single song never
///   defines a routine.
/// - Every accepted event strengthens the relationship graph, which
///   retrieval and explanations consume.
/// - Every real event updates the profile immediately (cheap, in-memory).
/// - Patterns and sequence statistics are updated per event.
/// - Training is scheduled only after `trainingThreshold` new events, so
///   the model is not retrained after every song.
/// - The persisted profile is written in batches: on `flush()`, after
///   `flushEventInterval` new events, and when the app calls
///   `flushIfNeeded()` from its background handler. Never per event.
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
    /// New events after which the profile is persisted without an explicit
    /// flush. Zero disables the periodic flush.
    private let flushEventInterval: Int
    /// How many recent events are carried into the persisted snapshot.
    /// A replay window, not an archive: the profile remains the learned
    /// truth, the events only protect the duplicate guard and the
    /// intent/pattern recency after a restart. Bounded so the file
    /// cannot grow without limit.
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

    /// Restores the persisted replay window. Events land only in the
    /// duplicate guard and the recency buffer; nothing is re-learned, so
    /// restoring cannot double-count what the profile already absorbed.
    public func restoreEvents(_ events: [ListeningEvent]) async {
        for event in events {
            _ = await eventStore.ingest(event)
        }
    }

    /// Ingests one real event. The profile learns synchronously (cheap);
    /// training is only scheduled once enough new events accumulated, and
    /// the profile is only persisted once enough new events accumulated.
    public func ingest(_ event: ListeningEvent) async {
        // One interaction, one learning update. A duplicate identifier is
        // a replay, not new evidence, and must never teach the profile,
        // the pattern engine or the transition statistics again.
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

    /// The relationship graph retrieval and explanations consume.
    public nonisolated var relationshipGraph: MusicRelationshipGraph { graph }

    /// Replayable recent events, occurrence-ordered (bounded in memory).
    public func recentEvents(limit: Int = 500) async -> [ListeningEvent] {
        await eventStore.recentEvents(limit: limit)
    }

    /// Closed-session summaries, newest last (bounded in memory).
    public func sessionSummaries(limit: Int = 20) async -> [ListeningSessionSummary] {
        await sessionTracker.recentSummaries(limit: limit)
    }

    /// Writes the learned profile (and the active models) atomically.
    /// Safe to call at any time; pending learning is marked clean again.
    /// Any still-open session is consolidated first, so a flush at app
    /// termination never loses the session that was in progress.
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

    /// Persists the profile if learned events happened since the last
    /// write. The application calls this from its background handler and
    /// on termination, so learning survives a relaunch without flushing
    /// after every event.
    @discardableResult
    public func flushIfNeeded() async -> Bool {
        guard eventsSinceFlush > 0 else { return false }
        await flush()
        return true
    }

    /// Number of learned events not yet persisted.
    public func unsavedEventCount() -> Int { eventsSinceFlush }

    /// A session summary consolidates artist reputation (never a single
    /// event) and then flushes.
    public func consume(_ summary: ListeningSessionSummary) async {
        await learning.consolidateSession(summary)
        await flush()
    }

    /// Clears the replay window and session state without writing
    /// anything (used by deletion, so removed events cannot re-enter a
    /// later flush).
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
