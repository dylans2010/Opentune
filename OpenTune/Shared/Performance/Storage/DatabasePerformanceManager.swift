import Foundation
import os

struct PersistenceOperationStatistics: Equatable, Sendable {
    var count = 0
    var failures = 0
    var totalSeconds: TimeInterval = 0
    var maxSeconds: TimeInterval = 0
    var totalBytes: Int64 = 0
    var recentSeconds: [TimeInterval] = []

    var meanSeconds: TimeInterval { count > 0 ? totalSeconds / Double(count) : 0 }

    var p95Seconds: TimeInterval {
        guard !recentSeconds.isEmpty else { return 0 }
        let sorted = recentSeconds.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.95).rounded(.down)))]
    }
}

struct WriteCoalescingWindow: Equatable, Sendable {
    var minimum: TimeInterval = 0.08
    var maximum: TimeInterval = 1.0
    var costMultiplier: Double = 4

    func delay(lastWriteDuration: TimeInterval?) -> TimeInterval {
        guard let lastWriteDuration, lastWriteDuration.isFinite, lastWriteDuration > 0 else { return minimum }
        return min(maximum, max(minimum, lastWriteDuration * costMultiplier))
    }
}

final class DatabasePerformanceManager: Sendable {
    private static let recentLimit = 64
    private let statistics = OSAllocatedUnfairLock(initialState: [String: PersistenceOperationStatistics]())
    private let slowThreshold: TimeInterval
    private let slowHandler = OSAllocatedUnfairLock<(@Sendable (String, TimeInterval) -> Void)?>(initialState: nil)

    init(slowThreshold: TimeInterval = 0.25) {
        self.slowThreshold = slowThreshold
    }

    var onSlowOperation: (@Sendable (_ store: String, _ seconds: TimeInterval) -> Void)? {
        get { slowHandler.withLock { $0 } }
        set { slowHandler.withLock { $0 = newValue } }
    }

    func record(store: String, seconds: TimeInterval, bytes: Int = 0, succeeded: Bool = true) {
        guard seconds.isFinite, seconds >= 0 else { return }
        statistics.withLock { all in
            var entry = all[store] ?? PersistenceOperationStatistics()
            entry.count += 1
            if !succeeded { entry.failures += 1 }
            entry.totalSeconds += seconds
            entry.maxSeconds = max(entry.maxSeconds, seconds)
            entry.totalBytes += Int64(bytes)
            entry.recentSeconds.append(seconds)
            if entry.recentSeconds.count > Self.recentLimit {
                entry.recentSeconds.removeFirst(entry.recentSeconds.count - Self.recentLimit)
            }
            all[store] = entry
        }
        if seconds >= slowThreshold { onSlowOperation?(store, seconds) }
    }

    func measure<T>(store: String, _ operation: () throws -> T) rethrows -> T {
        let started = DispatchTime.now().uptimeNanoseconds
        var succeeded = false
        defer {
            let elapsed = TimeInterval(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
            record(store: store, seconds: elapsed, succeeded: succeeded)
        }
        let value = try operation()
        succeeded = true
        return value
    }

    func snapshot() -> [String: PersistenceOperationStatistics] {
        statistics.withLock { $0 }
    }
}
