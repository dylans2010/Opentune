import Foundation
import os

/// Records a per-stage timing breakdown for one search execution. Cheap enough to
/// create per query; `breakdown()` folds the recorded stages into a
/// `SearchQueryTimingBreakdown` for diagnostics or adaptive scheduling.
final class SearchStageTimer: Sendable {
    /// Opaque handle pairing a `begin` with its `end`.
    struct Token: Hashable, Sendable {
        fileprivate let raw: UUID
    }

    private struct Pending: Sendable {
        var stage: SearchStage
        var start: ContinuousClock.Instant
    }

    private struct State: Sendable {
        var pending: [UUID: Pending] = [:]
        var totals: [SearchStage: Double] = [:]
        var order: [SearchStage] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let clock = ContinuousClock()
    private let start = ContinuousClock().now

    init() {}

    func begin(_ stage: SearchStage) -> Token {
        let token = Token(raw: UUID())
        let now = clock.now
        state.withLock { $0.pending[token.raw] = Pending(stage: stage, start: now) }
        return token
    }

    func end(_ token: Token) {
        let now = clock.now
        state.withLock { state in
            guard let pending = state.pending.removeValue(forKey: token.raw) else { return }
            accumulate(in: &state, stage: pending.stage, milliseconds: Self.milliseconds(now - pending.start))
        }
    }

    func measure<T>(_ stage: SearchStage, _ body: () throws -> T) rethrows -> T {
        let token = begin(stage)
        defer { end(token) }
        return try body()
    }

    func measure<T: Sendable>(_ stage: SearchStage, _ body: () async throws -> T) async rethrows -> T {
        let token = begin(stage)
        defer { end(token) }
        return try await body()
    }

    /// Record an externally measured stage duration.
    func record(_ stage: SearchStage, duration: Duration) {
        let milliseconds = Self.milliseconds(duration)
        state.withLock { accumulate(in: &$0, stage: stage, milliseconds: milliseconds) }
    }

    /// Fold the recorded stages into a breakdown spanning the timer's lifetime.
    func breakdown() -> SearchQueryTimingBreakdown {
        state.withLock { state in
            SearchQueryTimingBreakdown(
                totalMilliseconds: Self.milliseconds(clock.now - start),
                stageMilliseconds: state.totals,
                observedOrder: state.order
            )
        }
    }

    func reset() {
        state.withLock { $0 = State() }
    }

    private func accumulate(in state: inout State, stage: SearchStage, milliseconds: Double) {
        state.totals[stage, default: 0] += milliseconds
        if !state.order.contains(stage) { state.order.append(stage) }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
