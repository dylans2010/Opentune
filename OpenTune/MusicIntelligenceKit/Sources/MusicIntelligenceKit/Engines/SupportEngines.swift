import Foundation
import os

/// Local-only structured logging. Messages use a fixed vocabulary plus numbers,
/// never song titles, queries or identifiers.
enum MILog {
    static let logger = Logger(subsystem: "com.opentune.ios.intelligence", category: "intelligence")
}

/// Bounded latency/flush statistics. No per-event logging.
final class IntelligencePerformanceEngine {
    private(set) var rankCount = 0
    private(set) var eventCount = 0
    private(set) var lastFlushDuration: Double = 0
    private var rankLatency: Double = 0
    private var eventLatency: Double = 0
    private var budget: Double = 1

    /// Callers pass the resource budget from AppPerformanceSystem; this engine
    /// never observes thermal or power state itself.
    func setBudget(_ value: Double) {
        budget = min(1, max(0.1, value))
    }

    var effectiveBudget: Double { budget }

    func measureRank<T>(_ body: () -> T) -> T {
        let start = ContinuousClock.now
        let result = body()
        let elapsed = start.duration(to: .now)
        let milliseconds = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        rankLatency = rankLatency == 0 ? milliseconds : rankLatency * 0.9 + milliseconds * 0.1
        rankCount += 1
        return result
    }

    func measureBatch(_ count: Int, _ body: () -> Void) {
        let start = ContinuousClock.now
        body()
        let elapsed = start.duration(to: .now)
        let milliseconds = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        eventLatency = eventLatency == 0 ? milliseconds : eventLatency * 0.85 + milliseconds * 0.15
        eventCount += count
        lastFlushDuration = milliseconds
    }

    var averageRankMs: Double { rankLatency }
    var averageEventBatchMs: Double { eventLatency }

    /// Candidate cap that shrinks under pressure. Small workloads stay exact.
    func candidateLimit(requested: Int) -> Int {
        let floor = 120
        let cap = Int(Double(catalogueCap) * budget)
        return max(floor, min(requested, cap))
    }

    var catalogueCap: Int { 1_200 }
}

/// Counters for the developer diagnostics page. Values stay on device.
final class IntelligenceDiagnosticsEngine {
    enum Metric: String, CaseIterable {
        case eventsStored, eventsRejected, rankRequests, rankEmpty, cacheHits, cacheMisses
        case indexRebuilds, learningUpdates, flushes, recoveries, migrations, compactions
        case searchBoostsApplied, naturalLanguageResolved
    }

    private var counters: [Metric: Int] = [:]

    func increment(_ metric: Metric, by amount: Int = 1) {
        counters[metric, default: 0] += amount
    }

    func value(_ metric: Metric) -> Int { counters[metric] ?? 0 }

    func snapshot() -> [String: Int] {
        Dictionary(uniqueKeysWithValues: counters.map { ($0.key.rawValue, $0.value) })
    }

    func restore(_ stored: [String: Int]) {
        for (key, value) in stored {
            guard let metric = Metric(rawValue: key) else { continue }
            counters[metric] = value
        }
    }
}

/// Schema migrations for the intelligence store. Additive only.
enum IntelligenceMigrationEngine {
    static let currentVersion = MusicIntelligenceVersion.schema

    static func plan(from version: Int) -> [String] {
        guard version < currentVersion else { return [] }
        var steps: [String] = []
        if version < 1 { steps.append("v1: events, preferences, edges, exposures, counters") }
        return steps
    }
}

/// Recovers a damaged store without inventing data.
final class IntelligenceRecoveryEngine: Sendable {
    struct Outcome: Sendable {
        var recovered: Bool
        var eventCount: Int
        var usedFallback: Bool
    }

    func recover(storage: LocalStorageEngine) async -> Outcome {
        if await storage.integrityCheck() {
            let count = (try? await storage.count()) ?? 0
            return Outcome(recovered: false, eventCount: count, usedFallback: false)
        }
        await storage.backupCorruptDatabase()
        let events = (try? await storage.recent(limit: 20_000)) ?? []
        try? await storage.rebuild(from: events)
        return Outcome(recovered: true, eventCount: events.count, usedFallback: true)
    }
}

/// Bounded retention and compaction.
struct IntelligenceRetentionPolicy: Sendable {
    var retentionDays: Int
    var maxEvents: Int

    static func from(_ policy: IntelligencePrivacyPolicy) -> IntelligenceRetentionPolicy {
        IntelligenceRetentionPolicy(retentionDays: policy.retentionDays, maxEvents: policy.maxEvents)
    }

    /// Raw events older than this are removed; aggregates stay.
    var cutoff: Date {
        Date().addingTimeInterval(-Double(retentionDays) * 86_400)
    }
}

public enum MIScope: Sendable {
    case search
    case recommendations
    case dj
    case all
}
