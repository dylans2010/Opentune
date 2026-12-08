import Accelerate
import Foundation

/// An algorithmic stereo reverb rendered offline: input diffusion through
/// allpasses into an eight-line feedback delay network whose lines lose their
/// highs faster than their lows, like a real room.
public struct ReverbProcessor: Sendable {
    /// Seconds for the tail to fall by 60 dB.
    public var decay: Double
    /// Above this frequency the tail dies away sooner.
    public var damping: Float
    public var predelay: Double
    /// How much of the reverberated signal is added to the dry one.
    public var mix: Float
    /// Scales the delay lines: larger is a bigger, sparser space.
    public var size: Double

    public init(decay: Double = 2.8, damping: Float = 5200, predelay: Double = 0.018, mix: Float = 0.3, size: Double = 1) {
        self.decay = max(decay, 0.1)
        self.damping = damping
        self.predelay = max(predelay, 0)
        self.mix = mix
        self.size = max(size, 0.2)
    }

    private static let lineMilliseconds: [Double] = [37.3, 43.7, 53.9, 61.3, 71.9, 83.3, 97.1, 109.3]
    private static let diffuserMilliseconds: [Double] = [4.7, 7.9, 11.3, 14.9]

    /// The input with its reverberation added, extended by the tail.
    public func process(_ input: SonicBuffer) -> SonicBuffer {
        let sampleRate = input.sampleRate
        let frames = input.frameCount + Int((decay * 1.15 + predelay) * sampleRate)
        guard input.frameCount > 0 else { return input }

        let wetLeftInput = diffuse(input.left, frames: frames, sampleRate: sampleRate, offset: 0)
        let wetRightInput = diffuse(input.right, frames: frames, sampleRate: sampleRate, offset: 0.37)

        let lineCount = Self.lineMilliseconds.count
        let lengths = Self.lineMilliseconds.map { max(Int($0 * size * sampleRate / 1000), 8) }
        let feedback = lengths.map { Float(pow(10, -3 * Double($0) / (decay * sampleRate))) }
        let dampingCoefficient = 1 - exp(-2 * Float.pi * min(damping, Float(sampleRate) * 0.45) / Float(sampleRate))
        var offsets = [Int](repeating: 0, count: lineCount)
        for line in 1..<lineCount { offsets[line] = offsets[line - 1] + lengths[line - 1] }
        var memory = [Float](repeating: 0, count: lengths.reduce(0, +))
        var positions = [Int](repeating: 0, count: lineCount)
        var lowpassed = [Float](repeating: 0, count: lineCount)
        var taps = [Float](repeating: 0, count: lineCount)
        var wetLeft = [Float](repeating: 0, count: frames)
        var wetRight = [Float](repeating: 0, count: frames)

        memory.withUnsafeMutableBufferPointer { memory in
            wetLeft.withUnsafeMutableBufferPointer { wetLeft in
                wetRight.withUnsafeMutableBufferPointer { wetRight in
                    for frame in 0..<frames {
                        var sum: Float = 0
                        var left: Float = 0
                        var right: Float = 0
                        for line in 0..<lineCount {
                            let tap = memory[offsets[line] + positions[line]]
                            lowpassed[line] += dampingCoefficient * (tap - lowpassed[line])
                            let value = lowpassed[line] * feedback[line]
                            taps[line] = value
                            sum += value
                            // Alternate lines feed alternate ears, with alternating
                            // signs, so the tail is wide and does not pile up in
                            // the middle.
                            let sign: Float = (line / 2) % 2 == 0 ? 1 : -1
                            if line % 2 == 0 { left += tap * sign } else { right += tap * sign }
                        }
                        // A Householder reflection mixes every line into every
                        // other without changing the energy in the loop.
                        let reflected = sum * 2 / Float(lineCount)
                        for line in 0..<lineCount {
                            let injected = line % 2 == 0 ? wetLeftInput[frame] : wetRightInput[frame]
                            memory[offsets[line] + positions[line]] = injected * 0.5 + taps[line] - reflected
                            positions[line] += 1
                            if positions[line] == lengths[line] { positions[line] = 0 }
                        }
                        wetLeft[frame] = left
                        wetRight[frame] = right
                    }
                }
            }
        }

        // The tail keeps out of the low end, where it would only add mud.
        let filter = FilterProcessor(sampleRate: sampleRate)
        var output = SonicBuffer(frameCount: frames, sampleRate: sampleRate)
        output.mix(input)
        output.mix(
            SonicBuffer(
                left: filter.apply(.highpass, frequency: 140, to: wetLeft),
                right: filter.apply(.highpass, frequency: 140, to: wetRight),
                sampleRate: sampleRate
            ),
            gain: mix * 0.5
        )
        return output
    }

    /// Delays by the predelay and smears through a chain of allpass filters, so
    /// the network is fed a wash rather than a click.
    private func diffuse(_ signal: [Float], frames: Int, sampleRate: Double, offset: Double) -> [Float] {
        var output = [Float](repeating: 0, count: frames)
        let delay = Int(predelay * sampleRate)
        for index in signal.indices where index + delay < frames {
            output[index + delay] = signal[index]
        }
        let gain: Float = 0.6
        for milliseconds in Self.diffuserMilliseconds {
            let length = max(Int((milliseconds + offset) * sampleRate / 1000), 2)
            var memory = [Float](repeating: 0, count: length)
            var position = 0
            for index in 0..<frames {
                let delayed = memory[position]
                let entering = output[index] + delayed * gain
                memory[position] = entering
                output[index] = delayed - entering * gain
                position += 1
                if position == length { position = 0 }
            }
        }
        return output
    }
}
