import Foundation

/// Remembers ids that were deleted from the index so a stale posting cannot
/// bring them back before the next compaction. Small and bounded on purpose.
struct SKITombstoneSet: Sendable {
    private(set) var ids: Set<String> = []
    let capacity: Int

    init(capacity: Int = 512) {
        self.capacity = capacity
    }

    /// Insertion order is kept so the oldest tombstone is evicted first.
    private(set) var order: [String] = []

    mutating func mark(_ id: String) {
        guard !id.isEmpty else { return }
        guard ids.insert(id).inserted else { return }
        order.append(id)
        while order.count > capacity, let oldest = order.first {
            order.removeFirst()
            ids.remove(oldest)
        }
    }

    func contains(_ id: String) -> Bool {
        ids.contains(id)
    }

    mutating func clear() {
        ids.removeAll()
        order.removeAll()
    }

    /// Drops every id from a candidate list. Callers apply this after ranking
    /// and before assembly.
    func filter(_ candidates: [String]) -> [String] {
        candidates.filter { !ids.contains($0) }
    }
}
