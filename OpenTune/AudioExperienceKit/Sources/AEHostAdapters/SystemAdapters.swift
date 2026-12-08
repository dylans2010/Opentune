import Foundation
import AEFoundation
import AEOptimization
import AEPersistence
import AEStudio
import AEIntelligence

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

public protocol AEBackgroundTaskScheduling: Sendable {
    func scheduleOptimization(earliest: Date) async -> Bool
    func cancelScheduledOptimization() async
}

public struct AEBackgroundUpdateAdapter: Sendable {
    private let scheduler: (any AEBackgroundTaskScheduling)?

    public init(scheduler: (any AEBackgroundTaskScheduling)? = nil) {
        self.scheduler = scheduler
    }

    public var isAvailable: Bool { scheduler != nil }

    public func schedule(earliest: Date = Date()) async -> Bool {
        guard let scheduler else { return false }
        return await scheduler.scheduleOptimization(earliest: earliest)
    }

    public func cancel() async {
        await scheduler?.cancelScheduledOptimization()
    }
}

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

public protocol AELiveRadioProcessing: Sendable {
    func ingest(_ samples: [Float], sampleRate: Double) async -> AELiveRadioSnapshot
    func reset() async
}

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

    public func payloadSize(of recipe: AEMixRecipe) throws(AEError) -> Int {
        try encoded(recipe).count
    }
}
