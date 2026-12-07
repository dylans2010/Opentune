import Foundation
import AEFoundation
import AEOptimization

// MARK: - Public controller contract

/// The playback surface exposed to hosts. All state transitions are async and typed.
public protocol AEPlaybackController: Sendable {
    var signalPathStream: AsyncStream<AESignalPathReport> { get }
    var telemetryStream: AsyncStream<AERealtimeTelemetry> { get }
    func setProcessingMode(_ mode: AEProcessingMode) async throws(AEError)
    func applyConfiguration(_ config: AEDSPConfiguration) async throws(AEError)
    func scheduleTransition(_ plan: AETransitionPlan, to nextTrack: AETrackDescriptor) async throws(AEError)
}

// MARK: - Broadcast channel

/// A small lock-protected broadcast used to expose actor-owned streams as nonisolated values.
public final class AEStreamChannel<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
    private var finished = false

    public init() {}

    public func stream() -> AsyncStream<Element> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            if finished {
                lock.unlock()
                continuation.finish()
                return
            }
            continuations[id] = continuation
            lock.unlock()
            continuation.onTermination = { @Sendable [weak self] _ in
                self?.remove(id)
            }
        }
    }

    public func yield(_ value: Element) {
        lock.lock()
        let current = continuations
        lock.unlock()
        for continuation in current.values { continuation.yield(value) }
    }

    public func finish() {
        lock.lock()
        finished = true
        let current = continuations
        continuations.removeAll()
        lock.unlock()
        for continuation in current.values { continuation.finish() }
    }

    private func remove(_ id: UUID) {
        lock.lock()
        continuations[id] = nil
        lock.unlock()
    }
}

// MARK: - Engine

/// Actor wrapper that adapts `AEUnifiedPlaybackHost` to the public contract.
public actor AEPlaybackEngine: AEPlaybackController {
    public let host: AEUnifiedPlaybackHost
    private let signalChannel = AEStreamChannel<AESignalPathReport>()
    private let telemetryChannel = AEStreamChannel<AERealtimeTelemetry>()

    public nonisolated let signalPathStream: AsyncStream<AESignalPathReport>
    public nonisolated let telemetryStream: AsyncStream<AERealtimeTelemetry>

    public init(host: AEUnifiedPlaybackHost = AEUnifiedPlaybackHost()) {
        self.host = host
        signalPathStream = signalChannel.stream()
        telemetryStream = telemetryChannel.stream()

        let signal = signalChannel
        let telemetry = telemetryChannel
        Task {
            let upstream = await host.signalPathStream()
            for await report in upstream { signal.yield(report) }
        }
        Task {
            let upstream = await host.telemetryStream()
            for await reading in upstream { telemetry.yield(reading) }
        }
    }

    deinit {
        signalChannel.finish()
        telemetryChannel.finish()
    }

    public func setProcessingMode(_ mode: AEProcessingMode) async throws(AEError) {
        try await host.setProcessingMode(mode)
    }

    public func applyConfiguration(_ config: AEDSPConfiguration) async throws(AEError) {
        try await host.applyConfiguration(config)
    }

    public func scheduleTransition(_ plan: AETransitionPlan, to nextTrack: AETrackDescriptor) async throws(AEError) {
        try await host.scheduleTransition(plan, to: nextTrack)
    }

    public func load(_ audio: AELoadedAudio) async {
        await host.load(audio)
    }

    public func loadAndPlay(_ audio: AELoadedAudio) async throws(AEError) {
        try await host.loadAndPlay(audio)
    }

    public func play() async throws(AEError) {
        try await host.play()
    }

    public func pause() async {
        await host.pause()
    }

    public func stop() async {
        await host.stop()
    }

    public func seek(toFrame frame: Int64) async throws(AEError) {
        try await host.seek(toFrame: frame)
    }

    public func renderBlock(frames: Int) async throws(AEError) -> AEIntegerPCM {
        try await host.renderBlock(frames: frames)
    }

    public func positionFrames() async -> Int64 {
        await host.positionFrames
    }

    public func signalPath(route: AEHardwareRoute? = nil) async -> AESignalPathReport {
        await host.buildSignalPath(route: route)
    }

    public func telemetry() async -> AERealtimeTelemetry {
        await host.telemetry()
    }
}
