import Foundation
import os

/// How a provider request ended.
enum SearchProviderOutcome: String, Codable, Hashable, Sendable, CaseIterable {
    case success
    case empty
    case timeout
    case failure
    case cancelled
}

/// Per-provider tallies and latency summary.
struct SearchProviderStats: Hashable, Sendable {
    var outcomes: [SearchProviderOutcome: Int] = [:]
    var latencySamples = 0
    var averageLatencyMilliseconds = 0.0
    var maximumLatencyMilliseconds = 0.0

    var requests: Int { outcomes.values.reduce(0, +) }
    var successes: Int { outcomes[.success] ?? 0 }

    /// Success share over completed (non-cancelled) requests; empty responses
    /// count for half — the provider answered but had nothing.
    var reliability: Double {
        let completed = requests - (outcomes[.cancelled] ?? 0)
        guard completed > 0 else { return 0 }
        let weighted = Double(successes) + 0.5 * Double(outcomes[.empty] ?? 0)
        return weighted / Double(completed)
    }

    var timeoutRate: Double {
        let completed = requests - (outcomes[.cancelled] ?? 0)
        guard completed > 0 else { return 0 }
        return Double(outcomes[.timeout] ?? 0) / Double(completed)
    }
}

/// Per-provider outcome matrix: who succeeded, timed out, failed, or came back
/// empty, plus running latency stats — the data behind "which source is flaky".
final class SearchProviderOutcomeMatrix: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: [SearchSourceID: SearchProviderStats]())

    func record(_ source: SearchSourceID, outcome: SearchProviderOutcome, latency: Duration? = nil) {
        state.withLock { state in
            var stats = state[source] ?? SearchProviderStats()
            stats.outcomes[outcome, default: 0] += 1
            if let latency {
                let milliseconds = Self.milliseconds(latency)
                stats.latencySamples += 1
                stats.averageLatencyMilliseconds +=
                    (milliseconds - stats.averageLatencyMilliseconds) / Double(stats.latencySamples)
                stats.maximumLatencyMilliseconds = max(stats.maximumLatencyMilliseconds, milliseconds)
            }
            state[source] = stats
        }
    }

    func stats(for source: SearchSourceID) -> SearchProviderStats? {
        state.withLock { $0[source] }
    }

    var sources: [SearchSourceID] {
        state.withLock { Array($0.keys) }
    }

    /// Lowest-reliability source with at least `minimumRequests` observations.
    func leastReliableSource(minimumRequests: Int = 3) -> SearchSourceID? {
        state.withLock { state in
            state
                .filter { $0.value.requests >= minimumRequests }
                .min { $0.value.reliability < $1.value.reliability }?
                .key
        }
    }

    func snapshot() -> [SearchSourceID: SearchProviderStats] {
        state.withLock { $0 }
    }

    func reset() {
        state.withLock { $0 = [:] }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
