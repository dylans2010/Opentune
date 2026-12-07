import Foundation
import AEFoundation
import CAERuntime

/// Cumulative counters read from the real-time watchdog plus the most recent telemetry snapshots.
public struct AETelemetryDrain: Codable, Sendable, Hashable {
    public var underrunCount: Int
    public var watchdogViolations: Int
    public var allocationViolations: Int
    public var lockViolations: Int
    public var latestTelemetry: AERealtimeTelemetry?
    public var snapshotCount: Int

    public init(
        underrunCount: Int = 0,
        watchdogViolations: Int = 0,
        allocationViolations: Int = 0,
        lockViolations: Int = 0,
        latestTelemetry: AERealtimeTelemetry? = nil,
        snapshotCount: Int = 0
    ) {
        self.underrunCount = underrunCount
        self.watchdogViolations = watchdogViolations
        self.allocationViolations = allocationViolations
        self.lockViolations = lockViolations
        self.latestTelemetry = latestTelemetry
        self.snapshotCount = snapshotCount
    }
}

/// Drains the C runtime's atomic counters and keeps a bounded history of render telemetry.
///
/// The watchdog counters live in `CAERuntime` and are read with plain atomic loads, so draining
/// never disturbs the audio thread. The bounded snapshot ring is guarded by a lock, but it is only
/// ever touched by the control/diagnostic thread — never from a render callback.
public final class AELockFreeTelemetryDrainer: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [AERealtimeTelemetry] = []
    private let capacity: Int
    private var baselineUnderruns: UInt64 = 0

    public init(capacity: Int = 128) {
        self.capacity = max(1, capacity)
        baselineUnderruns = ae_rt_watchdog_underruns()
    }

    /// Reads the runtime counters and optionally appends one telemetry snapshot.
    @discardableResult
    public func drain(snapshot: AERealtimeTelemetry? = nil) -> AETelemetryDrain {
        let underruns = ae_rt_watchdog_underruns()
        let violations = ae_rt_watchdog_violations()
        let allocations = ae_rt_watchdog_allocation_violations()
        let locks = ae_rt_watchdog_lock_violations()

        lock.lock()
        defer { lock.unlock() }
        if let snapshot {
            snapshots.append(snapshot)
            if snapshots.count > capacity {
                snapshots.removeFirst(snapshots.count - capacity)
            }
        }
        let delta = underruns >= baselineUnderruns ? underruns - baselineUnderruns : underruns
        let latest = snapshots.last
        return AETelemetryDrain(
            underrunCount: Int(clamping: delta),
            watchdogViolations: Int(clamping: violations),
            allocationViolations: Int(clamping: allocations),
            lockViolations: Int(clamping: locks),
            latestTelemetry: latest,
            snapshotCount: snapshots.count
        )
    }

    public func latestSnapshot() -> AERealtimeTelemetry? {
        lock.lock()
        defer { lock.unlock() }
        return snapshots.last
    }

    public func snapshotsSnapshot() -> [AERealtimeTelemetry] {
        lock.lock()
        defer { lock.unlock() }
        return snapshots
    }

    /// Aggregates recorded render times into a histogram.
    public func histogram() -> AELatencyHistogram {
        var histogram = AELatencyHistogram()
        for snapshot in snapshotsSnapshot() where snapshot.renderTimeMicroseconds >= 0 {
            histogram.record(snapshot.renderTimeMicroseconds)
        }
        return histogram
    }

    public func reset() {
        lock.lock()
        snapshots.removeAll(keepingCapacity: true)
        baselineUnderruns = ae_rt_watchdog_underruns()
        lock.unlock()
    }

    public var capacityValue: Int { capacity }
}
