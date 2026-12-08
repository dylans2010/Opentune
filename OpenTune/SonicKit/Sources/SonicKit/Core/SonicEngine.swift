import Accelerate
import AVFoundation
import Synchronization

/// The part of the engine the audio thread runs: a fixed table of voices, each
/// a finished buffer with the moment it starts, mixed into the output.
///
/// The render path takes no locks, allocates nothing and logs nothing. A slot
/// is handed between the threads through its atomic `state`: the main thread
/// fills a free slot and arms it; from then on only the render thread touches
/// it, until it marks the slot finished and the main thread takes it back.
final class SonicRenderCore: @unchecked Sendable {
    private struct Slot: ~Copyable {
        let state = Atomic<UInt8>(SonicRenderCore.free)
        var left: UnsafePointer<Float>?
        var right: UnsafePointer<Float>?
        var frames = 0
        /// The next frame to play; negative until the voice has started.
        var position = -1
        var startHostTime: UInt64 = 0
        var delayFrames = 0
        var gain: Float = 1
        var generation: UInt32 = 0
        var fade: Float = 1
        var rampIn: Float = 1
    }

    private static let free: UInt8 = 0
    private static let armed: UInt8 = 1
    private static let finished: UInt8 = 2

    static let capacity = 32
    /// A voice that joins part-way through is brought up over this many frames.
    private static let rampFrames: Float = 480

    private let slots: UnsafeMutablePointer<Slot>
    private let sampleRate: Double
    private let secondsPerHostTick: Double
    /// Whether start times come from the render timestamp's host time. Offline
    /// rendering has no host clock and counts frames instead.
    private let usesHostTime: Bool
    /// Voices of this generation or older are faded out and dropped.
    let fadeGeneration = Atomic<UInt32>(0)
    let fadeFrames = Atomic<UInt32>(4800)

    init(sampleRate: Double, secondsPerHostTick: Double, usesHostTime: Bool) {
        self.sampleRate = sampleRate
        self.secondsPerHostTick = secondsPerHostTick
        self.usesHostTime = usesHostTime
        slots = .allocate(capacity: Self.capacity)
        for index in 0..<Self.capacity {
            (slots + index).initialize(to: Slot())
        }
    }

    deinit {
        slots.deinitialize(count: Self.capacity)
        slots.deallocate()
    }

    // MARK: Main thread

    /// Arms a free slot with `storage`, which the caller keeps alive until the
    /// slot is reclaimed. Returns the slot, or `nil` if every slot is in use.
    func arm(_ storage: SonicPCMStorage, startHostTime: UInt64, delayFrames: Int, gain: Float, generation: UInt32) -> Int? {
        for index in 0..<Self.capacity where slots[index].state.load(ordering: .acquiring) == Self.free {
            slots[index].left = UnsafePointer(storage.left)
            slots[index].right = UnsafePointer(storage.right)
            slots[index].frames = storage.frameCount
            slots[index].position = -1
            slots[index].startHostTime = startHostTime
            slots[index].delayFrames = max(delayFrames, 0)
            slots[index].gain = gain
            slots[index].generation = generation
            slots[index].fade = 1
            slots[index].rampIn = 1
            slots[index].state.store(Self.armed, ordering: .releasing)
            return index
        }
        return nil
    }

    /// Takes back every slot the render thread has finished with.
    func reclaim(_ release: (Int) -> Void) {
        for index in 0..<Self.capacity where slots[index].state.load(ordering: .acquiring) == Self.finished {
            slots[index].left = nil
            slots[index].right = nil
            slots[index].state.store(Self.free, ordering: .releasing)
            release(index)
        }
    }

    /// Frees every slot. Only while nothing is rendering.
    func reset() {
        for index in 0..<Self.capacity {
            slots[index].left = nil
            slots[index].right = nil
            slots[index].state.store(Self.free, ordering: .releasing)
        }
    }

    var activeCount: Int {
        (0..<Self.capacity).count { slots[$0].state.load(ordering: .relaxed) == Self.armed }
    }

    // MARK: Render thread

