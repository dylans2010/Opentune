import Foundation
import AEFoundation

/// The diagnostics façade consumed by the host app and the CLI.
///
/// Memory is bounded: events and telemetry snapshots are capped, and the oldest entries are
/// dropped first. All methods are safe to call from any task; the actor serializes mutation.
public actor AEDiagnosticsCenter {
    private var events: [AEDiagnosticEvent] = []
    private let eventCapacity: Int
    private let drainer: AELockFreeTelemetryDrainer
    private var lastDrain: AETelemetryDrain?

    public init(eventCapacity: Int = 512, snapshotCapacity: Int = 128) {
        self.eventCapacity = max(1, eventCapacity)
        drainer = AELockFreeTelemetryDrainer(capacity: snapshotCapacity)
    }

    // MARK: Events

    public func record(_ event: AEDiagnosticEvent) {
        events.append(event)
        if events.count > eventCapacity {
            events.removeFirst(events.count - eventCapacity)
        }
    }

    public func record(
        level: AEDiagnosticEvent.Level,
        subsystem: String,
        message: String,
        fields: [String: String] = [:]
    ) {
        record(
            AEDiagnosticEvent(
                level: level,
                subsystem: subsystem,
                message: message,
                fields: fields
            )
        )
    }

    /// Most recent events, oldest first. `limit` is clamped to what is retained.
    public func recentEvents(limit: Int = 100) -> [AEDiagnosticEvent] {
        guard limit > 0 else { return [] }
        return Array(events.suffix(min(limit, events.count)))
    }

    public func eventCount() -> Int { events.count }

    // MARK: Telemetry

    @discardableResult
    public func record(snapshot: AERealtimeTelemetry) -> AETelemetryDrain {
        let drain = drainer.drain(snapshot: snapshot)
        lastDrain = drain
        return drain
    }

    /// Reads the runtime's atomic counters without appending a snapshot.
    @discardableResult
    public func drainTelemetry() -> AETelemetryDrain {
        let drain = drainer.drain()
        lastDrain = drain
        return drain
    }

    public func telemetry() -> AERealtimeTelemetry? {
        drainer.latestSnapshot()
    }

    public func latencyHistogram() -> AELatencyHistogram {
        drainer.histogram()
    }

    // MARK: Export

    /// Writes a privacy-safe directory bundle. The destination must not exist.
    public func export(
        to directory: URL,
        capabilities: AECapabilityMatrix = AECapabilityMatrix(),
        storage: AEStorageReport = AEStorageReport(),
        graph: AEDiagnosticGraphSnapshot? = nil,
        redaction: AEDiagnosticRedactionPolicy = .default
    ) throws(AEError) -> AEDiagnosticBundle {
        let drain = drainTelemetry()
        return try PrivacySafeDiagnosticBundleExporter.export(
            to: directory,
            events: events,
            telemetry: drain.latestTelemetry,
            watchdog: drain,
            latency: drainer.histogram(),
            capabilities: capabilities,
            storage: storage,
            graph: graph,
            redaction: redaction
        )
    }

    // MARK: Lifecycle

    public func reset() {
        events.removeAll(keepingCapacity: true)
        drainer.reset()
        lastDrain = nil
    }

    public static var versionSummary: String {
        AEVersionInfo.summary
    }
}
