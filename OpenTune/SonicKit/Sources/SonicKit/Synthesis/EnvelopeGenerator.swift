import Accelerate
import Foundation

/// Gain curves: ADSR notes, fades and swells. Every curve starts and ends at
/// exactly zero where it says it does, so nothing it shapes can click.
public struct EnvelopeGenerator: Sendable {
    public var attack: Double
    public var decay: Double
    public var sustain: Float
    public var release: Double

    public init(attack: Double, decay: Double, sustain: Float, release: Double) {
        self.attack = max(attack, 0)
        self.decay = max(decay, 0)
        self.sustain = min(max(sustain, 0), 1)
        self.release = max(release, 0)
    }

    /// The envelope of a note held for `noteDuration`; the result also holds the release.
    public func render(noteDuration: Double, sampleRate: Double) -> [Float] {
        let attackFrames = Int(attack * sampleRate)
        let releaseFrames = Int(release * sampleRate)
        let holdFrames = max(Int(noteDuration * sampleRate), attackFrames)
        var envelope = [Float](repeating: 0, count: holdFrames + releaseFrames)
        let decayRate = decay > 0 ? Float(1 / (decay * sampleRate / 4.6)) : 1
        var level: Float = 0
        for index in 0..<holdFrames {
            if index < attackFrames {
                level = 0.5 - 0.5 * cos(.pi * Float(index) / Float(attackFrames))
            } else {
                level = index == attackFrames ? 1 : level + (sustain - level) * decayRate
            }
            envelope[index] = level
        }
        // The release is a raised cosine from wherever the note was, to zero.
        for index in 0..<releaseFrames {
            let progress = Float(index + 1) / Float(releaseFrames)
            envelope[holdFrames + index] = level * (0.5 + 0.5 * cos(.pi * progress))
        }
        if releaseFrames == 0, !envelope.isEmpty { envelope[envelope.count - 1] = 0 }
        return envelope
    }

    /// One for the whole length, with raised-cosine fades at each end.
    public static func fades(frameCount: Int, fadeIn: Int, fadeOut: Int) -> [Float] {
        guard frameCount > 0 else { return [] }
        var envelope = [Float](repeating: 1, count: frameCount)
        let rise = min(max(fadeIn, 0), frameCount)
        for index in 0..<rise {
            envelope[index] = 0.5 - 0.5 * cos(.pi * Float(index) / Float(rise))
        }
        let fall = min(max(fadeOut, 0), frameCount)
        for index in 0..<fall {
            let progress = Float(index + 1) / Float(fall)
            envelope[frameCount - fall + index] *= 0.5 + 0.5 * cos(.pi * progress)
        }
        return envelope
    }

    /// A struck sound's decay: an instant-free attack, then an exponential fall
    /// with the given time constant, faded to exact zero over the last tenth.
    public static func strike(frameCount: Int, attack: Double, timeConstant: Double, sampleRate: Double) -> [Float] {
        guard frameCount > 0 else { return [] }
        let attackFrames = max(Int(attack * sampleRate), 1)
        let rate = Float(1 / (timeConstant * sampleRate))
        var envelope = (0..<frameCount).map { index -> Float in
            index < attackFrames
                ? 0.5 - 0.5 * cos(.pi * Float(index) / Float(attackFrames))
                : exp(-Float(index - attackFrames) * rate)
        }
        vDSP.multiply(envelope, fades(frameCount: frameCount, fadeIn: 0, fadeOut: frameCount / 10), result: &envelope)
        return envelope
    }

    /// Rises to one at `peak` (a fraction of the length) and falls back to zero,
    /// both as raised cosines.
    public static func swell(frameCount: Int, peak: Float) -> [Float] {
        guard frameCount > 0 else { return [] }
        let peakFrame = min(max(Int(Float(frameCount) * peak), 1), frameCount - 1)
        return (0..<frameCount).map { index in
            index < peakFrame
                ? 0.5 - 0.5 * cos(.pi * Float(index) / Float(peakFrame))
                : 0.5 + 0.5 * cos(.pi * Float(index - peakFrame + 1) / Float(frameCount - peakFrame))
        }
    }
}
