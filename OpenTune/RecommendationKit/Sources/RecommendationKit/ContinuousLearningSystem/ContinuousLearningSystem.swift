import Foundation

/// Keeps the profile learning continuously and schedules model training in
/// batches, off the playback path.
///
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
    private nonisolated let scheduler: any RecommendationWorkScheduler
    private nonisolated let training: MusicModelTrainingSystem
    private nonisolated let persistence: RecommendationPersistenceSystem
    private nonisolated let diagnostics: RecommendationDiagnosticsSystem
    private nonisolated let safeUserScope: String
    private let trainingThreshold: Int
    /// New events after which the profile is persisted without an explicit
    /// flush. Zero disables the periodic flush.
    private let flushEventInterval: Int
    private var pendingEvents = 0
    private var eventsSinceFlush = 0

    public init(
        learning: UserMusicLearningSystem,
        patterns: ListeningPatternEngine,
        sequence: MusicSequencePredictionEngine,
        training: MusicModelTrainingSystem,
        persistence: RecommendationPersistenceSystem,
        diagnostics: RecommendationDiagnosticsSystem,
        safeUserScope: String,
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler(),
        trainingThreshold: Int = 40,
        flushEventInterval: Int = 120
    ) {
        self.learning = learning
        self.patterns = patterns
        self.sequence = sequence
        self.training = training
        self.persistence = persistence
        self.diagnostics = diagnostics
        self.safeUserScope = safeUserScope
        self.scheduler = scheduler
        self.trainingThreshold = max(5, trainingThreshold)
        self.flushEventInterval = max(0, flushEventInterval)
    }

    /// Ingests one real event. The profile learns synchronously (cheap);
    /// training is only scheduled once enough new events accumulated, and
    /// the profile is only persisted once enough new events accumulated.
    public func ingest(_ event: ListeningEvent) async {
        _ = await learning.learn(from: event)
        await patterns.ingest(event)
        await sequence.ingest(event)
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

    /// Writes the learned profile (and the active models) atomically.
    /// Safe to call at any time; pending learning is marked clean again.
    public func flush() async {
        let profile = await learning.snapshot()
        let models = await training.activeModels()
        _ = await persistence.save(
            profile: profile, models: models, safeUserScope: safeUserScope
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

    public func reset() async {
        pendingEvents = 0
        eventsSinceFlush = 0
        await learning.reset()
        await patterns.reset()
        await sequence.reset()
        await flush()
    }
}
