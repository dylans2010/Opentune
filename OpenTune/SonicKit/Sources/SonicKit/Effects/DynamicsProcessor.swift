import Accelerate
import Foundation

/// Level control: DC removal, a look-ahead limiter, the soft clipper the render
/// thread uses as its last line of defence, and the mastering chain every
/// generated sound goes through.
public enum DynamicsProcessor {
    /// Where the soft clipper starts to bend, and the level it can never exceed.
    public static let clipKnee: Float = 0.8
    public static let clipCeiling: Float = 0.98

    /// Leaves samples below the knee untouched and bends anything above it
    /// smoothly toward the ceiling. The curve and its slope are continuous at
    /// the knee, so it adds no edge of its own.
    @inlinable
    public static func softClip(_ sample: Float) -> Float {
        let magnitude = abs(sample)
        guard magnitude > clipKnee else { return sample }
        let range = clipCeiling - clipKnee
        let bent = clipKnee + range * tanh((magnitude - clipKnee) / range)
        return sample < 0 ? -bent : bent
    }

    /// Removes any constant offset with a highpass at 20 Hz.
    public static func removeDC(_ buffer: SonicBuffer) -> SonicBuffer {
        FilterProcessor(sampleRate: buffer.sampleRate).apply(.highpass, frequency: 20, to: buffer)
    }

    /// Holds peaks under `ceiling`. The gain reduction is computed ahead of the
    /// audio and smoothed, so a peak is met by a level that has already come
    /// down rather than by a sudden cut.
    public static func limit(_ buffer: SonicBuffer, ceiling: Float, lookahead: Double = 0.004, release: Double = 0.12) -> SonicBuffer {
        let frames = buffer.frameCount
        guard frames > 0, buffer.peak > ceiling else { return buffer }
        let window = max(Int(lookahead * buffer.sampleRate), 1)
        let magnitudes = vDSP.maximum(vDSP.absolute(buffer.left), vDSP.absolute(buffer.right))
        var target = [Float](repeating: 1, count: frames)
        for index in 0..<frames where magnitudes[index] > ceiling {
            let needed = ceiling / magnitudes[index]
            for affected in max(index - window, 0)...index where target[affected] > needed {
                target[affected] = needed
            }
        }
        // Falls quickly to meet a peak, recovers slowly after it.
        let attackRate = 1 - exp(-1 / Float(Double(window) * 0.3))
        let releaseRate = 1 - exp(-1 / Float(release * buffer.sampleRate))
        var gain = [Float](repeating: 1, count: frames)
        var current: Float = 1
        for index in 0..<frames {
            current += (target[index] - current) * (target[index] < current ? attackRate : releaseRate)
            gain[index] = min(current, target[index])
        }
        var limited = buffer
        limited.apply(envelope: gain)
        return limited
    }

    /// Scales so the loudest sample is exactly `peak`. Silence is left alone.
    public static func normalize(_ buffer: SonicBuffer, peak: Float) -> SonicBuffer {
        let current = buffer.peak
        guard current > 1e-9 else { return buffer }
        var scaled = buffer
        scaled.apply(gain: peak / current)
        return scaled
    }

    /// Fades the first and last moments to exact zero.
    public static func fadeEdges(_ buffer: SonicBuffer, fadeIn: Double, fadeOut: Double) -> SonicBuffer {
        var faded = buffer
        faded.apply(envelope: EnvelopeGenerator.fades(
            frameCount: buffer.frameCount,
            fadeIn: Int(fadeIn * buffer.sampleRate),
            fadeOut: Int(fadeOut * buffer.sampleRate)
        ))
        return faded
    }

    /// Trims a tail that has fallen below hearing, so buffers are no longer
    /// than what they hold.
    public static func trimTail(_ buffer: SonicBuffer, belowPeakBy ratio: Float = 4e-4, keeping minimum: Double = 0.05) -> SonicBuffer {
        guard buffer.frameCount > 0 else { return buffer }
        let threshold = buffer.peak * ratio
        var last = buffer.frameCount - 1
        while last > 0, abs(buffer.left[last]) < threshold, abs(buffer.right[last]) < threshold {
            last -= 1
        }
        let count = min(buffer.frameCount, last + 1 + Int(minimum * buffer.sampleRate))
        return SonicBuffer(left: Array(buffer.left[0..<count]), right: Array(buffer.right[0..<count]), sampleRate: buffer.sampleRate)
    }

    /// The chain every sound ends with: no DC, a tail no longer than it needs,
    /// peaks tamed, a fixed peak level, and edges that start and end at zero.
    public static func master(_ buffer: SonicBuffer, peak: Float, fadeOut: Double = 0.25) -> SonicBuffer {
        let cleaned = trimTail(removeDC(buffer))
        let level = cleaned.peak
        // Only the top few decibels are limited; the rest is plain gain.
        let limited = limit(cleaned, ceiling: level * 0.84)
        return fadeEdges(normalize(limited, peak: peak), fadeIn: 0.003, fadeOut: min(fadeOut, cleaned.duration / 2))
    }
}
