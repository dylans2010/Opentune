import Foundation
import AEFoundation
import AEOptimization
import AEPersistence
import AEStudio
import AEIntelligence

// MARK: - Download optimization hook

/// The outcome of the download-time optimization hook.
///
/// A failed or skipped hook is never a download failure. The host keeps the file and can retry
/// optimization later from the scheduler.
public struct AEDownloadOptimizationOutcome: Sendable {
    public enum State: String, Sendable, Codable, Hashable {
        case optimized
        case partiallySupported
        case failed
        case skipped
    }

    public var state: State
    public var profile: AEOptimizationProfile?
    public var failureReason: String?

    public init(state: State, profile: AEOptimizationProfile? = nil, failureReason: String? = nil) {
        self.state = state
        self.profile = profile
        self.failureReason = failureReason
    }
}

/// Runs the verified optimization pipeline after a download completes.
///
/// The hook is deliberately non-throwing: the download manager must never mark a completed
/// download as failed because optional analysis could not run.
public actor AEDownloadOptimizationHook {
    private let engine: AEOptimizationEngine
    private let configuration: AEConfiguration
    private let hostBridge: any AEHostBridge

    public init(
        engine: AEOptimizationEngine = AEOptimizationEngine(),
        configuration: AEConfiguration,
        hostBridge: any AEHostBridge
    ) {
        self.engine = engine
        self.configuration = configuration
        self.hostBridge = hostBridge
    }

    public func process(
        track: AETrackDescriptor,
        intelligence: AEMusicalIntelligence?,
        environment: AEOptimizationEnvironment = .standard
    ) async -> AEDownloadOptimizationOutcome {
        guard configuration.isEnabled, configuration.optimization.optimizeDownloads else {
            return AEDownloadOptimizationOutcome(state: .skipped, failureReason: "Optimization is disabled.")
        }
        guard !track.id.isEmpty else {
            let reason = "The download has no stable track identifier."
            await hostBridge.log(AEDiagnosticEvent(level: .warning, subsystem: "DownloadHook", message: reason))
            return AEDownloadOptimizationOutcome(state: .failed, failureReason: reason)
        }

        do {
            let profile = try await engine.optimize(
                track: track,
                intelligence: intelligence,
                configuration: configuration,
                environment: environment
            )
            await hostBridge.optimizationStateDidChange(trackID: track.id, state: profile.state)
            switch profile.state {
            case .optimized:
                return AEDownloadOptimizationOutcome(state: .optimized, profile: profile)
            case .partiallySupported(let reason):
                return AEDownloadOptimizationOutcome(state: .partiallySupported, profile: profile, failureReason: reason)
            default:
                return AEDownloadOptimizationOutcome(state: .failed, profile: profile, failureReason: profile.summary)
            }
        } catch let error {
            await hostBridge.log(
                AEDiagnosticEvent(
                    level: error.code == .cancelled ? .info : .warning,
                    subsystem: "DownloadHook",
                    message: error.message
                )
            )
            return AEDownloadOptimizationOutcome(state: .failed, failureReason: error.message)
        }
    }
}

// MARK: - Background updates

/// The host's scheduler boundary (BGProcessingTask on iOS, NSBackgroundActivityScheduler on macOS).
public protocol AEBackgroundTaskScheduling: Sendable {
    /// Returns `true` when the system accepted the request.
    func scheduleOptimization(earliest: Date) async -> Bool
    func cancelScheduledOptimization() async
}

/// Bridges the SDK's optimization scheduler to the host's OS scheduler.
public struct AEBackgroundUpdateAdapter: Sendable {
    private let scheduler: (any AEBackgroundTaskScheduling)?

    public init(scheduler: (any AEBackgroundTaskScheduling)? = nil) {
        self.scheduler = scheduler
    }

    /// `false` when the host has not supplied a scheduler; the UI must not claim background work.
    public var isAvailable: Bool { scheduler != nil }

    public func schedule(earliest: Date = Date()) async -> Bool {
        guard let scheduler else { return false }
        return await scheduler.scheduleOptimization(earliest: earliest)
    }

    public func cancel() async {
        await scheduler?.cancelScheduledOptimization()
    }
}

// MARK: - Device sync

/// Exports lightweight, metadata-only sync manifests from the persistence tier.
public struct AEDeviceSyncAdapter: Sendable {
    private let store: AEPersistenceStore

    public init(store: AEPersistenceStore) {
        self.store = store
    }

    public func manifest(limit: Int = 10_000) async throws(AEError) -> AEDeviceSyncManifest {
        try await store.deviceSyncManifest(limit: limit)
    }

    public func writeManifest(to url: URL, limit: Int = 10_000) async throws(AEError) {
        let manifest = try await manifest(limit: limit)
        try manifest.write(to: url)
    }
}

// MARK: - Internet radio

/// A snapshot of live-radio processing. Absent measurements stay `nil`.
public struct AELiveRadioSnapshot: Codable, Sendable, Hashable {
    public var momentaryLUFS: Double?
    public var shortTermLUFS: Double?
    public var peakDBFS: Double?
    public var elapsedSeconds: Double
    public var appliedGainDB: Double

    public init(
        momentaryLUFS: Double? = nil,
        shortTermLUFS: Double? = nil,
        peakDBFS: Double? = nil,
        elapsedSeconds: Double = 0,
        appliedGainDB: Double = 0
    ) {
        self.momentaryLUFS = momentaryLUFS
        self.shortTermLUFS = shortTermLUFS
        self.peakDBFS = peakDBFS
        self.elapsedSeconds = elapsedSeconds
        self.appliedGainDB = appliedGainDB
    }
}

/// The bounded live-radio processor boundary, implemented by the streaming tier.
public protocol AELiveRadioProcessing: Sendable {
    func ingest(_ samples: [Float], sampleRate: Double) async -> AELiveRadioSnapshot
    func reset() async
}

/// Host adapter that exposes live-radio telemetry only when a processor is attached.
public struct AELiveRadioAdapter: Sendable {
    private let processor: (any AELiveRadioProcessing)?

    public init(processor: (any AELiveRadioProcessing)? = nil) {
        self.processor = processor
    }

    public var isAvailable: Bool { processor != nil }

    public func ingest(_ samples: [Float], sampleRate: Double) async -> AELiveRadioSnapshot? {
        await processor?.ingest(samples, sampleRate: sampleRate)
    }
}

// MARK: - OpenShare recipes

/// Exports and imports copyright-safe stem mix recipes through OpenShare.
public struct AEOpenShareRecipeAdapter: Sendable {
    public init() {}

    public func encoded(_ recipe: AEMixRecipe) throws(AEError) -> Data {
        try AEMixRecipeCodec.encode(recipe)
    }

    public func export(_ recipe: AEMixRecipe, to url: URL) throws(AEError) {
        try AEMixRecipeCodec.write(recipe, to: url)
    }

    public func importRecipe(from url: URL, matching fingerprint: String) throws(AEError) -> AEMixRecipe {
        let recipe = try AEMixRecipeCodec.read(from: url)
        return try AEMixRecipeCodec.decode(try AEMixRecipeCodec.encode(recipe), matching: fingerprint)
    }

    /// A recipe always carries settings only; this returns the exact byte count of the payload.
    public func payloadSize(of recipe: AEMixRecipe) throws(AEError) -> Int {
        try encoded(recipe).count
    }
}
