import Foundation
import os

/// Aggregate percentile view over the retained latency samples.
struct SearchLatencyPercentiles: Hashable, Sendable {
    var samples: Int
    var meanMilliseconds: Double
    var latestMilliseconds: Double
    var p50Milliseconds: Double
    var p95Milliseconds: Double
    var p99Milliseconds: Double
    var maximumMilliseconds: Double

    static let empty = SearchLatencyPercentiles(
        samples: 0, meanMilliseconds: 0, latestMilliseconds: 0,
        p50Milliseconds: 0, p95Milliseconds: 0, p99Milliseconds: 0, maximumMilliseconds: 0
    )
}

/// Bounded percentile tracker for end-to-end search latency. A fixed-size ring
/// buffer keeps the p50/p95/p99 view anchored to recent behaviour instead of
/// lifetime averages, which is what the adaptive debounce needs.
final class SearchLatencyTracker: Sendable {
    private struct State {
        var ring: [Double]
        var writeIndex = 0
        var count = 0
        var total = 0.0
        var latest = 0.0
    }

    let capacity: Int
    private let state: OSAllocatedUnfairLock<State>

    init(capacity: Int = 256) {
        let resolved = max(capacity, 8)
        self.capacity = resolved
        state = OSAllocatedUnfairLock(initialState: State(ring: [Double](repeating: 0, count: resolved)))
    }

    var samples: Int { state.withLock { $0.count } }

    func record(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        state.withLock { state in
            if state.count < state.ring.count {
                state.total += milliseconds
                state.count += 1
            } else {
                state.total += milliseconds - state.ring[state.writeIndex]
            }
            state.ring[state.writeIndex] = milliseconds
            state.writeIndex = (state.writeIndex + 1) % state.ring.count
            state.latest = milliseconds
        }
    }

    func record(_ duration: Duration) {
        let components = duration.components
        record(milliseconds: Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15)
    }

    /// Nearest-rank percentile over retained samples; `p` is in the 0...1 range.
    func percentile(_ p: Double) -> Double {
        state.withLock { state in
            guard state.count > 0 else { return 0 }
            let sorted = state.ring.prefix(state.count).sorted()
            return sorted[Self.rankIndex(for: p, count: sorted.count)]
        }
    }

    func snapshot() -> SearchLatencyPercentiles {
        state.withLock { state in
            guard state.count > 0 else { return .empty }
            let sorted = state.ring.prefix(state.count).sorted()
            func nearest(_ p: Double) -> Double { sorted[Self.rankIndex(for: p, count: sorted.count)] }
            return SearchLatencyPercentiles(
                samples: state.count,
                meanMilliseconds: state.total / Double(state.count),
                latestMilliseconds: state.latest,
                p50Milliseconds: nearest(0.5),
                p95Milliseconds: nearest(0.95),
                p99Milliseconds: nearest(0.99),
                maximumMilliseconds: sorted.last ?? 0
            )
        }
    }

    func reset() {
        state.withLock { $0 = State(ring: [Double](repeating: 0, count: $0.ring.count)) }
    }

    private static func rankIndex(for p: Double, count: Int) -> Int {
        let clamped = min(max(p, 0), 1)
        let rank = Int((clamped * Double(count)).rounded(.up))
        return max(rank - 1, 0)
    }
}
