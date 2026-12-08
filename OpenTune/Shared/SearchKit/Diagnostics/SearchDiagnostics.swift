import Foundation
import os

enum SearchMetric: String, CaseIterable, Sendable {
    case queryProcessing
    case localIndex
    case remoteProvider
    case ranking
    case cacheLookup
    case autocomplete
    case indexMaintenance
    case totalSearch
}

enum SearchCounter: String, CaseIterable, Sendable {
    case cacheHit
    case cacheMiss
    case negativeCacheHit
    case cancellation
    case providerFailure
    case duplicatesRemoved
    case staleResultDropped
    case memoryPressureResponse
    case thermalAdjustment
    case indexRecovery
    case coalescedRequest
}

struct SearchMetricSummary: Hashable, Sendable {
    var samples: Int
    var averageMilliseconds: Double
    var maximumMilliseconds: Double
    var lastMilliseconds: Double
}

struct SearchDiagnosticsSnapshot: Sendable {
    var metrics: [SearchMetric: SearchMetricSummary]
    var counters: [SearchCounter: Int]

    var cacheHitRate: Double? {
        let hits = counters[.cacheHit] ?? 0
        let misses = counters[.cacheMiss] ?? 0
        return hits + misses > 0 ? Double(hits) / Double(hits + misses) : nil
    }
}

final class SearchDiagnostics: Sendable {
    static let shared = SearchDiagnostics()

    private struct State {
        var metrics: [SearchMetric: SearchMetricSummary] = [:]
        var counters: [SearchCounter: Int] = [:]
    }

    private let logger = Logger(subsystem: "com.opentune.ios.search", category: "SearchKit")
    private let signposter = OSSignposter(subsystem: "com.opentune.ios.search", category: "SearchKit")
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let clock = ContinuousClock()

    func measure<T: Sendable>(_ metric: SearchMetric, _ body: () async throws -> T) async rethrows -> T {
        let interval = signposter.beginInterval("search", id: signposter.makeSignpostID(), "\(metric.rawValue, privacy: .public)")
        let start = clock.now
        defer {
            signposter.endInterval("search", interval)
            record(metric, duration: clock.now - start)
        }
        return try await body()
    }

    func measureSync<T>(_ metric: SearchMetric, _ body: () throws -> T) rethrows -> T {
        let start = clock.now
        defer { record(metric, duration: clock.now - start) }
        return try body()
    }

    func record(_ metric: SearchMetric, duration: Duration) {
        let components = duration.components
        record(metric, milliseconds: Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15)
    }

    func record(_ metric: SearchMetric, milliseconds: Double) {
        state.withLock { state in
            var summary = state.metrics[metric] ?? SearchMetricSummary(samples: 0, averageMilliseconds: 0, maximumMilliseconds: 0, lastMilliseconds: 0)
            summary.samples += 1
            summary.averageMilliseconds += (milliseconds - summary.averageMilliseconds) / Double(summary.samples)
            summary.maximumMilliseconds = max(summary.maximumMilliseconds, milliseconds)
            summary.lastMilliseconds = milliseconds
            state.metrics[metric] = summary
        }
    }

    func count(_ counter: SearchCounter, by amount: Int = 1) {
        guard amount > 0 else { return }
        state.withLock { $0.counters[counter, default: 0] += amount }
    }

    func note(_ message: StaticString) {
        logger.debug("\(String(describing: message), privacy: .public)")
    }

    func providerFailed(_ source: SearchSourceID, reason: String) {
        count(.providerFailure)
        logger.notice("provider \(source.rawValue, privacy: .public) failed: \(reason, privacy: .public)")
    }

    func indexEvent(_ message: StaticString, value: Int) {
        logger.info("\(String(describing: message), privacy: .public) \(value, privacy: .public)")
    }

    func snapshot() -> SearchDiagnosticsSnapshot {
        state.withLock { SearchDiagnosticsSnapshot(metrics: $0.metrics, counters: $0.counters) }
    }

    func reset() {
        state.withLock { $0 = State() }
    }
}
