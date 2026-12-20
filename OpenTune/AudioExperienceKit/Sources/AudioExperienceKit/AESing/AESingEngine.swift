import Foundation
import AVFoundation

/// Public facade for the Listenify real-time Sing engine.
/// The host application owns one shared instance and injects its model directory and legacy bridge.
@MainActor
public final class AESingEngine {
    public static let shared = AESingEngine()

    public private(set) var configuration: AESingEngineConfiguration
    public let modelManager: AESingModelManager
    public let inference: AESingInferenceEngine
    public let diagnostics: AESingDiagnostics
    public let quality: AESingQualityManager
    public let resources: AESingResourceManager
    public let sessions: AESingSessionManager
    public let realtime: AESingRealtimeBackend
    public let legacy: AESingLegacyAdapter
    public let backendCoordinator: AESingBackendCoordinator
    public let playback: AESingPlaybackCoordinator
    public let latency: AESingLatencyManager
    public private(set) var isEnabled = false
    public private(set) var isPrepared = false
    public private(set) var vocalIntensity: Double = 1.0
    private var prepareTask: Task<Bool, Never>?

    public init(configuration: AESingEngineConfiguration = AESingEngineConfiguration()) {
        self.configuration = configuration
        let diagnostics = AESingDiagnostics()
        let modelManager = AESingModelManager(modelsDirectory: configuration.modelsDirectory)
        let inference = AESingInferenceEngine(model: configuration.model)
        let quality = AESingQualityManager(profile: configuration.defaultQuality)
        let resources = AESingResourceManager()
        let realtime = AESingRealtimeBackend(
            configuration: configuration, modelManager: modelManager, inference: inference,
            diagnostics: diagnostics, quality: quality, resources: resources
        )
        let legacy = AESingLegacyAdapter()
        self.modelManager = modelManager
        self.inference = inference
        self.diagnostics = diagnostics
        self.quality = quality
        self.resources = resources
        self.sessions = AESingSessionManager()
        self.realtime = realtime
        self.legacy = legacy
        self.backendCoordinator = AESingBackendCoordinator(
            selected: configuration.defaultBackend, realtime: realtime, legacy: legacy
        )
        self.playback = AESingPlaybackCoordinator()
        self.latency = AESingLatencyManager(sampleRate: configuration.model.sampleRate)
    }

    /// Injects app paths and the legacy Sing bridge without making AudioExperienceKit depend on app code.
    public func configure(
        modelsDirectory: URL?,
        legacyBridge: AESingLegacyBridge? = nil,
        originalRingCapacityFrames: Int? = nil,
        processedRingCapacityFrames: Int? = nil
    ) {
        var updated = configuration
        updated.modelsDirectory = modelsDirectory
        if let originalRingCapacityFrames {
            updated.originalRingCapacityFrames = max(updated.model.segmentSamples, originalRingCapacityFrames)
        }
        if let processedRingCapacityFrames {
            updated.processedRingCapacityFrames = max(updated.model.segmentSamples, processedRingCapacityFrames)
        }
        configuration = updated
        modelManager.configure(modelsDirectory: modelsDirectory)
        legacy.configure(legacyBridge)
        realtime.updateConfiguration(configuration)
    }

    @discardableResult
    public func prepareModel() async -> Bool {
        guard modelManager.isModelAvailable() else {
            isPrepared = false
            return false
        }
        do {
            try await realtime.prepare()
            isPrepared = true
            return true
        } catch {
            isPrepared = false
            diagnostics.recordError(error.localizedDescription)
            return false
        }
    }

    public func enable() {
        isEnabled = true
    }

    public func disable() {
        isEnabled = false
        playback.stop()
    }

    public func setVocalIntensity(_ value: Double) {
        let clamped = max(0, min(1, value))
        vocalIntensity = clamped
        playback.setVocalIntensity(Float(clamped))
    }

    public func setQuality(_ profile: AESingQualityProfile) {
        let changed = profile != quality.requestedProfile
        quality.setProfile(profile)
        diagnostics.setQuality(profile)
        if changed, inference.isLoaded {
            Task { try? await realtime.reloadInferenceIfNeeded() }
        }
    }

    public func setBackend(_ backend: AESingBackendKind) {
        backendCoordinator.selectBackend(backend)
        diagnostics.setBackend(backend)
    }

    public func updateThermalPressure(_ pressure: AESingThermalPressure) {
        resources.updateThermalPressure(pressure)
    }

    public func updateLowPowerMode(_ enabled: Bool) {
        resources.updateLowPowerMode(enabled)
    }

    /// Creates and tracks a new real-time session. Any older session is cancelled first; stale results
    /// belong to discarded rings and can never enter the new playback pipeline.
    public func startRealtimePlayback(
        audioURL: URL,
        videoId: String,
        startSeconds: Double,
        vocalIntensity: Double? = nil,
        qualityProfile: AESingQualityProfile? = nil
    ) async throws -> AESingRealtimePlayback {
        if let qualityProfile { setQuality(qualityProfile) }
        let sessionID = sessions.beginSession()
        let intensity = Float(vocalIntensity ?? self.vocalIntensity)
        let session = AESingSessionDescriptor(
            sessionID: sessionID, videoId: videoId, audioURL: audioURL,
            startSeconds: max(0, startSeconds), vocalIntensity: intensity,
            quality: quality.profile
        )
        playback.stop()
        latency.noteActivation(session: sessionID, startedAt: Date.timeIntervalSinceReferenceDate)
        do {
            let activation = try await backendCoordinator.activate(session: session)
            switch activation {
            case .realtime(let playbackSource):
                playback.attach(playbackSource)
                playbackSource.setVocalIntensity(Float(vocalIntensity ?? self.vocalIntensity))
                return playbackSource
            case .legacy:
                sessions.endSession(sessionID)
                throw AESingEngineError.engineUnavailable
            }
        } catch {
            sessions.endSession(sessionID)
            diagnostics.recordError(error.localizedDescription)
            throw error
        }
    }

    public func stopRealtimePlayback() {
        if let id = playback.activeSessionID {
            sessions.endSession(id)
            latency.clear(session: id)
        }
        playback.stop()
        if let id = sessions.activeSessionID {
            sessions.endSession(id)
        }
    }

    public func releaseResources() {
        if let id = playback.activeSessionID { sessions.endSession(id) }
        playback.stop()
        realtime.releaseResources()
        isPrepared = false
    }

    public func diagnosticsSnapshot() -> AESingDiagnosticsSnapshot {
        let utilization = playback.bufferUtilization
        return diagnostics.snapshot(
            underruns: playback.underrunCount,
            inputUtilization: utilization?.input,
            outputUtilization: utilization?.output,
            thermalState: resources.thermalPressure.rawValue
        )
    }

    @discardableResult
    public func runComputeUnitBenchmark() async -> [String: Double] {
        await realtime.benchmarkComputeUnits()
    }
}
