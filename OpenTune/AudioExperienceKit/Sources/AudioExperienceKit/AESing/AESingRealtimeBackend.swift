import Foundation
import AVFoundation

public struct AESingSessionDescriptor: Sendable {
    public var sessionID: UInt64
    public var videoId: String
    public var audioURL: URL
    public var startSeconds: Double
    public var vocalIntensity: Float
    public var quality: AESingQualityProfile

    public init(sessionID: UInt64, videoId: String, audioURL: URL, startSeconds: Double,
                vocalIntensity: Float, quality: AESingQualityProfile) {
        self.sessionID = sessionID
        self.videoId = videoId
        self.audioURL = audioURL
        self.startSeconds = startSeconds
        self.vocalIntensity = vocalIntensity
        self.quality = quality
    }
}

public enum AESingActivatedBackend: Sendable {
    case realtime(AESingRealtimePlayback)
    case legacy
}

/// A live real-time playback source. The AVAudioSourceNode render callback only touches the
/// preallocated C++ rings and mixer; decoding and inference run on a background task.
public final class AESingRealtimePlayback: @unchecked Sendable {
    public let sessionID: UInt64
    public let videoId: String
    public let sampleRate: Double = 44_100
    public let sourceNode: AVAudioSourceNode
    public let outputFormat: AVAudioFormat
    public let mixer: AESingAudioMixer
    public let startSeconds: Double

    private let stream: AESingStreamProcessor
    private let diagnostics: AESingDiagnostics
    private let lock = NSLock()
    private var active = true
    private var failureHandler: (@Sendable (Error) -> Void)?

    init(
        session: AESingSessionDescriptor,
        configuration: AESingEngineConfiguration,
        inference: AESingInferenceEngine,
        diagnostics: AESingDiagnostics,
        quality: AESingQualityManager,
        resources: AESingResourceManager
    ) throws {
        guard let original = AESingRingBuffer(
            capacityFrames: configuration.originalRingCapacityFrames, channels: 2
        ), let processed = AESingRingBuffer(
            capacityFrames: configuration.processedRingCapacityFrames, channels: 4
        ), let mixer = AESingAudioMixer(
            original: original, processed: processed, sampleRate: configuration.model.sampleRate
        ), let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: configuration.model.sampleRate,
            channels: 2, interleaved: false
        ) else {
            throw AESingEngineError.engineUnavailable
        }
        self.sessionID = session.sessionID
        self.videoId = session.videoId
        self.mixer = mixer
        self.outputFormat = format
        self.startSeconds = session.startSeconds
        self.diagnostics = diagnostics
        mixer.setVocalGain(session.vocalIntensity)
        mixer.setCrossfadeMilliseconds(configuration.crossfadeMilliseconds)

        let stream = AESingStreamProcessor(
            descriptor: configuration.model,
            originalRing: original,
            processedRing: processed,
            inference: inference,
            diagnostics: diagnostics,
            quality: quality,
            resources: resources
        )
        self.stream = stream
        let renderBox = AESingRenderBox(mixer: mixer)
        self.sourceNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let left = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            renderBox.mixer.process(outputLeft: left, outputRight: right, frames: Int(frameCount))
            return noErr
        }
        stream.setFailureHandler { [weak self] error in
            self?.handleFailure(error)
        }
        do {
            try stream.start(url: session.audioURL, startSeconds: session.startSeconds)
        } catch {
            stream.cancel()
            throw error
        }
        diagnostics.noteSessionStarted()
    }

    deinit {
        stop()
    }

    public func setFailureHandler(_ handler: @escaping @Sendable (Error) -> Void) {
        lock.withLock { failureHandler = handler }
    }

    private func handleFailure(_ error: Error) {
        let handler = lock.withLock { failureHandler }
        diagnostics.recordFallback("realtime-failure: \(error.localizedDescription)")
        DispatchQueue.main.async { handler?(error) }
    }

    public func setVocalIntensity(_ value: Float) {
        diagnostics.recordSliderUpdate()
        mixer.setVocalGain(max(0, min(1, value)))
    }

    public var renderedSeconds: Double {
        Double(mixer.renderedFrames) / sampleRate
    }

    public var originalBufferedFrames: Int { mixer.original.availableFrames }

    /// Waits until the decoder has buffered a small lead of original audio so
    /// the first render callbacks after handover never underrun.
    public func waitUntilPrimed(minimumFrames: Int = 12_288, timeout: TimeInterval = 0.25) async {
        let deadline = Date().addingTimeInterval(timeout)
        while mixer.original.availableFrames < minimumFrames, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
    }

    public var isProcessedAudioActive: Bool { mixer.isProcessedAudioActive }
    public var underrunCount: Int { mixer.underrunCount }
    public var bufferUtilization: (input: Double, output: Double) { mixer.bufferUtilization }

    public func stop() {
        let shouldEnd = lock.withLock { () -> Bool in
            guard active else { return false }
            active = false
            return true
        }
        guard shouldEnd else { return }
        stream.cancel()
        diagnostics.noteSessionEnded()
    }
}

