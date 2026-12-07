#if canImport(SwiftUI)
import Foundation
import SwiftUI
import AEFoundation
import AudioExperienceKit

/// What the current platform can actually offer.
public struct AEPlatformCapabilities: Sendable, Hashable {
    public var supportsHardwareRateMatch: Bool
    public var supportsExclusiveAccess: Bool
    public var supportsHeadTracking: Bool
    public var supportsHealthKitAudiogram: Bool
    public var isMacOS: Bool

    public init(
        supportsHardwareRateMatch: Bool = false,
        supportsExclusiveAccess: Bool = false,
        supportsHeadTracking: Bool = false,
        supportsHealthKitAudiogram: Bool = false,
        isMacOS: Bool = false
    ) {
        self.supportsHardwareRateMatch = supportsHardwareRateMatch
        self.supportsExclusiveAccess = supportsExclusiveAccess
        self.supportsHeadTracking = supportsHeadTracking
        self.supportsHealthKitAudiogram = supportsHealthKitAudiogram
        self.isMacOS = isMacOS
    }

    public static var current: AEPlatformCapabilities {
        #if os(macOS)
        return AEPlatformCapabilities(
            supportsHardwareRateMatch: true,
            supportsExclusiveAccess: true,
            supportsHeadTracking: true,
            supportsHealthKitAudiogram: false,
            isMacOS: true
        )
        #elseif os(iOS)
        return AEPlatformCapabilities(supportsHeadTracking: true, supportsHealthKitAudiogram: true)
        #else
        return AEPlatformCapabilities()
        #endif
    }
}

/// One row in the diagnostics capability audit.
public struct AECapabilityRow: Identifiable, Sendable, Hashable {
    public var id: String { label }
    public var label: String
    public var isAvailable: Bool

    public init(label: String, isAvailable: Bool) {
        self.label = label
        self.isAvailable = isAvailable
    }
}

/// Live state for every Audio Experience settings screen.
///
/// The model owns the persisted `AEConfiguration`, mirrors real SDK telemetry and exposes host
/// closures. Controls only exist for capabilities the SDK reports.
@MainActor
public final class AudioExperienceSettingsModel: ObservableObject {
    @Published public var configuration: AEConfiguration {
        didSet {
            guard configuration != oldValue else { return }
            onConfigurationChanged?(configuration)
        }
    }
    @Published public var isSDKAvailable: Bool
    @Published public var platform: AEPlatformCapabilities
    @Published public var telemetry: AERealtimeTelemetry?
    @Published public var signalPath: AESignalPathReport?
    @Published public var storage: AEStorageReport?
    @Published public var optimizationState: AEOptimizationState = .notAnalyzed
    @Published public var optimizationQueuedCount: Int = 0
    @Published public var optimizationFailedCount: Int = 0
    @Published public var routeDescription: String = "No output route detected"
    @Published public var capabilities: AECapabilityMatrix
    @Published public var headTrackingAvailable: Bool
    @Published public var hrtfProfileNames: [String]
    @Published public var headphoneProfileNames: [String]
    @Published public var lastDiagnosticMessage: String?

    public var onConfigurationChanged: (@MainActor (AEConfiguration) -> Void)?
    public var recenterHeadTracking: (@MainActor () -> Void)?
    public var refreshAnalysis: (@MainActor () -> Void)?
    public var clearDisposableCache: (@MainActor () -> Void)?
    public var exportDiagnostics: (@MainActor () -> Void)?
    public var pauseOptimization: (@MainActor () -> Void)?
    public var resumeOptimization: (@MainActor () -> Void)?
    public var retryOptimization: (@MainActor () -> Void)?
    public var optimizeLibrary: (@MainActor () -> Void)?
    public var onClearStemCache: (@MainActor () -> Void)?
    public var onRebuildMetadata: (@MainActor () -> Void)?
    public var onRecenterHeadTracking: (@MainActor () -> Void)? {
        get { recenterHeadTracking }
        set { recenterHeadTracking = newValue }
    }
    public var onPauseOptimization: (@MainActor () -> Void)? {
        get { pauseOptimization }
        set { pauseOptimization = newValue }
    }
    public var onResumeOptimization: (@MainActor () -> Void)? {
        get { resumeOptimization }
        set { resumeOptimization = newValue }
    }
    public var onRetryFailed: (@MainActor () -> Void)? {
        get { retryOptimization }
        set { retryOptimization = newValue }
    }
    public var onClearAnalysisCache: (@MainActor () -> Void)? {
        get { clearDisposableCache }
        set { clearDisposableCache = newValue }
    }
    public var onExportDiagnostics: (@MainActor () -> Void)? {
        get { exportDiagnostics }
        set { exportDiagnostics = newValue }
    }

    private let store: AEConfigurationStore?

