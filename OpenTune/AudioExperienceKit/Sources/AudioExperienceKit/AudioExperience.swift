import Foundation

import AEDiagnostics
import AECodec
import AEHardware
import AEIntelligence
import AEOptimization
import AEPersistence
import AEPlayback
import AEScheduler
import AESpatial
import AEStudio

/// The primary SDK entry point.
///
/// One `AudioExperience` owns exactly one playback host, one analysis engine, one separation
/// orchestrator and one persistence store. Hosts must not construct competing instances.
public actor AudioExperience {

    // MARK: Identity

    public nonisolated static var technologyName: String { AudioExperienceBrand.technologyName }

    // MARK: Subsystems

    public private(set) var configuration: AEConfiguration
    public nonisolated let hostBridge: any AEHostBridge
    public nonisolated let playback: AEPlaybackEngine
    public nonisolated let intelligence: AEIntelligenceEngine
    public nonisolated let optimization: AEOptimizationEngine
    public nonisolated let converter: AEConversionEngine
    public nonisolated let hardware: AEHardwareObserver
    public nonisolated let diagnostics: AEDiagnosticsCenter
    public nonisolated let spatial: AESpatialEngine
    public nonisolated let studio: AEStudioController
    public nonisolated let storageRoot: URL?
    public nonisolated let persistence: AEPersistenceStore?
    public nonisolated let scheduler: AELibraryScheduler?
    private var sampleRateHint: Double = 48_000

    private init(
        configuration: AEConfiguration,
        hostBridge: any AEHostBridge,
        storageRoot: URL?,
        persistence: AEPersistenceStore?,
        scheduler: AELibraryScheduler?
    ) {
        self.configuration = configuration
        self.hostBridge = hostBridge
        self.storageRoot = storageRoot
        self.persistence = persistence
        self.scheduler = scheduler
        playback = AEPlaybackEngine()
        intelligence = AEIntelligenceEngine(
            configuration: AEIntelligenceEngine.Configuration(
                enableChords: configuration.intelligence.harmonicAnalysis
            )
        )
        optimization = AEOptimizationEngine()
        converter = AEConversionEngine()
        hardware = AEHardwareObserver(
            configuration: AEHardwareConfiguration(
                enableRateMatching: configuration.hardware.isRateMatchingEnabled,
                enableExclusiveAccess: configuration.hardware.isHogModeEnabled,
                enableHeadTracking: configuration.hardware.isHeadTrackingEnabled
            )
        )
        diagnostics = AEDiagnosticsCenter()
        spatial = AESpatialEngine()
        studio = AEStudioController(
            presetDirectory: storageRoot?.appendingPathComponent("MixPresets", isDirectory: true)
        )
    }

    /// Initializes the SDK. `storageRoot` should be the host's `Application Support/OpenTune/AudioExperience`.
    ///
    /// When a storage root is supplied, a single `AEPersistenceStore` and its scheduler are created.
    /// The SDK never creates a second store on the same files.
    public static func initialize(
        configuration: AEConfiguration = .default,
        hostBridge: any AEHostBridge = AEDefaultHostBridge(),
        storageRoot: URL? = nil
    ) async throws(AEError) -> AudioExperience {
        if let storageRoot {
            do {
                try FileManager.default.createDirectory(at: storageRoot, withIntermediateDirectories: true)
            } catch {
                throw .io("Unable to create the Audio Experience storage root.", url: storageRoot)
            }
            let created = try await AELibraryScheduler(root: storageRoot, configuration: configuration)
            return AudioExperience(
                configuration: configuration,
                hostBridge: hostBridge,
                storageRoot: storageRoot,
                persistence: created.persistence,
                scheduler: created
            )
        }
        return AudioExperience(
            configuration: configuration,
            hostBridge: hostBridge,
            storageRoot: nil,
            persistence: nil,
            scheduler: nil
        )
    }

    // MARK: Configuration

    public func applyConfiguration(_ configuration: AEConfiguration) async throws(AEError) {
        self.configuration = configuration
        try await playback.applyConfiguration(configuration.dspConfiguration)
        await diagnostics.record(
            level: .info,
            subsystem: "configuration",
            message: "Configuration applied.",
            fields: ["profile": configuration.profile.rawValue, "mode": configuration.mode.rawValue]
        )
    }

    // MARK: Source inspection

    /// Inspects a local source without decoding the whole file.
    public func inspectSource(at url: URL) async throws(AEError) -> AESourceInspectionReport {
        try await converter.inspect(url)
    }

    /// Current playback sample rate, used for frame/seconds conversion.
    public func playbackSampleRate() -> Double { sampleRateHint }

    func setPlaybackSampleRate(_ rate: Double) {
        guard rate >= 8_000 else { return }
        sampleRateHint = rate
    }

    /// The truthful capability matrix for a source in this environment.
    public func capabilities(for source: AESourceDescriptor?) async -> AECapabilityMatrix {
        var matrix = AECapabilityMatrix()
        let codec = AECodecCapabilities.current
        matrix.decodeAELC = codec.decodeAELC
        matrix.encodeAELC = codec.encodeAELC
        matrix.decodeALAC = codec.decodeALAC
        matrix.decodeFLAC = codec.decodeFLAC
        matrix.decodePCM = codec.decodePCM
        matrix.decodeLossy = codec.decodeLossy
        matrix.containerRead = true
        matrix.containerWrite = true
        matrix.fecRecovery = true
        matrix.hoaRendering = true
        matrix.binauralRendering = true
        matrix.offlineRendering = true
        matrix.mirAnalysis = configuration.intelligence.automaticAnalysis
        matrix.optimizationScheduling = configuration.optimization.isSchedulerEnabled
        matrix.stemSeparation = false
        matrix.nativeStems = source?.hasNativeStems ?? false
        matrix.nativeSpatialObjects = source?.hasNativeObjects ?? false
        if let route = await hardware.currentRoute() {
            matrix.hardwareRouteKnown = true
            matrix.headTracking = await hardware.headTrackingAvailability().isAvailable
            matrix.hardwareRateMatch = route.transport == .usbDAC || route.transport == .thunderbolt
            matrix.exclusiveHogMode = matrix.hardwareRateMatch
            if route.transport.isWireless {
                matrix.limitations.append("The current output is wireless; the OS/transport may compress or resample audio.")
            }
            if route.nominalSampleRate > 0, let sourceRate = source?.sampleRate, sourceRate != route.nominalSampleRate {
                matrix.limitations.append("Source and output sample rates differ; resampling is required for this route.")
            }
        } else {
            matrix.limitations.append("No audio output route could be determined.")
        }
        if source?.isLossy == true {
            matrix.limitations.append("The source is lossy; lossless processing cannot restore missing audio.")
        }
        return matrix
    }

    /// Releases subsystem resources. The host calls this when tearing down its audio session.
    public func shutdown() async {
        await playback.stop()
        await scheduler?.pause()
        await hardware.stopMonitoring()
        await persistence?.close()
    }
}

