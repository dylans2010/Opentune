import Foundation

/// Persistence write coalescer: collapses bursts of writes into one debounced
/// batch. Each `enqueue` restarts the debounce timer; the batch flushes once
/// writes settle for `delay`, immediately when `maximumBatch` is reached, or
/// on demand via `flush()`.
///
/// The sink returns `false` on failure, in which case the unwritten items are
/// re-queued and flushed on the next trigger — writes are never dropped
/// silently.
actor SearchWriteCoalescer<Item: Sendable> {
    private var pending: [Item] = []
    private var flushTask: Task<Void, Never>?
    private let delay: Duration
    private let maximumBatch: Int
    private let perform: @Sendable ([Item]) async -> Bool

    init(
        delay: Duration = .milliseconds(400),
        maximumBatch: Int = 500,
        perform: @escaping @Sendable ([Item]) async -> Bool
    ) {
        self.delay = delay
        self.maximumBatch = max(maximumBatch, 1)
        self.perform = perform
    }

    var pendingCount: Int { pending.count }
    var hasPendingWrites: Bool { !pending.isEmpty }

    func enqueue(_ item: Item) {
        pending.append(item)
        if pending.count >= maximumBatch {
            flushTask?.cancel()
            flushTask = Task { await self.flush() }
        } else {
            scheduleFlush()
        }
    }

    func enqueue(contentsOf items: [Item]) {
        for item in items {
            enqueue(item)
        }
    }

    /// Writes everything pending now; failed items are re-queued.
    func flush() async {
        flushTask?.cancel()
        flushTask = nil
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        let saved = await perform(batch)
        if !saved {
            pending.insert(contentsOf: batch, at: 0)
            scheduleFlush()
        }
    }

    /// Abandons the debounce without writing (the next enqueue re-arms it).
    func cancelScheduledFlush() {
        flushTask?.cancel()
        flushTask = nil
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        flushTask = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }
}