    public init(
        configuration: AEConfiguration = .default,
        store: AEConfigurationStore? = nil,
        platform: AEPlatformCapabilities = .current,
        isSDKAvailable: Bool = false
    ) {
        self.configuration = AEConfigurationSettingsModelSanitizer.sanitize(configuration)
        self.store = store
        self.platform = platform
        self.isSDKAvailable = isSDKAvailable
        self.headTrackingAvailable = platform.supportsHeadTracking
        self.hrtfProfileNames = ["Synthetic Spherical Head"]
        self.headphoneProfileNames = ["Flat (no correction)"]
        var matrix = AECapabilityMatrix()
        matrix.hardwareRateMatch = platform.supportsHardwareRateMatch
        matrix.exclusiveHogMode = platform.supportsExclusiveAccess
        matrix.headTracking = platform.supportsHeadTracking
        self.capabilities = matrix
    }

    // MARK: Derived state

    /// Original Audio is derived from the persisted preference; there is no second source of truth.
    public var isOriginalAudio: Bool { configuration.quality.preferOriginalAudio }

    public var isProcessingEnabled: Bool {
        isSDKAvailable && configuration.isEnabled && !isOriginalAudio
    }

    public var fidelityDescription: String {
        signalPath?.fidelity.displayName ?? "Unknown"
    }

    /// Alias used by the storage section; one stored value, two consistent names.
    public var storageReport: AEStorageReport? {
        get { storage }
        set { storage = newValue }
    }

    public var versionSummary: String {
        "Audio Experience \(AEVersionInfo.sdkVersion) · \(AEVersionInfo.containerSpecVersion) · \(AEVersionInfo.codecSpecVersion)"
    }

    public var optimizationQueueSummary: String {
        if optimizationQueuedCount == 0 && optimizationFailedCount == 0 {
            return "No queued jobs"
        }
        return "\(optimizationQueuedCount) queued · \(optimizationFailedCount) failed"
    }

    public var capabilityRows: [AECapabilityRow] {
        [
            .init(label: "Lossless decode", isAvailable: capabilities.decodeAELC),
            .init(label: "Lossless encode", isAvailable: capabilities.encodeAELC),
            .init(label: "PCM (WAV/AIFF/CAF)", isAvailable: capabilities.decodePCM),
            .init(label: "ALAC", isAvailable: capabilities.decodeALAC),
            .init(label: "FLAC", isAvailable: capabilities.decodeFLAC),
            .init(label: "Lossy decode", isAvailable: capabilities.decodeLossy),
            .init(label: "FEC recovery", isAvailable: capabilities.fecRecovery),
            .init(label: "Higher-order ambisonics", isAvailable: capabilities.hoaRendering),
            .init(label: "Binaural rendering", isAvailable: capabilities.binauralRendering),
            .init(label: "Head tracking", isAvailable: capabilities.headTracking),
            .init(label: "Hardware rate matching", isAvailable: capabilities.hardwareRateMatch),
            .init(label: "Exclusive DAC access", isAvailable: capabilities.exclusiveHogMode),
            .init(label: "MIR analysis", isAvailable: capabilities.mirAnalysis),
            .init(label: "Offline rendering", isAvailable: capabilities.offlineRendering),
        ]
    }

    // MARK: Actions

    public func restoreDefaults() {
        configuration = .default
        lastDiagnosticMessage = "Settings restored to their defaults."
    }

    public func save() async {
        guard let store else { return }
        do {
            try await store.save(configuration)
        } catch {
            lastDiagnosticMessage = "Unable to save settings: \(error.message)"
        }
    }

    public func load() async {
        guard let store else { return }
        let loaded = await store.load()
        configuration = Self.sanitized(loaded)
    }

    public static func sanitized(_ configuration: AEConfiguration) -> AEConfiguration {
        AEConfigurationSettingsModelSanitizer.sanitize(configuration)
    }
}

/// Pure value clamp applied to every configuration entering the UI or storage.
enum AEConfigurationSettingsModelSanitizer {
    static func sanitize(_ input: AEConfiguration) -> AEConfiguration {
        var config = input
        config.quality.targetLUFS = min(max(config.quality.targetLUFS, -40), -5)
        config.immersive.hoaOrder = min(max(config.immersive.hoaOrder, 1), 3)
        config.immersive.spatialIntensity = min(max(config.immersive.spatialIntensity, 0), 1)
        config.immersive.heightIntensity = min(max(config.immersive.heightIntensity, 0), 1)
        config.immersive.soundstageWidth = min(max(config.immersive.soundstageWidth, 0.5), 2)
        config.immersive.distanceScale = min(max(config.immersive.distanceScale, 0.5), 2)
        config.immersive.vocalAnchor = min(max(config.immersive.vocalAnchor, 0), 1)
        config.immersive.bassAnchor = min(max(config.immersive.bassAnchor, 0), 1)
        config.optimization.maximumConcurrentJobs = min(max(config.optimization.maximumConcurrentJobs, 1), 8)
        config.optimization.lookaheadTracks = min(max(config.optimization.lookaheadTracks, 0), 20)
        config.adaptive.crossfeedAmount = min(max(config.adaptive.crossfeedAmount, 0), 1)
        config.adaptive.eqBands = config.adaptive.eqBands.map { band in
            var sanitized = band
            sanitized.frequency = min(max(band.frequency, 20), 20_000)
            sanitized.gainDB = min(max(band.gainDB, -36), 36)
            sanitized.q = min(max(band.q, 0.1), 24)
            return sanitized
        }
        return config
    }
}
#endif