// MARK: - Source descriptor

/// A lightweight source description used for capability resolution before decoding.
public struct AESourceDescriptor: Codable, Sendable, Hashable {
    public var container: String
    public var codec: String
    public var sampleRate: Double
    public var bitDepth: Int
    public var channelCount: Int
    public var isLossy: Bool
    public var hasNativeStems: Bool
    public var hasNativeObjects: Bool

    public init(
        container: String,
        codec: String,
        sampleRate: Double,
        bitDepth: Int,
        channelCount: Int,
        isLossy: Bool = false,
        hasNativeStems: Bool = false,
        hasNativeObjects: Bool = false
    ) {
        self.container = container
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channelCount = channelCount
        self.isLossy = isLossy
        self.hasNativeStems = hasNativeStems
        self.hasNativeObjects = hasNativeObjects
    }

    public init(report: AESourceInspectionReport) {
        self.init(
            container: report.kind.rawValue,
            codec: report.format?.codec ?? report.provenance?.sourceCodec ?? "unknown",
            sampleRate: report.format?.sampleRate ?? report.provenance?.sampleRate ?? 0,
            bitDepth: report.format?.sampleFormat.bitDepth ?? report.provenance?.bitDepth ?? 0,
            channelCount: report.format?.channelCount ?? report.provenance?.channelCount ?? 0,
            isLossy: report.provenance?.isLossyOrigin ?? false,
            hasNativeStems: report.hasStems,
            hasNativeObjects: report.hasSpatialObjects
        )
    }
}
