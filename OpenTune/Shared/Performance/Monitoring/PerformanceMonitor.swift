import Foundation
import os

enum PerformanceMetric: String, CaseIterable, Codable, Sendable {
    case coldLaunch
    case warmLaunch
    case foregroundIdleMemory
    case playbackMemory
    case intensiveMemory
    case idleCPU
    case backgroundPlaybackCPU
    case foregroundCPU
    case playbackStartup
    case lyricLoad
    case tabSwitch
    case artworkLoad
    case mainThreadOperation
    case persistenceWrite
    case startupDeferredWork

    var signpostName: StaticString {
        switch self {
        case .coldLaunch: "ColdLaunch"
        case .warmLaunch: "WarmLaunch"
        case .foregroundIdleMemory: "ForegroundIdleMemory"
        case .playbackMemory: "PlaybackMemory"
        case .intensiveMemory: "IntensiveMemory"
        case .idleCPU: "IdleCPU"
        case .backgroundPlaybackCPU: "BackgroundPlaybackCPU"
        case .foregroundCPU: "ForegroundCPU"
        case .playbackStartup: "PlaybackStartup"
        case .lyricLoad: "LyricLoad"
        case .tabSwitch: "TabSwitch"
        case .artworkLoad: "ArtworkLoad"
        case .mainThreadOperation: "MainThreadOperation"
        case .persistenceWrite: "PersistenceWrite"
        case .startupDeferredWork: "StartupDeferredWork"
        }
    }
}

enum MetricProvenance: String, Codable, Sendable {
    case measured
    case estimated
    case unavailable
}

struct MetricSummary: Equatable, Codable, Sendable {
    var count = 0
    var last: Double = 0
    var minimum: Double = .infinity
    var maximum: Double = 0
    var total: Double = 0
    var provenance: MetricProvenance = .unavailable

    var mean: Double { count > 0 ? total / Double(count) : 0 }

    mutating func add(_ value: Double, provenance: MetricProvenance) {
        count += 1
        last = value
        minimum = min(minimum, value)
        maximum = max(maximum, value)
        total += value
        self.provenance = provenance
    }
}

struct PerformanceInterval: Sendable {
    let metric: PerformanceMetric
    let startedAt: TimeInterval
    fileprivate let signpost: OSSignpostIntervalState
}

final class PerformanceMonitor: Sendable {
    static let subsystem = "com.opentune.ios.performance"

    private let summaries = OSAllocatedUnfairLock(initialState: [PerformanceMetric: MetricSummary]())
    private let signposter = OSSignposter(subsystem: PerformanceMonitor.subsystem, category: .pointsOfInterest)
    private let clock: any PerformanceClock
    private let recorded = OSAllocatedUnfairLock<(@Sendable (PerformanceMetric, Double) -> Void)?>(initialState: nil)

    init(clock: any PerformanceClock = SystemPerformanceClock()) {
        self.clock = clock
    }

    var onRecord: (@Sendable (_ metric: PerformanceMetric, _ value: Double) -> Void)? {
        get { recorded.withLock { $0 } }
        set { recorded.withLock { $0 = newValue } }
    }

    func begin(_ metric: PerformanceMetric) -> PerformanceInterval {
        let state = signposter.beginInterval(metric.signpostName, id: signposter.makeSignpostID())
        return PerformanceInterval(metric: metric, startedAt: clock.now, signpost: state)
    }

    @discardableResult
    func end(_ interval: PerformanceInterval) -> Double {
        signposter.endInterval(interval.metric.signpostName, interval.signpost)
        let milliseconds = max(0, clock.now - interval.startedAt) * 1_000
        record(interval.metric, value: milliseconds)
        return milliseconds
    }

    func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }

    func record(_ metric: PerformanceMetric, value: Double, provenance: MetricProvenance = .measured) {
        guard value.isFinite, value >= 0 else { return }
        summaries.withLock { $0[metric, default: MetricSummary()].add(value, provenance: provenance) }
        if provenance == .measured { onRecord?(metric, value) }
    }

    func summary(for metric: PerformanceMetric) -> MetricSummary {
        summaries.withLock { $0[metric] ?? MetricSummary() }
    }

    func allSummaries() -> [PerformanceMetric: MetricSummary] {
        summaries.withLock { $0 }
    }
}
