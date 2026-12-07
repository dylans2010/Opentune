import Foundation
import AEFoundation
import AEIntelligence
import AEOptimization
import AEPersistence

/// The host-facing background optimization scheduler.
///
/// It owns the persistent queue, applies thermal/power policy, and drains optimization jobs with the
/// production runner unless the host injects its own.
public actor AELibraryScheduler {
    public struct Status: Codable, Sendable, Hashable {
        public var queue: AEQueueStatus
        public var totalCompleted: Int
        public var totalFailed: Int
        public var governorSummary: String
        public var governorAction: String
        public var isRunning: Bool

        public init(
            queue: AEQueueStatus,
            totalCompleted: Int,
            totalFailed: Int,
            governorSummary: String,
            governorAction: String,
            isRunning: Bool
        ) {
            self.queue = queue
            self.totalCompleted = totalCompleted
            self.totalFailed = totalFailed
            self.governorSummary = governorSummary
            self.governorAction = governorAction
            self.isRunning = isRunning
        }
    }

    public nonisolated let persistence: AEPersistenceStore
    public nonisolated let queue: PersistentDeduplicatedQueue
    private let worker: AEIncrementalOptimizationWorker
    private let governor: ThermalBatteryGovernor
    private let configuration: AEConfiguration
    private var isRunning = false

    public init(
        root: URL,
        configuration: AEConfiguration = .default,
        governor: ThermalBatteryGovernor = ThermalBatteryGovernor(),
        runner: (any AEScheduledJobRunner)? = nil,
        maximumAttempts: Int = 5
    ) async throws(AEError) {
        let store = try AEPersistenceStore(root: root)
        persistence = store
        self.configuration = configuration
        self.governor = governor
        let catalog = await store.catalog
        let queue = PersistentDeduplicatedQueue(
            catalog: catalog,
            maximumAttempts: maximumAttempts
        )
        self.queue = queue
        let resolvedRunner: any AEScheduledJobRunner = runner ?? AEOptimizationJobRunner(catalog: catalog)
        worker = AEIncrementalOptimizationWorker(queue: queue, governor: governor, runner: resolvedRunner)
    }

    /// Recovers stale claims and runs one bounded drain pass. Safe to call on launch and on BGTask.
    @discardableResult
    public func start(maximumJobs: Int = 8, now: Date = Date()) async -> AEWorkerRunSummary {
        isRunning = true
        defer { isRunning = false }
        _ = try? await queue.recoverClaims(olderThan: 0, now: now)
        return await worker.drain(maximumJobs: maximumJobs, now: now)
    }

    @discardableResult
    public func enqueueOptimization(
        for track: AETrackDescriptor,
        intelligence: AEMusicalIntelligence? = nil,
        trigger: AESchedulerTrigger = .userInitiated,
        now: Date = Date()
    ) async throws(AEError) -> Int64 {
        let payload = AEOptimizationJobPayload(
            track: track,
            intelligence: intelligence,
            configuration: configuration,
            environment: environment()
        )
        let identity = track.provenance?.sourceDigest.isEmpty == false
            ? track.provenance?.sourceDigest ?? track.id
            : track.id
        return try await queue.enqueue(
            kind: .optimization,
            tier: AEPriorityTier.resolve(trigger: trigger),
            payload: try payload.encoded(),
            dedupeKey: "optimization:\(identity)",
            now: now
        )
    }

    @discardableResult
    public func enqueue(
        tracks: [AETrackDescriptor],
        trigger: AESchedulerTrigger = .remainingLibrary,
        now: Date = Date()
    ) async -> Int {
        var count = 0
        for track in tracks {
            if (try? await enqueueOptimization(for: track, trigger: trigger, now: now)) != nil {
                count += 1
            }
        }
        return count
    }

    public func pause() async { await worker.pause() }
    public func resume() async { await worker.resume() }
    @discardableResult
    public func retryFailed(now: Date = Date()) async throws(AEError) -> Int {
        try await worker.retryFailed(now: now)
    }

    public func status() async throws(AEError) -> Status {
        let queueStatus = try await queue.status()
        let decision = governor.decision()
        return Status(
            queue: queueStatus,
            totalCompleted: await worker.totalCompleted,
            totalFailed: await worker.totalFailed,
            governorSummary: decision.summary,
            governorAction: decision.action.rawValue,
            isRunning: isRunning
        )
    }

    /// Builds the optimization environment from the governor snapshot.
    public func environment() -> AEOptimizationEnvironment {
        let snapshot = governor.snapshot()
        return AEOptimizationEnvironment(
            thermal: snapshot.thermal,
            isLowPowerMode: snapshot.isLowPowerMode,
            batteryLevel: snapshot.batteryLevel,
            isCharging: snapshot.isCharging,
            freeDiskBytes: snapshot.freeDiskBytes
        )
    }
}
