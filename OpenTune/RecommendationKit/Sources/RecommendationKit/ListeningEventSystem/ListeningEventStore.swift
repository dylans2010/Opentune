import Foundation

/// Keeps the recent listening events the learning systems replay. It is
/// bounded in memory and returns events in occurrence order. Duplicate
/// event identifiers are rejected so an event replayed by the app (or a
/// relaunch) never teaches the model twice.
public actor ListeningEventStore {
    public static let defaultCapacity = 20_000

    private let capacity: Int
    private var events: [ListeningEvent] = []
    private var seenIDs: Set<UUID> = []
    private var seenOrder: [UUID] = []
    private var ingested = 0
    private var rejected = 0

    public init(capacity: Int = ListeningEventStore.defaultCapacity) {
        self.capacity = max(100, capacity)
    }

    /// Records one event. Returns `false` for a duplicate.
    @discardableResult
    public func ingest(_ event: ListeningEvent) -> Bool {
        guard seenIDs.insert(event.id).inserted else {
            rejected += 1
            return false
        }
        seenOrder.append(event.id)
        events.append(event)
        ingested += 1
        if events.count > capacity {
            let overflow = events.count - capacity
            for removed in events.prefix(overflow) {
                seenIDs.remove(removed.id)
            }
            events.removeFirst(overflow)
        }
        if seenOrder.count > capacity * 2 {
            let keep = Set(events.map(\.id))
            seenOrder = seenOrder.filter { keep.contains($0) }
            seenIDs = keep
        }
        return true
    }

    public func recentEvents(limit: Int = 500) -> [ListeningEvent] {
        guard limit > 0 else { return [] }
        return Array(events.suffix(limit))
    }

    public func events(since date: Date) -> [ListeningEvent] {
        events.filter { $0.occurredAt >= date }
    }

    public var count: Int { events.count }

    public var statistics: (ingested: Int, rejected: Int, kept: Int) {
        (ingested, rejected, events.count)
    }

    /// Every event was already paid for by an ingest; clearing resets the
    /// duplicate guard as well, so a later replay is treated as new.
    public func clear() {
        events.removeAll(keepingCapacity: true)
        seenIDs.removeAll(keepingCapacity: true)
        seenOrder.removeAll(keepingCapacity: true)
    }

    /// Removes one track's events (used when the user deletes history
    /// for a track or resets personalization).
    public func forget(trackID: String) {
        let removed = events.filter { $0.item.id == trackID }.map(\.id)
        events.removeAll { $0.item.id == trackID }
        for id in removed { seenIDs.remove(id) }
    }
}
