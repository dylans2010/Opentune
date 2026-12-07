import Foundation
import AEFoundation
import AEOptimization
import AEPlayback

// MARK: - Playback host boundary

/// The narrow contract a host playback engine implements so `AEPlaybackBridge` can drive it.
///
/// This deliberately contains no concrete `AVAudioEngine`: the SDK's playback tier owns that
/// engine, and hosts that already have one adapt it here instead of starting a second graph.
public protocol AEPlaybackHosting: Sendable {
    func load(_ track: AETrackDescriptor, mode: AEProcessingMode) async throws(AEError)
    func play() async throws(AEError)
    func pause() async
    func stop() async
    func seek(toSeconds seconds: Double) async
    /// The currently truthful signal path, or `nil` before a track is loaded.
    func currentSignalPath() async -> AESignalPathReport?
    /// Real-time telemetry produced by the render callback.
    var telemetry: AsyncStream<AERealtimeTelemetry> { get async }
}

/// Commands a host UI can send through the bridge without knowing the engine.
public enum AEPlaybackCommand: Sendable, Hashable {
    case play
    case pause
    case stop
    case seek(Double)
    case setMode(AEProcessingMode)
}

/// Coordinates a host playback engine and the SDK's host bridge.
///
/// The bridge owns no audio itself. It forwards now-playing, signal-path and optimization-state
/// changes to the host, and consumes real render telemetry. A host that has not supplied an engine
/// can use `AEPlaybackBridge`'s command methods to reach it later.
/// Supplies decoded PCM for a track. Decoding stays with the codec tier; this boundary only lets a
/// host hand the already-decoded audio to the SDK playback host.
public protocol AELoadedAudioProviding: Sendable {
    func loadedAudio(for track: AETrackDescriptor) async throws(AEError) -> AELoadedAudio
}

/// The concrete adapter over the SDK's unified playback host.
///
/// The host supplies decoded audio through `AELoadedAudioProviding`; this adapter never starts a
/// second `AVAudioEngine` and never decodes inside the playback tier.
public struct AEUnifiedHostPlaybackAdapter: AEPlaybackHosting {
    private let host: AEUnifiedPlaybackHost
    private let source: any AELoadedAudioProviding

    public init(host: AEUnifiedPlaybackHost = AEUnifiedPlaybackHost(), source: any AELoadedAudioProviding) {
        self.host = host
        self.source = source
    }

    public func load(_ track: AETrackDescriptor, mode: AEProcessingMode) async throws(AEError) {
        let audio = try await source.loadedAudio(for: track)
        await host.load(audio)
        try await host.setProcessingMode(mode)
    }

    public func play() async throws(AEError) { try await host.play() }
    public func pause() async { await host.pause() }
    public func stop() async { await host.stop() }
    public func seek(toSeconds seconds: Double) async { try? await host.seek(toSeconds: seconds) }

    public func currentSignalPath() async -> AESignalPathReport? {
        await host.buildSignalPath()
    }

    public var telemetry: AsyncStream<AERealtimeTelemetry> {
        get async { await host.telemetryStream() }
    }
}

public actor AEPlaybackBridge {
    private let host: any AEPlaybackHosting
    private let hostBridge: any AEHostBridge
    private var forwarding: Task<Void, Never>?
    public private(set) var currentTrack: AETrackDescriptor?
    public private(set) var processingMode: AEProcessingMode = .adaptive
    public private(set) var latestTelemetry: AERealtimeTelemetry?

    public init(host: any AEPlaybackHosting, hostBridge: any AEHostBridge) {
        self.host = host
        self.hostBridge = hostBridge
    }

    deinit {
        forwarding?.cancel()
    }

    /// Starts consuming the engine's telemetry stream. Safe to call more than once.
    public func startForwarding() async {
        guard forwarding == nil else { return }
        let stream = await host.telemetry
        forwarding = Task { [weak self] in
            for await telemetry in stream {
                guard let self else { break }
                await self.recordTelemetry(telemetry)
            }
        }
    }

    public func stopForwarding() {
        forwarding?.cancel()
        forwarding = nil
    }

    private func recordTelemetry(_ telemetry: AERealtimeTelemetry) {
        latestTelemetry = telemetry
    }

    // MARK: Transport

    @discardableResult
    public func load(_ track: AETrackDescriptor, mode: AEProcessingMode? = nil) async throws(AEError) -> AESignalPathReport? {
        let resolvedMode = mode ?? processingMode
        try await host.load(track, mode: resolvedMode)
        currentTrack = track
        processingMode = resolvedMode
        await hostBridge.nowPlayingDidChange(track)
        return await publishSignalPath()
    }

    public func handle(_ command: AEPlaybackCommand) async throws(AEError) {
        switch command {
        case .play:
            try await host.play()
        case .pause:
            await host.pause()
        case .stop:
            await host.stop()
        case .seek(let seconds):
            await host.seek(toSeconds: max(0, seconds))
        case .setMode(let mode):
            processingMode = mode
        }
    }

    /// Reads the engine's current signal path and forwards it to the host.
    @discardableResult
    public func publishSignalPath() async -> AESignalPathReport? {
        guard let report = await host.currentSignalPath() else { return nil }
        await hostBridge.signalPathDidChange(report)
        return report
    }

    public func reportOptimization(_ profile: AEOptimizationProfile) async {
        await hostBridge.optimizationStateDidChange(trackID: profile.trackID, state: profile.state)
    }

    public func reportFailure(trackID: String, reason: String) async {
        await hostBridge.optimizationStateDidChange(trackID: trackID, state: .failed(reason: reason))
        await hostBridge.log(
            AEDiagnosticEvent(level: .warning, subsystem: "AEHostAdapters.Playback", message: reason)
        )
    }

    public func shutdown() async {
        stopForwarding()
        await host.stop()
    }
}
