import Foundation
import os

/// Ordered stages a search session can reach.
enum SearchFunnelStage: String, Codable, Hashable, Sendable, CaseIterable {
    case typed
    case suggestionsShown
    case suggestionSelected
    case submitted
    case resultsShown
    case resultSelected
}

/// Aggregated funnel view: how many sessions reached each stage.
struct SearchFunnelSnapshot: Hashable, Sendable {
    var sessions: Int
    var stageSessions: [SearchFunnelStage: Int]

    func sessions(reaching stage: SearchFunnelStage) -> Int {
        stageSessions[stage] ?? 0
    }

    /// Share of sessions reaching `to` among those reaching `from`.
    func conversion(from: SearchFunnelStage, to: SearchFunnelStage) -> Double? {
        let denominator = sessions(reaching: from)
        guard denominator > 0 else { return nil }
        return Double(sessions(reaching: to)) / Double(denominator)
    }

    /// Share of sessions lost between `stage` and the next funnel stage.
    func dropOff(after stage: SearchFunnelStage) -> Double? {
        let all = SearchFunnelStage.allCases
        guard let index = all.firstIndex(of: stage), index + 1 < all.count else { return nil }
        return conversion(from: stage, to: all[index + 1]).map { 1 - $0 }
    }
}

/// Aggregate typed → suggested → selected funnel. Each session records the set of
/// stages it reached; a stage counts at most once per session, so conversion rates
/// stay honest no matter how many times a stage fired inside one session.
final class SearchFunnel: Sendable {
    private struct State {
        var sessions = 0
        var stageSessions: [SearchFunnelStage: Int] = [:]
        var active: [UUID: Set<SearchFunnelStage>] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func beginSession() -> UUID {
        let id = UUID()
        state.withLock { $0.active[id] = [] }
        return id
    }

    func record(_ stage: SearchFunnelStage, in session: UUID) {
        state.withLock { _ = $0.active[session, default: []].insert(stage) }
    }

    /// Fold the session into the aggregate; recording after this is a no-op.
    func endSession(_ session: UUID) {
        state.withLock { state in
            guard let reached = state.active.removeValue(forKey: session) else { return }
            state.sessions += 1
            for stage in reached { state.stageSessions[stage, default: 0] += 1 }
        }
    }

    /// Aggregate including still-open sessions, so live sessions are visible.
    func snapshot() -> SearchFunnelSnapshot {
        state.withLock { state in
            var folded = state.stageSessions
            for reached in state.active.values {
                for stage in reached { folded[stage, default: 0] += 1 }
            }
            return SearchFunnelSnapshot(
                sessions: state.sessions + state.active.count,
                stageSessions: folded
            )
        }
    }

    func reset() {
        state.withLock { $0 = State() }
    }
}
