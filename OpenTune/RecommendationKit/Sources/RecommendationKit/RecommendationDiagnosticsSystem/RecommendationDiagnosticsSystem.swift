import Foundation

/// Counters and timings for the recommendation pipeline. It records only
/// operational measurements (counts, durations, empty reasons) and never
/// user content or raw history.
public actor RecommendationDiagnosticsSystem {
    public struct Snapshot: Hashable, Sendable {
        public var recommendationsGenerated: Int
        public var emptyBundles: Int
        public var cacheHits: Int
        public var cacheMisses: Int
        public var candidateCount: Int
        public var learnEvents: Int
        public var duplicateEvents: Int
        public var trainingPasses: Int
        public var lastDurationSeconds: Double
        public var averageDurationSeconds: Double
        public var lastEmptyReason: RecommendationEmptyReason?

        public init() {
            recommendationsGenerated = 0
            emptyBundles = 0
            cacheHits = 0
            cacheMisses = 0
            candidateCount = 0
            learnEvents = 0
            duplicateEvents = 0
            trainingPasses = 0
            lastDurationSeconds = 0
            averageDurationSeconds = 0
            lastEmptyReason = nil
        }
    }

    private var snapshot = Snapshot()
    private var totalDuration = 0.0
    private var generated = 0

    public init() {}

    public func recordBundle(
        candidateCount: Int,
        resultCount: Int,
        durationSeconds: Double,
        emptyReason: RecommendationEmptyReason,
        cacheHit: Bool
    ) {
        snapshot.recommendationsGenerated += 1
        snapshot.candidateCount += max(0, candidateCount)
        if resultCount == 0 { snapshot.emptyBundles += 1 }
        snapshot.lastEmptyReason = resultCount == 0 ? emptyReason : nil
        if cacheHit {
            snapshot.cacheHits += 1
        } else {
            snapshot.cacheMisses += 1
        }
        if durationSeconds.isFinite {
            snapshot.lastDurationSeconds = durationSeconds
            totalDuration += durationSeconds
            generated += 1
            snapshot.averageDurationSeconds = totalDuration / Double(generated)
        }
    }

    public func recordLearnedEvent() {
        snapshot.learnEvents += 1
    }

    /// Counts an event rejected by the duplicate guard. A rising count
    /// means the app is replaying interactions; it must stay near zero.
    public func recordDuplicateEvent() {
        snapshot.duplicateEvents += 1
    }

    /// Counts a training pass. A pass that found nothing to train (no
    /// examples, no change) must not be counted as training.
    public func recordTrainingPass(didTrain: Bool = true) {
        guard didTrain else { return }
        snapshot.trainingPasses += 1
    }

    public func current() -> Snapshot { snapshot }

    public func reset() {
        snapshot = Snapshot()
        totalDuration = 0
        generated = 0
    }
}
