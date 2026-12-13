import Foundation

enum SearchCacheOutcome: String, Codable, Hashable, Sendable, CaseIterable {
    case hit
    case staleHit
    case negativeHit
    case miss
    case store
    case eviction
    case expired
}

struct SearchCacheMetricsSnapshot: Sendable, Hashable {
    var totals: [SearchCacheOutcome: Int]
    var windowSize: Int
    var windowHits: Int
    var windowRequests: Int

    var lifetimeHits: Int {
        (totals[.hit] ?? 0) + (totals[.staleHit] ?? 0) + (totals[.negativeHit] ?? 0)
    }

    var lifetimeMisses: Int {
        (totals[.miss] ?? 0) + (totals[.expired] ?? 0)
    }

    var lifetimeHitRate: Double {
        let requests = lifetimeHits + lifetimeMisses
        return requests > 0 ? Double(lifetimeHits) / Double(requests) : 0
    }

    var recentHitRate: Double {
        windowRequests > 0 ? Double(windowHits) / Double(windowRequests) : 0
    }
}

/// Hit-rate metrics accumulator: lifetime counters per outcome plus a bounded
/// rolling window of recent lookups, so "how is the cache doing right now" is
/// answerable without keeping every event.
actor SearchCacheHitMetrics {
    static let defaultWindowCapacity = 256

    private var totals: [SearchCacheOutcome: Int] = [:]
    private var window: [SearchCacheOutcome] = []
    private let windowCapacity: Int

    init(windowCapacity: Int = SearchCacheHitMetrics.defaultWindowCapacity) {
        self.windowCapacity = max(windowCapacity, 8)
    }

    /// Lookup outcomes feed the rolling window; store/eviction events only
    /// touch the lifetime counters.
    func record(_ outcome: SearchCacheOutcome) {
        totals[outcome, default: 0] += 1
        switch outcome {
        case .hit, .staleHit, .negativeHit, .miss, .expired:
            window.append(outcome)
            if window.count > windowCapacity { window.removeFirst(window.count - windowCapacity) }
        case .store, .eviction:
            break
        }
    }

    func snapshot() -> SearchCacheMetricsSnapshot {
        let requests = window.filter { $0 != .store && $0 != .eviction }
        let hits = requests.reduce(0) { count, outcome in
            count + (outcome == .hit || outcome == .staleHit || outcome == .negativeHit ? 1 : 0)
        }
        return SearchCacheMetricsSnapshot(
            totals: totals,
            windowSize: window.count,
            windowHits: hits,
            windowRequests: requests.count
        )
    }

    func reset() {
        totals.removeAll()
        window.removeAll()
    }
}