    /// Mixes every armed voice into `left` and `right`. Returns whether the
    /// output is silent.
    func render(
        hostTime: UInt64,
        hostTimeValid: Bool,
        frameCount: Int,
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>
    ) -> Bool {
        vDSP_vclr(left, 1, vDSP_Length(frameCount))
        vDSP_vclr(right, 1, vDSP_Length(frameCount))
        let fading = fadeGeneration.load(ordering: .relaxed)
        let fadeStep = 1 / Float(max(fadeFrames.load(ordering: .relaxed), 1))
        var silent = true

        for index in 0..<Self.capacity where slots[index].state.load(ordering: .acquiring) == Self.armed {
            guard let sourceLeft = slots[index].left, let sourceRight = slots[index].right else {
                slots[index].state.store(Self.finished, ordering: .releasing)
                continue
            }
            let isFading = slots[index].generation <= fading
            var offset = 0
            if slots[index].position < 0 {
                if isFading {
                    slots[index].state.store(Self.finished, ordering: .releasing)
                    continue
                }
                if usesHostTime, hostTimeValid {
                    let start = slots[index].startHostTime
                    if start >= hostTime {
                        offset = Int(Double(start - hostTime) * secondsPerHostTick * sampleRate)
                        if offset >= frameCount { continue }
                        slots[index].position = 0
                    } else {
                        // Late: join where the sound would be by now, so it
                        // stays in step with what it accompanies.
                        let late = Int(Double(hostTime - start) * secondsPerHostTick * sampleRate)
                        slots[index].position = late
                        if late > 64 { slots[index].rampIn = 0 }
                    }
                } else {
                    offset = slots[index].delayFrames
                    if offset >= frameCount {
                        slots[index].delayFrames = offset - frameCount
                        continue
                    }
                    slots[index].position = 0
                }
            }

            let position = slots[index].position
            let count = min(frameCount - offset, slots[index].frames - position)
            guard count > 0 else {
                slots[index].state.store(Self.finished, ordering: .releasing)
                continue
            }
            silent = false
            var gain = slots[index].gain
            if !isFading, slots[index].rampIn >= 1 {
                vDSP_vsma(sourceLeft + position, 1, &gain, left + offset, 1, left + offset, 1, vDSP_Length(count))
                vDSP_vsma(sourceRight + position, 1, &gain, right + offset, 1, right + offset, 1, vDSP_Length(count))
            } else {
                var fade = slots[index].fade
                var ramp = slots[index].rampIn
                let rampStep = 1 / Self.rampFrames
                for frame in 0..<count {
                    let level = gain * fade * ramp
                    left[offset + frame] += sourceLeft[position + frame] * level
                    right[offset + frame] += sourceRight[position + frame] * level
                    if isFading { fade = max(fade - fadeStep, 0) }
                    if ramp < 1 { ramp = min(ramp + rampStep, 1) }
                }
                slots[index].fade = fade
                slots[index].rampIn = ramp
            }
            slots[index].position = position + count
            if position + count >= slots[index].frames || slots[index].fade <= 0 {
                slots[index].state.store(Self.finished, ordering: .releasing)
            }
        }

        guard !silent else { return true }
        // Overlapping voices are mastered to leave headroom; this only acts
        // if they still add up past the knee.
        var peakLeft: Float = 0
        var peakRight: Float = 0
        vDSP_maxmgv(left, 1, &peakLeft, vDSP_Length(frameCount))
        vDSP_maxmgv(right, 1, &peakRight, vDSP_Length(frameCount))
        if max(peakLeft, peakRight) > DynamicsProcessor.clipKnee {
            for frame in 0..<frameCount {
                left[frame] = DynamicsProcessor.softClip(left[frame])
                right[frame] = DynamicsProcessor.softClip(right[frame])
            }
        }
        return false
    }
}

/// Plays finished buffers at exact moments on the audio clock.
///
/// One `AVAudioSourceNode` feeds the engine's main mixer. The engine is built
/// when the first sound is scheduled and released by `shutdown()`; nothing of
/// the app's music pipeline is involved.
@MainActor
public final class SonicEngine {
    public let sampleRate: Double

    private let core: SonicRenderCore
    private let synchronizer: AnimationSynchronizer
    private let isManualRendering: Bool
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var configurationObserver: (any NSObjectProtocol)?
    private var retained = [SonicPCMStorage?](repeating: nil, count: SonicRenderCore.capacity)
    private var generation: UInt32 = 1

    public convenience init(sampleRate: Double) {
        self.init(sampleRate: sampleRate, manualRendering: false)
    }

    /// With `manualRendering` the engine renders into memory instead of to the
    /// hardware, and start times count frames from the first render.
    init(sampleRate: Double, manualRendering: Bool, synchronizer: AnimationSynchronizer = AnimationSynchronizer()) {
        self.sampleRate = sampleRate
        self.synchronizer = synchronizer
        isManualRendering = manualRendering
        core = SonicRenderCore(
            sampleRate: sampleRate,
            secondsPerHostTick: synchronizer.secondsPerTick,
            usesHostTime: !manualRendering
        )
    }

    public var isRunning: Bool { engine?.isRunning ?? false }

