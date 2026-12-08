import Accelerate
import AVFoundation

/// Stereo floating-point PCM being synthesized. A value type, so synthesis can
/// run on any thread; playback uses `SonicPCMStorage`.
public struct SonicBuffer: Sendable, Equatable {
    public var left: [Float]
    public var right: [Float]
    public let sampleRate: Double

    public init(left: [Float], right: [Float], sampleRate: Double) {
        precondition(left.count == right.count, "channels must have the same length")
        self.left = left
        self.right = right
        self.sampleRate = sampleRate
    }

    public init(frameCount: Int, sampleRate: Double) {
        self.init(
            left: [Float](repeating: 0, count: max(frameCount, 0)),
            right: [Float](repeating: 0, count: max(frameCount, 0)),
            sampleRate: sampleRate
        )
    }

    public init(duration: Double, sampleRate: Double) {
        self.init(frameCount: Int((duration * sampleRate).rounded()), sampleRate: sampleRate)
    }

    public init(mono: [Float], sampleRate: Double) {
        self.init(left: mono, right: mono, sampleRate: sampleRate)
    }

    public var frameCount: Int { left.count }
    public var duration: Double { Double(frameCount) / sampleRate }

    public var peak: Float {
        guard frameCount > 0 else { return 0 }
        return max(vDSP.maximumMagnitude(left), vDSP.maximumMagnitude(right))
    }

    public var rms: Float {
        guard frameCount > 0 else { return 0 }
        return ((vDSP.sumOfSquares(left) + vDSP.sumOfSquares(right)) / Float(2 * frameCount)).squareRoot()
    }

    /// Whether every sample is a finite number: a NaN or infinity anywhere makes
    /// the sum of squares non-finite.
    public var isFinite: Bool {
        (vDSP.sumOfSquares(left) + vDSP.sumOfSquares(right)).isFinite
    }

    public func frame(at seconds: Double) -> Int {
        Int((seconds * sampleRate).rounded())
    }

    public mutating func extend(toFrameCount count: Int) {
        guard count > frameCount else { return }
        left.append(contentsOf: repeatElement(0, count: count - left.count))
        right.append(contentsOf: repeatElement(0, count: count - right.count))
    }

    /// Adds `other` starting `seconds` in, growing the buffer if it runs past the end.
    public mutating func mix(_ other: SonicBuffer, at seconds: Double = 0, gain: Float = 1) {
        let start = max(frame(at: seconds), 0)
        extend(toFrameCount: start + other.frameCount)
        Self.accumulate(other.left, into: &left, at: start, gain: gain)
        Self.accumulate(other.right, into: &right, at: start, gain: gain)
    }

    /// Adds a mono signal at an equal-power pan position, -1 (left) to 1 (right).
    public mutating func mix(mono: [Float], at seconds: Double = 0, gain: Float = 1, pan: Float = 0) {
        let start = max(frame(at: seconds), 0)
        extend(toFrameCount: start + mono.count)
        // Centered is exactly unity in both ears.
        let angle = (min(max(pan, -1), 1) + 1) * .pi / 4
        let scale = Float(2).squareRoot()
        Self.accumulate(mono, into: &left, at: start, gain: pan == 0 ? gain : gain * cos(angle) * scale)
        Self.accumulate(mono, into: &right, at: start, gain: pan == 0 ? gain : gain * sin(angle) * scale)
    }

    public mutating func apply(gain: Float) {
        vDSP.multiply(gain, left, result: &left)
        vDSP.multiply(gain, right, result: &right)
    }

    /// Multiplies both channels by `envelope`; frames past its end are silenced.
    public mutating func apply(envelope: [Float]) {
        let count = min(envelope.count, frameCount)
        guard count > 0 else { return }
        vDSP.multiply(left[0..<count], envelope[0..<count], result: &left[0..<count])
        vDSP.multiply(right[0..<count], envelope[0..<count], result: &right[0..<count])
        if count < frameCount {
            vDSP.clear(&left[count...])
            vDSP.clear(&right[count...])
        }
    }

    private static func accumulate(_ source: [Float], into destination: inout [Float], at start: Int, gain: Float) {
        guard !source.isEmpty else { return }
        var gain = gain
        source.withUnsafeBufferPointer { src in
            destination.withUnsafeMutableBufferPointer { dst in
                let out = dst.baseAddress! + start
                vDSP_vsma(src.baseAddress!, 1, &gain, out, 1, out, 1, vDSP_Length(src.count))
            }
        }
    }

    /// A deinterleaved float `AVAudioPCMBuffer` copy, for hosts that schedule
    /// buffers on their own nodes.
    public func makePCMBuffer() -> AVAudioPCMBuffer? {
        guard frameCount > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: frameCount) }
        right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: frameCount) }
        return buffer
    }
}

/// Finished PCM at a fixed address, which the render thread reads without
/// touching Swift arrays. Immutable once created.
public final class SonicPCMStorage: @unchecked Sendable {
    public let frameCount: Int
    public let sampleRate: Double
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>

    public init(_ buffer: SonicBuffer) {
        frameCount = buffer.frameCount
        sampleRate = buffer.sampleRate
        left = .allocate(capacity: max(frameCount, 1))
        right = .allocate(capacity: max(frameCount, 1))
        buffer.left.withUnsafeBufferPointer { left.initialize(from: $0.baseAddress!, count: frameCount) }
        buffer.right.withUnsafeBufferPointer { right.initialize(from: $0.baseAddress!, count: frameCount) }
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    public var duration: Double { Double(frameCount) / sampleRate }

    public var buffer: SonicBuffer {
        SonicBuffer(
            left: Array(UnsafeBufferPointer(start: left, count: frameCount)),
            right: Array(UnsafeBufferPointer(start: right, count: frameCount)),
            sampleRate: sampleRate
        )
    }
}
