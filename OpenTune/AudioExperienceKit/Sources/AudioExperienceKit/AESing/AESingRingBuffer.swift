import Foundation
import CAESing

/// Bounded, preallocated single-producer / single-consumer PCM ring buffer backed by C++ storage.
public final class AESingRingBuffer: @unchecked Sendable {
    let raw: OpaquePointer
    public let capacityFrames: Int
    public let channels: Int

    public init?(capacityFrames: Int, channels: Int) {
        guard capacityFrames > 0, channels == 2 || channels == 4,
              let pointer = caes_ring_create(UInt32(capacityFrames), UInt32(channels)) else {
            return nil
        }
        self.raw = pointer
        self.capacityFrames = capacityFrames
        self.channels = channels
    }

    deinit {
        caes_ring_destroy(raw)
    }

    public func reset() {
        caes_ring_reset(raw)
    }

    public func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) -> Int {
        guard channels == 2, frames > 0 else { return 0 }
        return Int(caes_ring_write_planar2(raw, left, right, UInt32(frames)))
    }

    public func write(vocalL: UnsafePointer<Float>, vocalR: UnsafePointer<Float>,
                      instrumentalL: UnsafePointer<Float>, instrumentalR: UnsafePointer<Float>,
                      frames: Int) -> Int {
        guard channels == 4, frames > 0 else { return 0 }
        return Int(caes_ring_write_planar4(raw, vocalL, vocalR, instrumentalL, instrumentalR, UInt32(frames)))
    }

    public var availableFrames: Int { Int(caes_ring_available(raw)) }
    public var writtenFrames: UInt64 { caes_ring_write_count(raw) }
    public var consumedFrames: UInt64 { caes_ring_read_count(raw) }

    public var freeFrames: Int { max(0, capacityFrames - availableFrames) }

    public func discard(frames: Int) -> Int {
        guard frames > 0 else { return 0 }
        return Int(caes_ring_discard(raw, UInt32(frames)))
    }
}

/// Real-time mixer and crossfader that combines original and separated rings.
public final class AESingAudioMixer: @unchecked Sendable {
    let render: OpaquePointer
    public let original: AESingRingBuffer
    public let processed: AESingRingBuffer
    public let sampleRate: Double

    public init?(original: AESingRingBuffer, processed: AESingRingBuffer, sampleRate: Double) {
        guard let render = caes_render_create(original.raw, processed.raw, UInt32(sampleRate)) else {
            return nil
        }
        self.render = render
        self.original = original
        self.processed = processed
        self.sampleRate = sampleRate
    }

    deinit {
        caes_render_destroy(render)
    }

    public func reset() {
        caes_render_reset(render)
    }

    public func setVocalGain(_ gain: Float) {
        caes_render_set_gain(render, gain)
    }

    public func setCrossfadeMilliseconds(_ milliseconds: Float) {
        caes_render_set_crossfade_ms(render, milliseconds)
    }

    /// Real-time safe render callback. All buffers are preallocated in C++.
    public func process(outputLeft: UnsafeMutablePointer<Float>, outputRight: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        caes_render_process(render, outputLeft, outputRight, UInt32(frames))
    }

    public var renderedFrames: UInt64 { caes_render_rendered_frames(render) }
    public var processedFrames: UInt64 { caes_render_processed_frames(render) }
    public var underrunCount: Int { Int(caes_render_underruns(render)) }
    public var isProcessedAudioActive: Bool { caes_render_is_processed_active(render) }
    public func resetUnderruns() { caes_render_reset_underruns(render) }

    public var bufferUtilization: (input: Double, output: Double) {
        let input = Double(original.availableFrames) / Double(max(1, original.capacityFrames))
        let output = Double(processed.availableFrames) / Double(max(1, processed.capacityFrames))
        return (input, output)
    }
}