/// Holds the preallocated mixer reference for the render closure without capturing self.
private final class AESingRenderBox: @unchecked Sendable {
    let mixer: AESingAudioMixer
    init(mixer: AESingAudioMixer) { self.mixer = mixer }
}

public final class AESingSessionManager: @unchecked Sendable {
    private let lock = NSLock()
    private var nextID: UInt64 = 0
    private var currentID: UInt64?

    public init() {}

    public func beginSession() -> UInt64 {
        lock.withLock {
            nextID &+= 1
            currentID = nextID
            return nextID
        }
    }

    public func endSession(_ id: UInt64) {
        lock.withLock { if currentID == id { currentID = nil } }
    }

    public func isCurrent(_ id: UInt64) -> Bool {
        lock.withLock { currentID == id }
    }

    public var activeSessionID: UInt64? { lock.withLock { currentID } }
}

public final class AESingRealtimeBackend: @unchecked Sendable {
    public let kind: AESingBackendKind = .listenify
    public private(set) var configuration: AESingEngineConfiguration
    public let modelManager: AESingModelManager
    public let inference: AESingInferenceEngine
    public let diagnostics: AESingDiagnostics
    public let quality: AESingQualityManager
    public let resources: AESingResourceManager
    private let lock = NSLock()

    public init(
        configuration: AESingEngineConfiguration,
        modelManager: AESingModelManager,
        inference: AESingInferenceEngine,
        diagnostics: AESingDiagnostics,
        quality: AESingQualityManager,
        resources: AESingResourceManager
    ) {
        self.configuration = configuration
        self.modelManager = modelManager
        self.inference = inference
        self.diagnostics = diagnostics
        self.quality = quality
        self.resources = resources
    }

    public func updateConfiguration(_ configuration: AESingEngineConfiguration) {
        lock.withLock { self.configuration = configuration }
    }

    /// Warms the native DSP path once and reuses it across songs and activations.
    /// No third-party model is loaded, compiled or read.
    public func prepare() async throws {
        guard !inference.isLoaded else { return }
        let start = CFAbsoluteTimeGetCurrent()
        try inference.prepare()
        diagnostics.recordModelInitialization(seconds: CFAbsoluteTimeGetCurrent() - start)
    }

    public func reloadInferenceIfNeeded() async throws {
        if inference.isLoaded { inference.resetState() } else { try await prepare() }
    }

    public func activate(_ session: AESingSessionDescriptor) async throws -> AESingActivatedBackend {
        try Task.checkCancellation()
        try await prepare()
        try Task.checkCancellation()
        let playback = try AESingRealtimePlayback(
            session: session,
            configuration: configuration,
            inference: inference,
            diagnostics: diagnostics,
            quality: quality,
            resources: resources
        )
        return .realtime(playback)
    }

    /// Measures native DSP window latency on this device. The result is observed, never synthesized.
    @discardableResult
    public func benchmarkComputeUnits() async -> [String: Double] {
        let n = configuration.model.segmentSamples
        var signalL = [Float](repeating: 0, count: n)
        var signalR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(configuration.model.sampleRate)
            signalL[i] = 0.2 * sin(2 * Float.pi * 440 * t)
            signalR[i] = 0.2 * sin(2 * Float.pi * 660 * t)
        }
        var results: [String: Double] = [:]
        do {
            let timed = try inference.timedSegment(left: signalL, right: signalR)
            let ms = timed.seconds * 1000
            results["Native vDSP"] = ms
            diagnostics.recordBenchmark(computeUnits: "Native vDSP", milliseconds: ms)
        } catch {
            diagnostics.recordError(error.localizedDescription)
        }
        inference.resetState()
        return results
    }

    public func releaseResources() {
        inference.unload()
    }
}
