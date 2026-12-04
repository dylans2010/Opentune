import Foundation

/// One observed outcome attached to the exact features that produced the
/// recommendation and the model version that ranked it, so training can
/// attribute the outcome and detect stale data.
public struct RecommendationFeedbackRecord: Hashable, Sendable, Codable {
    public var feedback: RecommendationFeedback
    public var features: RecommendationFeatureVector
    public var isPositive: Bool
    public var isNegative: Bool

    public init(feedback: RecommendationFeedback, features: RecommendationFeatureVector) {
        self.feedback = feedback
        self.features = features
        switch feedback.outcome {
        case .selected, .played, .completed, .favorited:
            isPositive = true
            isNegative = false
        case .skippedEarly, .skipped, .rejected:
            isPositive = false
            isNegative = true
        case .displayed, .ignored:
            isPositive = false
            isNegative = false
        }
    }
}

/// Tracks the complete recommendation lifecycle. Feedback is only used
/// after a recommendation was actually displayed, so an item that was
/// never shown is never treated as rejected (exposure bias).
public actor RecommendationFeedbackSystem {
    /// The identity of one recorded outcome; a set makes the duplicate
    /// check O(1) instead of an O(N) scan per record.
    private struct RecordKey: Hashable, Sendable {
        var recommendationID: String
        var outcome: RecommendationFeedback.Outcome
    }

    private var records: [RecommendationFeedbackRecord] = []
    private var recordedKeys: Set<RecordKey> = []
    private var displayedIDs: Set<String> = []
    /// The features each displayed recommendation was ranked with. This
    /// is the single owner of a served feature vector: the orchestrator
    /// supplies it once at display time and never keeps a copy.
    private var displayedVectors: [String: RecommendationFeatureVector] = [:]
    private var displayedOrder: [String] = []
    private let capacity: Int

    public init(capacity: Int = 20_000) {
        self.capacity = max(100, capacity)
    }

    /// A recommendation is recorded as displayed, with the exact
    /// features it was ranked with, before any outcome. A re-serve (cache
    /// hit or prepared prediction) must not overwrite the vector the item
    /// was originally ranked with — retraining would otherwise learn from
    /// features that never produced that ordering decision.
    public func noteDisplayed(_ result: RecommendationResult, features: RecommendationFeatureVector) {
        if !displayedIDs.contains(result.recommendationID) {
            displayedVectors[result.recommendationID] = features
        }
        noteDisplayed(result)
    }

    /// A recommendation is recorded as displayed before any outcome.
    public func noteDisplayed(_ result: RecommendationResult) {
        guard displayedIDs.insert(result.recommendationID).inserted else { return }
        displayedOrder.append(result.recommendationID)
        if displayedOrder.count > capacity * 2 {
            let keep = Set(displayedOrder.suffix(capacity))
            displayedIDs = keep
            displayedOrder = Array(keep)
            displayedVectors = displayedVectors.filter { keep.contains($0.key) }
        }
    }

    /// Records an outcome for a recommendation whose features were
    /// supplied at display time.
    @discardableResult
    public func record(_ feedback: RecommendationFeedback) -> Bool {
        guard let vector = displayedVectors[feedback.recommendationID] else { return false }
        return record(feedback, features: vector)
    }

    /// Records an outcome. An outcome for a recommendation that was
    /// never displayed is ignored, and the same recommendation/outcome
    /// pair is recorded once.
    @discardableResult
    public func record(
        _ feedback: RecommendationFeedback,
        features: RecommendationFeatureVector
    ) -> Bool {
        guard displayedIDs.contains(feedback.recommendationID) else { return false }
        let key = RecordKey(
            recommendationID: feedback.recommendationID,
            outcome: feedback.outcome
        )
        guard recordedKeys.insert(key).inserted else { return false }
        records.append(RecommendationFeedbackRecord(feedback: feedback, features: features))
        if records.count > capacity {
            let overflow = records.count - capacity
            for record in records.prefix(overflow) {
                recordedKeys.remove(
                    RecordKey(
                        recommendationID: record.feedback.recommendationID,
                        outcome: record.feedback.outcome
                    )
                )
            }
            records.removeFirst(overflow)
        }
        return true
    }

    /// Records a whole bundle as displayed (called by the orchestrator).
    public func noteDisplayed(_ results: [RecommendationResult]) {
        for result in results { noteDisplayed(result) }
    }

    public func trainingRecords(limit: Int = 5_000) -> [RecommendationFeedbackRecord] {
        Array(records.suffix(max(0, limit)))
    }

    public struct Statistics: Hashable, Sendable {
        public var presented: Int
        public var selected: Int
        public var completed: Int
        public var skippedEarly: Int
        public var rejected: Int
        public var favorited: Int
        public var acceptanceRate: Double
        public var completionRate: Double
    }

    public func statistics() -> Statistics {
        let presented = displayedIDs.count
        let selected = records.filter { $0.feedback.outcome == .selected || $0.feedback.outcome == .played }.count
        let completed = records.filter { $0.feedback.outcome == .completed }.count
        let skippedEarly = records.filter { $0.feedback.outcome == .skippedEarly }.count
        let rejected = records.filter { $0.feedback.outcome == .rejected }.count
        let favorited = records.filter { $0.feedback.outcome == .favorited }.count
        let shown = max(1, presented)
        return Statistics(
            presented: presented,
            selected: selected,
            completed: completed,
            skippedEarly: skippedEarly,
            rejected: rejected,
            favorited: favorited,
            acceptanceRate: Double(selected + favorited) / Double(shown),
            completionRate: Double(completed) / Double(shown)
        )
    }

    public struct State: Hashable, Sendable, Codable {
        public var records: [RecommendationFeedbackRecord]
        public var displayedOrder: [String]

        public init(records: [RecommendationFeedbackRecord], displayedOrder: [String]) {
            self.records = records
            self.displayedOrder = displayedOrder
        }
    }

    /// The bounded feedback state the profile snapshot persists, so
    /// outcomes survive a relaunch and a pre-restart recommendation
    /// can still be scored. Bounded by `capacity`.
    public func exportState() -> State {
        State(
            records: Array(records.suffix(capacity)),
            displayedOrder: Array(displayedOrder.suffix(capacity))
        )
    }

    /// Restores feedback state from a persisted snapshot without
    /// exceeding the capacity or duplicating an outcome.
    public func restore(_ state: State) {
        clear()
        for id in state.displayedOrder where displayedIDs.insert(id).inserted {
            displayedOrder.append(id)
        }
        for record in state.records.suffix(capacity) {
            guard displayedIDs.contains(record.feedback.recommendationID) else { continue }
            let key = RecordKey(
                recommendationID: record.feedback.recommendationID,
                outcome: record.feedback.outcome
            )
            guard recordedKeys.insert(key).inserted else { continue }
            records.append(record)
        }
    }

    public var count: Int { records.count }

    public func clear() {
        records.removeAll(keepingCapacity: true)
        recordedKeys.removeAll(keepingCapacity: true)
        displayedIDs.removeAll(keepingCapacity: true)
        displayedOrder.removeAll(keepingCapacity: true)
        displayedVectors.removeAll(keepingCapacity: true)
    }
}
