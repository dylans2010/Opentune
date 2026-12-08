import Foundation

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

public actor RecommendationFeedbackSystem {
    private struct RecordKey: Hashable, Sendable {
        var recommendationID: String
        var outcome: RecommendationFeedback.Outcome
    }

    private var records: [RecommendationFeedbackRecord] = []
    private var recordedKeys: Set<RecordKey> = []
    private var displayedIDs: Set<String> = []
    private var displayedVectors: [String: RecommendationFeatureVector] = [:]
    private var displayedOrder: [String] = []
    private let capacity: Int

    public init(capacity: Int = 20_000) {
        self.capacity = max(100, capacity)
    }

    public func noteDisplayed(_ result: RecommendationResult, features: RecommendationFeatureVector) {
        if !displayedIDs.contains(result.recommendationID) {
            displayedVectors[result.recommendationID] = features
        }
        noteDisplayed(result)
    }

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

    @discardableResult
    public func record(_ feedback: RecommendationFeedback) -> Bool {
        guard let vector = displayedVectors[feedback.recommendationID] else { return false }
        return record(feedback, features: vector)
    }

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

    public func exportState() -> State {
        State(
            records: Array(records.suffix(capacity)),
            displayedOrder: Array(displayedOrder.suffix(capacity))
        )
    }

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
