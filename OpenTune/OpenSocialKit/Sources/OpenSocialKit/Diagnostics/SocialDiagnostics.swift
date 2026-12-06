import Foundation

/// Immutable point-in-time snapshot of OpenSocialKit runtime diagnostics.
public struct SocialDiagnosticsSnapshot: Sendable, Hashable {
    public var configurationStateDescription: String
    public var firestoreReads: Int64
    public var firestoreWrites: Int64
    public var rtdbReads: Int64
    public var rtdbWrites: Int64
    public var activeListenerCount: Int
    public var activeListenerScopes: [String: Int]
    public var lastSyncDriftMs: Double?
    public var maxObservedSyncDriftMs: Double
    public var averageSyncDriftMs: Double?
    public var syncDriftSampleCount: Int
    public var capturedAt: Date

    public init(
        configurationStateDescription: String = "unconfigured",
        firestoreReads: Int64 = 0,
        firestoreWrites: Int64 = 0,
        rtdbReads: Int64 = 0,
        rtdbWrites: Int64 = 0,
        activeListenerCount: Int = 0,
        activeListenerScopes: [String: Int] = [:],
        lastSyncDriftMs: Double? = nil,
        maxObservedSyncDriftMs: Double = 0,
        averageSyncDriftMs: Double? = nil,
        syncDriftSampleCount: Int = 0,
        capturedAt: Date = Date()
    ) {
        self.configurationStateDescription = configurationStateDescription
        self.firestoreReads = firestoreReads
        self.firestoreWrites = firestoreWrites
        self.rtdbReads = rtdbReads
        self.rtdbWrites = rtdbWrites
        self.activeListenerCount = activeListenerCount
        self.activeListenerScopes = activeListenerScopes
        self.lastSyncDriftMs = lastSyncDriftMs
        self.maxObservedSyncDriftMs = maxObservedSyncDriftMs
        self.averageSyncDriftMs = averageSyncDriftMs
        self.syncDriftSampleCount = syncDriftSampleCount
        self.capturedAt = capturedAt
    }
}

/// Thread-safe telemetry collector for Firebase read/write counts, listener health, and sync drift.
public actor SocialDiagnostics {
    public static let shared = SocialDiagnostics()

    private var configurationStateDescription: String = "unconfigured"
    private var firestoreReads: Int64 = 0
    private var firestoreWrites: Int64 = 0
    private var rtdbReads: Int64 = 0
    private var rtdbWrites: Int64 = 0
    private var activeListenerScopes: [String: Int] = [:]
    private var lastSyncDriftMs: Double?
    private var maxObservedSyncDriftMs: Double = 0
    private var totalAbsSyncDriftMs: Double = 0
    private var syncDriftSampleCount: Int = 0

    public init() {}

    public func setConfigurationStateDescription(_ description: String) {
        configurationStateDescription = description
    }

    public func recordFirestoreRead(count: Int64 = 1) {
        firestoreReads += max(0, count)
    }

    public func recordFirestoreWrite(count: Int64 = 1) {
        firestoreWrites += max(0, count)
    }

    public func recordRTDBRead(count: Int64 = 1) {
        rtdbReads += max(0, count)
    }

    public func recordRTDBWrite(count: Int64 = 1) {
        rtdbWrites += max(0, count)
    }

    public func updateListenerScopes(_ scopes: [String: Int]) {
        activeListenerScopes = scopes
    }

    public func recordSyncDrift(milliseconds driftMs: Double) {
        let absDrift = abs(driftMs)
        lastSyncDriftMs = driftMs
        if absDrift > maxObservedSyncDriftMs {
            maxObservedSyncDriftMs = absDrift
        }
        totalAbsSyncDriftMs += absDrift
        syncDriftSampleCount += 1
    }

    public func snapshot() -> SocialDiagnosticsSnapshot {
        let totalListeners = activeListenerScopes.values.reduce(0, +)
        let averageDrift: Double? = syncDriftSampleCount > 0
            ? totalAbsSyncDriftMs / Double(syncDriftSampleCount)
            : nil
        return SocialDiagnosticsSnapshot(
            configurationStateDescription: configurationStateDescription,
            firestoreReads: firestoreReads,
            firestoreWrites: firestoreWrites,
            rtdbReads: rtdbReads,
            rtdbWrites: rtdbWrites,
            activeListenerCount: totalListeners,
            activeListenerScopes: activeListenerScopes,
            lastSyncDriftMs: lastSyncDriftMs,
            maxObservedSyncDriftMs: maxObservedSyncDriftMs,
            averageSyncDriftMs: averageDrift,
            syncDriftSampleCount: syncDriftSampleCount,
            capturedAt: Date()
        )
    }

    public func resetCounters() {
        firestoreReads = 0
        firestoreWrites = 0
        rtdbReads = 0
        rtdbWrites = 0
        lastSyncDriftMs = nil
        maxObservedSyncDriftMs = 0
        totalAbsSyncDriftMs = 0
        syncDriftSampleCount = 0
    }
}
