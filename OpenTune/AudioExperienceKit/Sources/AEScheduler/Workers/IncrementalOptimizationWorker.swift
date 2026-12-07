import Foundation
import AEFoundation
import AEIntelligence
import AEOptimization
import AEPersistence

// MARK: - Job payload

/// The payload of an optimization job. Stored as canonical JSON in the queue.
public struct AEOptimizationJobPayload: Codable, Sendable {
    public var track: AETrackDescriptor
    public var intelligence: AEMusicalIntelligence?
    public var configuration: AEConfiguration
    public var environment: AEOptimizationEnvironment

    public init(
        track: AETrackDescriptor,
        intelligence: AEMusicalIntelligence? = nil,
        configuration: AEConfiguration = .default,
        environment: AEOptimizationEnvironment = .standard
    ) {
        self.track = track
        self.intelligence = intelligence
        self.configuration = configuration
        self.environment = environment
    }

    public func encoded() throws(AEError) -> Data {
        do {
            return try JSONEncoder().encode(self)
        } catch {
            throw AEError(code: .invalidArgument, message: "Unable to encode the optimization job payload.", context: ["reason": "\(error)"])
        }
    }

    public static func decode(_ data: Data) throws(AEError) -> AEOptimizationJobPayload {
        do {
            return try JSONDecoder().decode(AEOptimizationJobPayload.self, from: data)
        } catch {
            throw AEError(code: .malformedContainer, message: "Unable to decode the optimization job payload.", context: ["reason": "\(error)"])
        }
    }
}

// MARK: - Runner protocol

/// A unit of background work the queue can execute. The production runner optimizes a recording;
/// tests inject a stub.
public protocol AEScheduledJobRunner: Sendable {
    func run(_ job: AECatalogQueueItem) async throws(AEError)
}

// MARK: - Production runner

/// Runs an optimization job through `AEOptimizationEngine` and stores the profile in the catalog.
public struct AEOptimizationJobRunner: AEScheduledJobRunner {
    private let engine: AEOptimizationEngine
    private let catalog: AECatalogStore?

    public init(engine: AEOptimizationEngine = AEOptimizationEngine(), catalog: AECatalogStore? = nil) {
        self.engine = engine
        self.catalog = catalog
    }

    public func run(_ job: AECatalogQueueItem) async throws(AEError) {
        guard job.kind == AEQueueJobKind.optimization.rawValue
            || job.kind == AEQueueJobKind.analysis.rawValue
        else {
            throw AEError(code: .unsupportedFormat, message: "This runner cannot execute \(job.kind) jobs.")
        }
        let payload = try AEOptimizationJobPayload.decode(job.payload)
        if Task.isCancelled { throw .cancelled() }

        let profile = try await engine.optimize(
            track: payload.track,
            intelligence: payload.intelligence,
            configuration: payload.configuration,
            environment: payload.environment
        )
        if Task.isCancelled { throw .cancelled() }

        if let catalog {
            let profileData: Data
            do {
                profileData = try JSONEncoder().encode(profile)
            } catch {
                throw AEError(code: .internalFailure, message: "Unable to encode the optimization profile.")
            }
            let state = profile.verification.state
            try await catalog.upsertTrack(
                AECatalogTrackRecord(
                    contentSHA256: profile.contentDigest,
                    trackID: profile.trackID,
                    analysisVersion: profile.metrics.analysisVersion,
                    analysisBlob: try? JSONEncoder().encode(payload.intelligence),
                    profileBlob: profileData,
                    profileState: Self.stateToken(state)
                )
            )
        }
    }

    /// A stable, human-readable token used in the catalog and in the UI.
    public static func stateToken(_ state: AEOptimizationState) -> String {
        switch state {
        case .notAnalyzed: "notAnalyzed"
        case .queued: "queued"
        case .analyzing: "analyzing"
        case .optimizing: "optimizing"
        case .optimized: "optimized"
        case .partiallySupported(_): "partiallySupported"
        case .outdated: "outdated"
        case .unsupported(_): "unsupported"
        case .failed(_): "failed"
        }
    }
}

// MARK: - Worker

/// The result of one drain pass.
public struct AEWorkerRunSummary: Codable, Sendable, Hashable {
    public var completed: Int
    public var failed: Int
    public var skippedBecauseOfGovernor: Bool
    public var governorSummary: String

    public init(completed: Int = 0, failed: Int = 0, skippedBecauseOfGovernor: Bool = false, governorSummary: String = "") {
        self.completed = completed
        self.failed = failed
        self.skippedBecauseOfGovernor = skippedBecauseOfGovernor
        self.governorSummary = governorSummary
    }
}

/// Drains the persistent queue under the thermal/battery governor.
public actor AEIncrementalOptimizationWorker {
    private let queue: PersistentDeduplicatedQueue
    private let governor: ThermalBatteryGovernor
    private let runner: any AEScheduledJobRunner
    public private(set) var totalCompleted = 0
    public private(set) var totalFailed = 0

    public init(
        queue: PersistentDeduplicatedQueue,
        governor: ThermalBatteryGovernor = ThermalBatteryGovernor(),
        runner: any AEScheduledJobRunner
    ) {
        self.queue = queue
        self.governor = governor
        self.runner = runner
    }

    /// Processes up to `maximumJobs` runnable jobs. Stops immediately when the governor defers work.
    public func drain(maximumJobs: Int = 8, now: Date = Date()) async -> AEWorkerRunSummary {
        let decision = governor.decision()
        guard decision.action == .run else {
            return AEWorkerRunSummary(
                skippedBecauseOfGovernor: true,
                governorSummary: decision.summary
            )
        }

        var completed = 0
        var failed = 0
        for _ in 0..<max(1, maximumJobs) {
            if Task.isCancelled { break }
            guard let job = try? await queue.claimNext(now: now) else { break }
            do {
                try await runner.run(job)
                try await queue.complete(id: job.id, now: now)
                completed += 1
                totalCompleted += 1
            } catch {
                let message = error.message
                _ = try? await queue.fail(id: job.id, error: message, now: now)
                failed += 1
                totalFailed += 1
            }
        }
        return AEWorkerRunSummary(
            completed: completed,
            failed: failed,
            skippedBecauseOfGovernor: false,
            governorSummary: decision.summary
        )
    }

    public func pause() async { await queue.pause() }
    public func resume() async { await queue.resume() }
    public func retryFailed(now: Date = Date()) async throws(AEError) -> Int {
        try await queue.retryFailed(now: now)
    }
}
