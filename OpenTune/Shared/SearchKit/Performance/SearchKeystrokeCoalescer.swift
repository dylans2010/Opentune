import Foundation

/// Collapses burst typing into a single committed query. Edits keep arriving
/// while the user types; the coalescer waits `settling` after the last edit,
/// commits immediately on a terminator (return key, committed paste), and
/// force-commits once a burst exceeds `maximumBurst` so a very long typing
/// session still emits a usable query.
actor SearchKeystrokeCoalescer {
    enum CommitReason: String, Hashable, Sendable {
        case settled
        case terminator
        case burstCap
        case flush
    }

    /// One committed query plus how many edits it collapsed.
    struct Commit: Hashable, Sendable {
        var text: String
        var collapsedEdits: Int
        var reason: CommitReason
    }

    private let clock = ContinuousClock()
    private let settling: Duration
    private let maximumBurst: Duration

    private var pending: String?
    private var edits = 0
    private var burstStart: ContinuousClock.Instant?
    private var generation = 0
    private var flushTask: Task<Void, Never>?
    private var continuation: AsyncStream<Commit>.Continuation?

    init(settling: Duration = .milliseconds(240), maximumBurst: Duration = .seconds(4)) {
        self.settling = max(settling, .milliseconds(20))
        self.maximumBurst = max(maximumBurst, settling)
    }

    var pendingText: String? { pending }

    /// Stream of committed queries. Terminating the stream cancels pending work.
    func commits() -> AsyncStream<Commit> {
        AsyncStream(bufferingPolicy: .bufferingNewest(4)) { continuation in
            self.continuation = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.cancelPending() }
            }
        }
    }

    func input(_ text: String, isTerminator: Bool = false) {
        let now = clock.now
        if pending == nil {
            burstStart = now
            edits = 0
        }
        edits += 1
        pending = text
        generation += 1
        if isTerminator {
            commit(reason: .terminator)
            return
        }
        if let burstStart, now - burstStart >= maximumBurst {
            commit(reason: .burstCap)
            return
        }
        scheduleFlush()
    }

    /// Commit whatever is pending right now.
    func flush() { commit(reason: .flush) }

    func cancelPending() {
        generation += 1
        pending = nil
        burstStart = nil
        edits = 0
        flushTask?.cancel()
        flushTask = nil
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        let expectedGeneration = generation
        let delay = settling
        flushTask = Task { [weak self] in
            try? await ContinuousClock().sleep(until: .now + delay)
            guard !Task.isCancelled else { return }
            await self?.settle(expectedGeneration)
        }
    }

    private func settle(_ expectedGeneration: Int) {
        guard generation == expectedGeneration else { return }
        commit(reason: .settled)
    }

    private func commit(reason: CommitReason) {
        flushTask?.cancel()
        flushTask = nil
        guard let text = pending else { return }
        pending = nil
        burstStart = nil
        let collapsed = edits
        edits = 0
        continuation?.yield(Commit(text: text, collapsedEdits: collapsed, reason: reason))
    }
}
