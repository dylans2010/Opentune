import Foundation

/// One observed outcome attached to the exact features that produced the
/// recommendation and the model version that ranked it, so training can
/// attribute the outcome and detect stale data.
public struct RecommendationFeedbackRecord: Hashable, Sendable {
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
    private var records: [RecommendationFeedbackRecord] = []
    private var displayedIDs: Set<String> = []
    private var displayedOrder: [String] = []
    private let capacity: Int

    public init(capacity: Int = 20_000) {
        self.capacity = max(100, capacity)
    }

    /// A recommendation is recorded as displayed before any outcome.
    public func noteDisplayed(_ result: RecommendationResult) {
        guard displayedIDs.insert(result.recommendationID).inserted else { return }
        displayedOrder.append(result.recommendationID)
        if displayedOrder.count > capacity * 2 {
            let keep = Set(displayedOrder.suffix(capacity))
            displayedIDs = keep
            displayedOrder = Array(keep)
        }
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
        guard !records.contains(where: {
            $0.feedback.recommendationID == feedback.recommendationID
                && $0.feedback.outcome == feedback.outcome
        }) else { return false }
        records.append(RecommendationFeedbackRecord(feedback: feedback, features: features))
        if records.count > capacity {
            records.removeFirst(records.count - capacity)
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

    public var count: Int { records.count }

    public func clear() {
        records.removeAll(keepingCapacity: true)
        displayedIDs.removeAll(keepingCapacity: true)
        displayedOrder.removeAll(keepingCapacity: true)
    }
}
