import Foundation

public actor ListeningEventIngestor {
    private struct State: Codable, Sendable {
        var seenIDs: [String]
        var pending: [ListeningEvent]
        var lastUploadedAt: Date?
    }

    private static let maxRememberedIDs = 20_000

    private let fileURL: URL
    private var state: State
    private var seenSet: Set<String>

    public init(accountID: OpenTunesUserID, paths: CloudPaths = CloudPaths()) {
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("listening-pending.json", in: directory)
        let loaded = (try? CloudFileStore.load(State.self, from: fileURL)) ?? nil
        self.state = loaded ?? State(seenIDs: [], pending: [], lastUploadedAt: nil)
        self.seenSet = Set(loaded?.seenIDs ?? [])
    }

    public var pendingCount: Int { state.pending.count }

    @discardableResult
    public func record(_ event: ListeningEvent) throws -> Bool {
        guard !seenSet.contains(event.id) else { return false }
        seenSet.insert(event.id)
        state.seenIDs.append(event.id)
        if state.seenIDs.count > Self.maxRememberedIDs {
            let overflow = state.seenIDs.count - Self.maxRememberedIDs
            let removed = state.seenIDs.prefix(overflow)
            for id in removed { seenSet.remove(id) }
            state.seenIDs.removeFirst(overflow)
        }
        state.pending.append(event)
        state.pending.sort { lhs, rhs in
            if lhs.occurredAt != rhs.occurredAt { return lhs.occurredAt < rhs.occurredAt }
            return lhs.id < rhs.id
        }
        try persist()
        return true
    }

    @discardableResult
    public func record(_ events: [ListeningEvent]) throws -> Int {
        var accepted = 0
        for event in events where (try? record(event)) == true {
            accepted += 1
        }
        return accepted
    }

    public func pendingEvents(limit: Int = 200) -> [ListeningEvent] {
        Array(state.pending.prefix(max(0, limit)))
    }

    public func markUploaded(_ identifiers: [String]) throws {
        let ids = Set(identifiers)
        guard !ids.isEmpty else { return }
        state.pending.removeAll { ids.contains($0.id) }
        state.lastUploadedAt = Date()
        try persist()
    }

    public func aggregates() -> ListeningAggregates {
        ListeningAggregates.aggregate(state.pending)
    }

    public func clear() {
        state = State(seenIDs: [], pending: [], lastUploadedAt: nil)
        seenSet = []
        CloudFileStore.remove(at: fileURL)
    }

    private func persist() throws {
        try CloudFileStore.save(state, to: fileURL)
    }
}
