import Foundation
import AEFoundation
import AECodec
import AEDSP
import AEOptimization
import AEHardware

// MARK: - State

/// The single playback state machine. There is exactly one host per process.
public enum AEPlaybackState: Sendable, Equatable {
    case stopped
    case loading
    case ready
    case playing
    case paused
    case seeking
    case failed(reason: String)

    public var isPlaying: Bool { self == .playing }
}

/// Everything the host needs to render one item.
public struct AELoadedAudio: Sendable {
    public var pcm: AEIntegerPCM
    public var provenance: AESourceProvenance
    public var track: AETrackDescriptor
    public var decoderName: String

    public init(pcm: AEIntegerPCM, provenance: AESourceProvenance, track: AETrackDescriptor, decoderName: String = "AELC v1") {
        self.pcm = pcm
        self.provenance = provenance
        self.track = track
        self.decoderName = decoderName
    }
}

// MARK: - Host

/// The unified playback host.
///
/// The host owns position, state and the compiled processing graph. It deliberately does not start
/// its own `AVAudioEngine` inside this tier's deterministic core: the Apple runtime path is provided
/// by `AERealtimeAudioOutput` (see below), while the same `render` functions drive tests, export and
/// the offline verification tools. No analysis or stem work is ever awaited before playback starts.
public actor AEUnifiedPlaybackHost {
    public private(set) var state: AEPlaybackState = .stopped
    public private(set) var positionFrames: Int64 = 0
    public private(set) var loaded: AELoadedAudio?
    public private(set) var processingMode: AEProcessingMode
    public private(set) var configuration: AEDSPConfiguration
    public private(set) var lastSignalPath: AESignalPathReport?
    public private(set) var lastTelemetry: AERealtimeTelemetry

    private var budgetMonitor: RealTimeBudgetMonitor
    private var signalContinuations: [UUID: AsyncStream<AESignalPathReport>.Continuation] = [:]
    private var telemetryContinuations: [UUID: AsyncStream<AERealtimeTelemetry>.Continuation] = [:]
    private var bypass = OriginalAudioBypassController()
    private var pendingTransition: AETransitionPlan?
    private var pendingNextTrack: AETrackDescriptor?
    private var nextAudio: AELoadedAudio?
    private var transitionMix: AEIntegerPCM?
    private var transitionMixIndex = 0
    private var transitionNextPosition: Int64 = 0
    private var transitionCueFrame: Int64 = 0

    public init(
        processingMode: AEProcessingMode = .adaptive,
        configuration: AEDSPConfiguration = AEDSPConfiguration(),
        sampleRate: Double = 48_000
    ) {
        self.processingMode = processingMode
        self.configuration = configuration.sanitized()
        self.budgetMonitor = RealTimeBudgetMonitor(sampleRate: sampleRate, framesPerQuantum: 256)
        self.lastTelemetry = budgetMonitor.telemetry()
    }

    // MARK: Lifecycle

    public var isPlaying: Bool { state == .playing }
    public var durationFrames: Int64 { Int64(loaded?.pcm.frameCount ?? 0) }
    public var durationSeconds: Double {
        guard let loaded, loaded.pcm.format.sampleRate > 0 else { return 0 }
        return Double(loaded.pcm.frameCount) / loaded.pcm.format.sampleRate
    }
    public var positionSeconds: Double {
        guard let loaded, loaded.pcm.format.sampleRate > 0 else { return 0 }
        return Double(positionFrames) / loaded.pcm.format.sampleRate
    }

    /// Loads already-decoded PCM. The host is `ready` immediately; playback starts on `play()`.
    public func load(_ audio: AELoadedAudio) {
        loaded = audio
        positionFrames = 0
        state = .ready
        budgetMonitor.sampleRate = audio.pcm.format.sampleRate
        emitSignalPath()
    }

    /// Fast path used by the codec tier: decode is done before this call, so start is immediate.
    public func loadAndPlay(_ audio: AELoadedAudio) throws(AEError) {
        load(audio)
        try play()
    }

    public func play() throws(AEError) {
        guard loaded != nil else { throw .invalidState("No audio is loaded.") }
        guard positionFrames < durationFrames else {
            positionFrames = 0
            state = .playing
            return
        }
        state = .playing
    }

    public func pause() {
        guard state == .playing else { return }
        state = .paused
    }

    public func stop() {
        state = .stopped
        positionFrames = 0
    }

    public func seek(toFrame frame: Int64) throws(AEError) {
        guard loaded != nil else { throw .invalidState("No audio is loaded.") }
        guard frame >= 0, frame <= durationFrames else {
            throw .invalid("Seek target \(frame) is outside 0…\(durationFrames).")
        }
        positionFrames = frame
        if state == .stopped { state = .paused }
    }

    public func seek(toSeconds seconds: Double) throws(AEError) {
        guard let loaded else { throw .invalidState("No audio is loaded.") }
        let frame = Int64((max(0, seconds) * loaded.pcm.format.sampleRate).rounded())
        try seek(toFrame: min(frame, durationFrames))
    }

    // MARK: Configuration

    public func setProcessingMode(_ mode: AEProcessingMode) throws(AEError) {
        processingMode = mode
        emitSignalPath()
    }

    public func applyConfiguration(_ config: AEDSPConfiguration) throws(AEError) {
        configuration = config.sanitized()
        emitSignalPath()
    }

    /// Supplies the next deck's decoded audio. It can arrive before or after the plan.
    public func preloadNext(_ audio: AELoadedAudio) throws(AEError) {
        nextAudio = audio
        if let plan = pendingTransition { try prepareTransition(plan) }
    }

    /// Preloads the next deck and validates the transition plan against real duration/cues.
    public func scheduleTransition(_ plan: AETransitionPlan, to nextTrack: AETrackDescriptor) throws(AEError) {
        try scheduleTransition(plan, to: nextTrack, next: nil)
    }

    /// Schedules a transition and, when supplied, its already-decoded next deck.
    public func scheduleTransition(
        _ plan: AETransitionPlan,
        to nextTrack: AETrackDescriptor,
        next: AELoadedAudio?
    ) throws(AEError) {
        guard plan.crossfadeSeconds >= 0, plan.outgoingCueSeconds >= 0 else {
            throw .invalid("The transition plan contains negative cue times.")
        }
        if loaded != nil, plan.outgoingCueSeconds > durationSeconds + 0.001 {
            throw .invalid("The outgoing cue is past the end of the current item.")
        }
        pendingTransition = plan
        pendingNextTrack = nextTrack
        if let next { nextAudio = next }
        if nextAudio != nil { try prepareTransition(plan) }
    }

    /// Renders the crossfade region once, so the handoff itself is a buffer swap, not a re-render.
    private func prepareTransition(_ plan: AETransitionPlan) throws(AEError) {
        guard let current = loaded, let next = nextAudio else { return }
        guard actualFrameCountsAgree(current, next) else {
            throw .invalid("The transition decks have different channel counts or sample rates.")
        }
        let rate = current.pcm.format.sampleRate
        let cue = Int64((plan.outgoingCueSeconds * rate).rounded())
        let fadeFrames = max(1, Int((plan.crossfadeSeconds * rate).rounded()))
        guard cue >= 0, cue <= Int64(current.pcm.frameCount) else {
            throw .invalid("The outgoing cue is outside the current item.")
        }
        let incomingStart = max(0, Int64((plan.incomingCueSeconds * rate).rounded()))
        guard incomingStart <= Int64(next.pcm.frameCount) else {
            throw .invalid("The incoming cue is outside the next item.")
        }
        let frames = min(fadeFrames, current.pcm.frameCount - Int(cue), next.pcm.frameCount - Int(incomingStart))
        guard frames > 0 else {
            throw .invalid("The transition has no overlapping frames.")
        }
        let channels = current.pcm.format.channelCount
        var planes = [[Int32]](repeating: [], count: channels)
        for channel in 0..<channels {
            planes[channel].reserveCapacity(frames)
            for offset in 0..<frames {
                let progress = Double(offset) / Double(max(1, frames - 1))
                let outgoingGain = cos(progress * .pi / 2)
                let incomingGain = sin(progress * .pi / 2)
                let outgoing = Double(current.pcm.channels[channel][Int(cue) + offset])
                let incoming = Double(next.pcm.channels[channel][Int(incomingStart) + offset])
                planes[channel].append(Int32(clamping: Int64((outgoing * outgoingGain + incoming * incomingGain).rounded())))
            }
        }
        transitionMix = AEIntegerPCM(format: current.pcm.format, channels: planes)
        transitionMixIndex = 0
        transitionCueFrame = cue
        transitionNextPosition = incomingStart + Int64(frames)
        pendingTransition = plan
    }

    private func actualFrameCountsAgree(_ lhs: AELoadedAudio, _ rhs: AELoadedAudio) -> Bool {
        lhs.pcm.format.channelCount == rhs.pcm.format.channelCount
            && abs(lhs.pcm.format.sampleRate - rhs.pcm.format.sampleRate) < 0.001
    }

    public var scheduledTransition: (plan: AETransitionPlan, track: AETrackDescriptor)? {
        guard let pendingTransition, let pendingNextTrack else { return nil }
        return (pendingTransition, pendingNextTrack)
    }

    // MARK: Rendering

    /// Renders the next block. Original Audio returns the source samples unchanged (no gain).
    public func renderBlock(frames: Int) throws(AEError) -> AEIntegerPCM {
        guard let loaded else { throw .invalidState("No audio is loaded.") }
        if let mix = transitionMix, transitionMixIndex < mix.frameCount, positionFrames >= transitionCueFrame {
            let count = min(max(0, frames), mix.frameCount - transitionMixIndex)
            let slices = (0..<mix.format.channelCount).map { channel in
                Array(mix.channels[channel][transitionMixIndex..<(transitionMixIndex + count)])
            }
            transitionMixIndex += count
            positionFrames += Int64(count)
            let result = AEIntegerPCM(format: mix.format, channels: slices)
            if transitionMixIndex >= mix.frameCount, let next = nextAudio {
                self.loaded = next
                positionFrames = transitionNextPosition
                transitionMix = nil
                transitionMixIndex = 0
                nextAudio = nil
                pendingTransition = nil
                pendingNextTrack = nil
                state = positionFrames < durationFrames ? .playing : .paused
                emitSignalPath()
            }
            return processingMode == .originalAudio ? bypass.render(result).pcm : applyProcessing(result)
        }
        let source = loaded.pcm
        let start = Int(positionFrames)
        var end = min(source.frameCount, start + max(0, frames))
        if transitionMix != nil, positionFrames < transitionCueFrame {
            end = min(end, Int(transitionCueFrame))
        }
        guard end > start else {
            state = .stopped
            return AEIntegerPCM(format: source.format, channels: Array(repeating: [], count: source.format.channelCount))
        }
        let sliceChannels = source.channels.map { Array($0[start..<end]) }
        let slice = AEIntegerPCM(format: source.format, channels: sliceChannels)

        let result: AEIntegerPCM
        if processingMode == .originalAudio {
            result = bypass.render(slice).pcm
        } else {
            result = applyProcessing(slice)
        }
        positionFrames = Int64(end)
        if positionFrames >= durationFrames { state = .paused }
        return result
    }

    /// Renders to floating point for the platform output layer.
    public func renderFloats(frames: Int) throws(AEError) -> [[Float]] {
        try renderBlock(frames: frames).floats().channels
    }

    /// Deterministic Original Audio verification over the whole loaded item.
    public func verifyOriginalAudioNull() throws(AEError) -> AEOriginalAudioRenderResult {
        guard let loaded else { throw .invalidState("No audio is loaded.") }
        return bypass.render(loaded.pcm)
    }

    private func applyProcessing(_ slice: AEIntegerPCM) -> AEIntegerPCM {
        let floats = slice.floats().channels
        let gain = configuration.volume
        let preamp = pow(10, configuration.preampDB / 20)
        let scale = gain * preamp
        let ceiling = pow(10, configuration.limiter.ceilingDBTP / 20)
        // The deterministic in-tier path is gain and limiter only. The full adaptive kernels are
        // owned by CAEDSP/AEDSP and are applied by the live graph, not reinvented here.
        let output = floats.map { plane in
            plane.map { sample in
                var value = Double(sample) * scale
                if configuration.limiter.isEnabled {
                    value = min(ceiling, max(-ceiling, value))
                }
                return Float(value)
            }
        }
        let processed = AEFloatPCM(format: slice.format, channels: output)
        return AEIntegerPCM.quantize(processed, to: slice.format, dither: false)
    }

    // MARK: Telemetry

    public func recordRenderTime(microseconds: Double, underrun: Bool = false) -> AERealtimeTelemetry {
        budgetMonitor.record(renderMicroseconds: microseconds, underrun: underrun)
        let telemetry = budgetMonitor.telemetry(activeNodeCount: processingMode == .originalAudio ? 0 : 2)
        lastTelemetry = telemetry
        for continuation in telemetryContinuations.values { continuation.yield(telemetry) }
        return telemetry
    }

    public func telemetry() -> AERealtimeTelemetry { budgetMonitor.telemetry() }

    public func signalPathStream() -> AsyncStream<AESignalPathReport> {
        let id = UUID()
        return AsyncStream { continuation in
            signalContinuations[id] = continuation
            if let lastSignalPath { continuation.yield(lastSignalPath) }
            continuation.onTermination = { @Sendable _ in
                Task { await self.removeSignalContinuation(id) }
            }
        }
    }

    public func telemetryStream() -> AsyncStream<AERealtimeTelemetry> {
        let id = UUID()
        return AsyncStream { continuation in
            telemetryContinuations[id] = continuation
            continuation.yield(lastTelemetry)
            continuation.onTermination = { @Sendable _ in
                Task { await self.removeTelemetryContinuation(id) }
            }
        }
    }

    private func removeSignalContinuation(_ id: UUID) { signalContinuations[id] = nil }
    private func removeTelemetryContinuation(_ id: UUID) { telemetryContinuations[id] = nil }

    // MARK: Signal path

    public func buildSignalPath(route: AEHardwareRoute? = nil) -> AESignalPathReport {
        var nodes: [AESignalPathNode] = []
        if let loaded {
            nodes.append(
                AESignalPathNode(
                    id: "source",
                    title: "Source",
                    detail: "\(loaded.provenance.sourceCodec) · \(Int(loaded.provenance.sampleRate)) Hz · \(loaded.provenance.bitDepth)-bit · \(loaded.provenance.channelCount) ch",
                    role: .source
                )
            )
            nodes.append(
                AESignalPathNode(
                    id: "decoder",
                    title: loaded.decoderName,
                    detail: loaded.provenance.isLossyOrigin ? "Lossy origin preserved" : "Lossless",
                    role: .decoder
                )
            )
        }

        if processingMode == .originalAudio {
            nodes.append(
                AESignalPathNode(
                    id: "bypass",
                    title: "Original Audio",
                    detail: "All optional processing bypassed",
                    role: .processing,
                    isBypassed: true
                )
            )
        } else {
            nodes.append(
                AESignalPathNode(
                    id: "loudness",
                    title: "Loudness",
                    detail: configuration.loudnessMode == .off ? "Off" : "\(Int(configuration.targetLUFS)) LUFS",
                    role: .processing
                )
            )
            if !configuration.eqBands.isEmpty {
                nodes.append(
                    AESignalPathNode(
                        id: "eq",
                        title: "\(configuration.eqBands.count)-Band Parametric EQ",
                        detail: configuration.isLinearPhaseEQ ? "Linear phase" : "Minimum phase",
                        role: .processing
                    )
                )
            }
            if configuration.limiter.isEnabled {
                nodes.append(
                    AESignalPathNode(
                        id: "limiter",
                        title: "True-Peak Limiter",
                        detail: "\(configuration.limiter.ceilingDBTP) dBTP ceiling",
                        role: .processing,
                        latencyFrames: Int(configuration.limiter.lookaheadMilliseconds * (loaded?.pcm.format.sampleRate ?? 48_000) / 1_000)
                    )
                )
            }
            if processingMode == .immersive {
                nodes.append(
                    AESignalPathNode(
                        id: "spatial",
                        title: "Immersive Rendering",
                        detail: "HOA binaural",
                        role: .spatial
                    )
                )
            }
        }

        if let route {
            nodes.append(
                AESignalPathNode(
                    id: "hardware",
                    title: "Output",
                    detail: route.displayName,
                    role: .hardware
                )
            )
        }

        let fidelity: AEFidelityClass
        if processingMode == .originalAudio {
            let exclusive = route?.isExclusive == true
                && route?.transport != .bluetooth
                && route?.transport != .airPlay
                && route?.transport != .builtInSpeaker
            fidelity = bypass.classification(hasExclusiveRateMatchedDAC: exclusive)
        } else {
            fidelity = .enhancedAudioExperience
        }

        var limitations: [String] = []
        if let route, route.transport.isWireless {
            limitations.append("The wireless transport re-encodes or resamples audio after the application.")
        }
        if let loaded, loaded.provenance.isLossyOrigin {
            limitations.append("The source is lossy; no processing can restore lost audio.")
        }

        return AESignalPathReport(
            nodes: nodes,
            fidelity: fidelity,
            source: loaded?.provenance,
            decoderName: loaded?.decoderName ?? "None",
            outputSampleRate: loaded?.pcm.format.sampleRate ?? 0,
            hardwareRoute: route?.displayName,
            limitations: limitations
        )
    }

    private func emitSignalPath() {
        let report = buildSignalPath()
        lastSignalPath = report
        for continuation in signalContinuations.values { continuation.yield(report) }
    }
}