    /// How long after a sample is rendered it is heard: larger over Bluetooth.
    public var outputLatency: TimeInterval {
        guard let engine, !isManualRendering else { return 0 }
        return engine.outputNode.presentationLatency
    }

    public var hasActiveVoices: Bool {
        reclaim()
        return core.activeCount > 0
    }

    /// Builds the engine if needed and starts it.
    public func start() throws {
        if let engine, engine.isRunning { return }
        let engine = try self.engine ?? buildEngine()
        try engine.start()
    }

    /// Plays `storage` starting at `hostTime` on the audio clock. A time
    /// already past joins the sound part-way through rather than delaying it.
    @discardableResult
    public func schedule(_ storage: SonicPCMStorage, atHostTime hostTime: UInt64, gain: Float = 1) -> Bool {
        guard storage.sampleRate == sampleRate, storage.frameCount > 0 else { return false }
        reclaim()
        let now = synchronizer.now().hostTime
        let delay = hostTime > now ? synchronizer.seconds(from: now, to: hostTime) : 0
        guard let slot = core.arm(
            storage,
            startHostTime: hostTime,
            delayFrames: Int((delay * sampleRate).rounded()),
            gain: gain,
            generation: generation
        ) else { return false }
        retained[slot] = storage
        return true
    }

    /// Fades out everything scheduled so far, started or not. Sounds scheduled
    /// afterwards are unaffected.
    public func fadeOut(over duration: TimeInterval) {
        core.fadeFrames.store(UInt32(max(duration * sampleRate, 1)), ordering: .relaxed)
        core.fadeGeneration.store(generation, ordering: .relaxed)
        generation &+= 1
    }

    /// Stops rendering at once and drops every voice. The engine stays built.
    public func stop() {
        engine?.stop()
        core.reset()
        retained = [SonicPCMStorage?](repeating: nil, count: SonicRenderCore.capacity)
    }

    /// Stops and releases the engine and everything it holds.
    public func shutdown() {
        stop()
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        if let engine, let sourceNode {
            engine.detach(sourceNode)
        }
        sourceNode = nil
        engine = nil
    }

    /// Renders the next `frameCount` frames into memory. Manual rendering only.
    func renderOffline(frameCount: Int) throws -> SonicBuffer {
        guard isManualRendering else { throw SonicEngineError.notManualRendering }
        try start()
        guard let engine, let buffer = AVAudioPCMBuffer(
            pcmFormat: engine.manualRenderingFormat,
            frameCapacity: engine.manualRenderingMaximumFrameCount
        ) else { throw SonicEngineError.formatUnavailable }
        var output = SonicBuffer(frameCount: 0, sampleRate: sampleRate)
        while output.frameCount < frameCount {
            let frames = min(AVAudioFrameCount(frameCount - output.frameCount), buffer.frameCapacity)
            guard try engine.renderOffline(frames, to: buffer) == .success,
                  let channels = buffer.floatChannelData else { throw SonicEngineError.renderFailed }
            let rendered = Int(buffer.frameLength)
            output.left.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: rendered))
            output.right.append(contentsOf: UnsafeBufferPointer(start: channels[1], count: rendered))
        }
        return output
    }

    private func buildEngine() throws -> AVAudioEngine {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw SonicEngineError.formatUnavailable
        }
        let engine = AVAudioEngine()
        if isManualRendering {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }
        let node = Self.makeSourceNode(core: core, format: format)
        engine.attach(node)
        // The mixer converts if the hardware runs at another rate.
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleConfigurationChange()
            }
        }
        self.engine = engine
        sourceNode = node
        return engine
    }

    /// A route or format change stops the engine. Voices keep their start
    /// times, so restarting picks each of them up where it should be by now.
    private func handleConfigurationChange() {
        guard let engine, !engine.isRunning, hasActiveVoices else { return }
        try? engine.start()
    }

    private func reclaim() {
        core.reclaim { retained[$0] = nil }
    }

    /// Built outside the main actor: the block runs on the audio thread, and a
    /// closure formed in main-actor code would trap there.
    private nonisolated static func makeSourceNode(core: SonicRenderCore, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, timestamp, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                for buffer in buffers {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                isSilence.pointee = true
                return noErr
            }
            let silent = core.render(
                hostTime: timestamp.pointee.mHostTime,
                hostTimeValid: timestamp.pointee.mFlags.contains(.hostTimeValid),
                frameCount: Int(frameCount),
                left: left,
                right: right
            )
            isSilence.pointee = ObjCBool(silent)
            return noErr
        }
    }
}

public enum SonicEngineError: Error {
    case formatUnavailable
    case notManualRendering
    case renderFailed
}
