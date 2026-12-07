import Foundation
import AEFoundation

#if canImport(AVFoundation)
import AVFoundation
import CAERuntime

/// The Apple output path: a single `AVAudioEngine` with one source node fed by lock-free rings.
///
/// The host never creates a second engine. The render block performs no allocation and no locking;
/// decoded audio is pushed into the rings from the decoder thread, and the block consumes it.
public final class AERealtimeAudioOutput: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let format: AVAudioFormat
    private let channelCount: Int
    private let rings: [OpaquePointer]
    private var sourceNode: AVAudioSourceNode?
    private let lock = NSLock()

    public init(sampleRate: Double = 48_000, channelCount: Int = 2, ringCapacity: UInt32 = 32_768) throws(AEError) {
        guard channelCount > 0 && channelCount <= 8 else {
            throw .invalid("Realtime output supports 1…8 channels.")
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channelCount)) else {
            throw .invalid("Unable to create an output format at \(sampleRate) Hz.")
        }
        self.format = format
        self.channelCount = channelCount
        var created: [OpaquePointer] = []
        for _ in 0..<channelCount {
            guard let ring = ae_ring_f32_create(ringCapacity) else {
                for ring in created { ae_ring_f32_destroy(ring) }
                throw .limit("Unable to allocate the output ring buffer.")
            }
            created.append(ring)
        }
        rings = created
    }

    deinit {
        stop()
        for ring in rings { ae_ring_f32_destroy(ring) }
    }

    /// Queues planar float samples. Returns the number of frames fully accepted by every channel.
    @discardableResult
    public func enqueue(planar: [[Float]]) -> Int {
        guard !planar.isEmpty else { return 0 }
        let frames = planar.map(\.count).min() ?? 0
        guard frames > 0 else { return 0 }
        var accepted = frames
        for channel in 0..<min(channelCount, planar.count) {
            let written = planar[channel].withUnsafeBufferPointer { buffer in
                ae_ring_f32_write(rings[channel], buffer.baseAddress, UInt32(min(frames, buffer.count)))
            }
            accepted = min(accepted, Int(written))
        }
        return accepted
    }

    @discardableResult
    public func enqueue(interleaved: [Float]) -> Int {
        guard channelCount > 0, !interleaved.isEmpty else { return 0 }
        let frames = interleaved.count / channelCount
        guard frames > 0 else { return 0 }
        var planar = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channelCount)
        for frame in 0..<frames {
            for channel in 0..<channelCount {
                planar[channel][frame] = interleaved[frame * channelCount + channel]
            }
        }
        return enqueue(planar: planar)
    }

    public func availableFrames() -> Int {
        rings.map { Int(ae_ring_f32_available($0)) }.min() ?? 0
    }

    /// Attaches the source node once. The caller holds `lock`.
    private func installSourceNodeIfNeeded() {
        guard sourceNode == nil else { return }
        let channels = rings
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let requested = Int(frameCount)
            var provided = requested
            for (index, buffer) in buffers.enumerated() {
                guard index < channels.count, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else {
                    continue
                }
                let read = Int(ae_ring_f32_read(channels[index], data, UInt32(requested)))
                provided = min(provided, read)
                if read < requested {
                    for frame in read..<requested { data[frame] = 0 }
                }
            }
            if provided < requested { ae_rt_watchdog_note_underrun() }
            return noErr
        }
        sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    public func start() throws(AEError) {
        lock.lock()
        defer { lock.unlock() }
        guard engine.isRunning == false else { return }

        installSourceNodeIfNeeded()

        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw .capability("Unable to start the audio engine: \(error.localizedDescription)")
        }
    }

    #if os(macOS)
    /// Starts the same graph in AVAudioEngine's offline manual-rendering mode.
    ///
    /// This exists so the Apple output path can be rendered and verified without audio hardware.
    public func startManualRendering(maximumFrameCount: AVAudioFrameCount = 1_024) throws(AEError) {
        lock.lock()
        defer { lock.unlock() }
        guard engine.isRunning == false else { throw .invalidState("The output is already running.") }
        guard maximumFrameCount > 0, maximumFrameCount <= 4_096 else {
            throw .invalid("Manual rendering needs 1…4096 frames per render call.")
        }
        installSourceNodeIfNeeded()
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maximumFrameCount)
            engine.prepare()
            try engine.start()
        } catch {
            throw .capability("Unable to start manual rendering: \(error.localizedDescription)")
        }
    }

    /// Pulls one block through the graph in manual-rendering mode.
    public func renderOffline(frames: AVAudioFrameCount) throws(AEError) -> AVAudioPCMBuffer {
        lock.lock()
        defer { lock.unlock() }
        guard engine.isInManualRenderingMode else {
            throw .invalidState("Manual rendering is not enabled.")
        }
        guard frames > 0, frames <= engine.manualRenderingMaximumFrameCount else {
            throw .invalid("The requested block exceeds the manual rendering maximum.")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frames) else {
            throw AEError(code: .internalFailure, message: "Unable to allocate the manual rendering buffer.")
        }
        do {
            let status = try engine.renderOffline(frames, to: buffer)
            guard status == .success else {
                throw AEError(code: .internalFailure, message: "Manual rendering stopped early (status \(status.rawValue)).")
            }
        } catch let error as AEError {
            throw error
        } catch {
            throw AEError(code: .internalFailure, message: "Manual rendering failed: \(error.localizedDescription)")
        }
        return buffer
    }
    #endif

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard engine.isRunning else { return }
        engine.pause()
        engine.stop()
    }

    public var isRunning: Bool { engine.isRunning }

    /// The nominal hardware rate of the current output, when the engine exposes it.
    public var outputSampleRate: Double {
        engine.outputNode.outputFormat(forBus: 0).sampleRate
    }
}
#endif
