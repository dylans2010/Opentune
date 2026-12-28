import Foundation

/// Bounded, priority-aware transfer scheduling. Large audio never runs in
/// parallel with itself, small assets may pair up, and every item carries its
/// own retry budget and back-off. There is no timer here: the controller drives
/// the queue when WatchConnectivity delivers files.
enum LWTransferLimits {
    static let largeItemBytes: Int64 = 8_000_000
    static let maximumAttempts = 3
    static let largeConcurrency = 1
    static let smallConcurrency = 2
}

@MainActor
final class LWTransferQueue {
    struct Item: Identifiable, Equatable {
        let entry: LCWManifestEntry
        var attempts: Int
        var state: LCWTransferState
        var nextAttemptAt: Date?
        var lastError: String?

        var id: String { entry.id }
        var isLarge: Bool { entry.expectedByteSize >= LWTransferLimits.largeItemBytes }
    }

    private(set) var items: [Item] = []
    private(set) var isPaused = false

    /// Items whose turn it is right now, honoring pause and back-off.
    func readyItems(at date: Date = Date()) -> [Item] {
        guard !isPaused else { return [] }
        let eligible = items.filter { item in
            guard item.state == .pending || item.state == .queued else { return false }
            if let next = item.nextAttemptAt, next > date { return false }
            return true
        }
        var chosen: [Item] = []
        var largeSlots = LWTransferLimits.largeConcurrency
        var smallSlots = LWTransferLimits.smallConcurrency
        for item in eligible {
            if item.isLarge {
                guard largeSlots > 0 else { continue }
                largeSlots -= 1
                chosen.append(item)
            } else {
                guard smallSlots > 0 else { continue }
                smallSlots -= 1
                chosen.append(item)
            }
            if largeSlots == 0 && smallSlots == 0 { break }
        }
        return chosen
    }

    /// Replaces the queue with a new plan, keeping retry history for entries
    /// that stay in it. Coalesces repeats: the same entry id never appears
    /// twice.
    func reset(with entries: [LCWManifestEntry]) {
        var previous: [String: Item] = [:]
        for item in items { previous[item.id] = item }
        var seen = Set<String>()
        var next: [Item] = []
        for entry in entries where !seen.contains(entry.id) {
            seen.insert(entry.id)
            if var existing = previous[entry.id] {
                existing = Item(entry: entry, attempts: existing.attempts, state: existing.state == .failed ? .pending : existing.state, nextAttemptAt: existing.nextAttemptAt, lastError: existing.lastError)
                next.append(existing)
            } else {
                next.append(Item(entry: entry, attempts: 0, state: .pending, nextAttemptAt: nil, lastError: nil))
            }
        }
        items = next.sorted {
            if $0.entry.priority != $1.entry.priority { return $0.entry.priority < $1.entry.priority }
            return $0.entry.expectedByteSize < $1.entry.expectedByteSize
        }
    }

    func item(id: String) -> Item? {
        items.first { $0.id == id }
    }

    func markTransferring(id: String) {
        update(id: id) { $0.state = .transferring }
    }

    func markVerifying(id: String) {
        update(id: id) { $0.state = .verifying }
    }

    func markComplete(id: String) {
        update(id: id) {
            $0.state = .complete
            $0.lastError = nil
            $0.nextAttemptAt = nil
        }
    }

    /// Returns true when the item may be retried (budget left), false when it
    /// is given up for this run.
    @discardableResult
    func markFailed(id: String, reason: String, at date: Date = Date()) -> Bool {
        guard var item = item(id: id) else { return false }
        item.attempts += 1
        item.lastError = reason
        if item.attempts >= LWTransferLimits.maximumAttempts {
            item.state = .failed
            item.nextAttemptAt = nil
            replace(item)
            return false
        }
        item.state = .pending
        let delay = pow(2.0, Double(item.attempts)) * 5
        item.nextAttemptAt = date.addingTimeInterval(delay)
        replace(item)
        return true
    }

    func cancelAll() {
        items = items.map { item in
            var copy = item
            if copy.state == .pending || copy.state == .queued || copy.state == .transferring {
                copy.state = .cancelled
            }
            return copy
        }
    }

    func resetFailed() {
        items = items.map { item in
            guard item.state == .failed || item.state == .cancelled else { return item }
            var copy = item
            copy.state = .pending
            copy.attempts = 0
            copy.nextAttemptAt = nil
            copy.lastError = nil
            return copy
        }
    }

    func pause() { isPaused = true }
    func resume() { isPaused = false }

    var pendingCount: Int {
        items.filter { $0.state == .pending || $0.state == .queued || $0.state == .transferring || $0.state == .verifying }.count
    }

    var failedCount: Int { items.filter { $0.state == .failed }.count }
    var completedCount: Int { items.filter { $0.state == .complete }.count }

    var expectedBytes: Int64 {
        items.reduce(into: Int64(0)) { total, item in total += max(0, item.entry.expectedByteSize) }
    }

    var completedBytes: Int64 {
        items.reduce(into: Int64(0)) { total, item in
            if item.state == .complete { total += max(0, item.entry.expectedByteSize) }
        }
    }

    private func update(id: String, _ change: (inout Item) -> Void) {
        guard var item = item(id: id) else { return }
        change(&item)
        replace(item)
    }

    private func replace(_ item: Item) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }
}
