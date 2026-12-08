import Accelerate
import Foundation

/// Placement and width in the stereo field.
public enum StereoProcessor {
    /// A mono signal at an equal-power position from -1 (left) to 1 (right).
    public static func pan(_ mono: [Float], position: Float, sampleRate: Double) -> SonicBuffer {
        var buffer = SonicBuffer(frameCount: mono.count, sampleRate: sampleRate)
        buffer.mix(mono: mono, pan: position)
        return buffer
    }

    /// Widens a mono signal by delaying one ear a few milliseconds (the Haas
    /// effect) and blending the delayed copy back, which keeps it centered.
    public static func spread(_ mono: [Float], delay: Double, amount: Float, sampleRate: Double) -> SonicBuffer {
        let offset = max(Int(delay * sampleRate), 0)
        var delayed = [Float](repeating: 0, count: mono.count)
        if offset < mono.count {
            delayed.replaceSubrange(offset..., with: mono[0..<(mono.count - offset)])
        }
        let blend = min(max(amount, 0), 1)
        let left = vDSP.add(vDSP.multiply(1 - blend * 0.5, mono), vDSP.multiply(blend * 0.5, delayed))
        let right = vDSP.add(vDSP.multiply(1 - blend, mono), vDSP.multiply(blend, delayed))
        return SonicBuffer(left: left, right: right, sampleRate: sampleRate)
    }

    /// Scales the difference between the channels: 0 is mono, 1 is unchanged,
    /// above 1 is wider.
    public static func width(_ buffer: SonicBuffer, amount: Float) -> SonicBuffer {
        let mid = vDSP.multiply(0.5, vDSP.add(buffer.left, buffer.right))
        let side = vDSP.multiply(0.5 * amount, vDSP.subtract(buffer.left, buffer.right))
        return SonicBuffer(left: vDSP.add(mid, side), right: vDSP.subtract(mid, side), sampleRate: buffer.sampleRate)
    }

    /// How alike the channels are: 1 is mono, 0 is unrelated, negative is out of phase.
    public static func correlation(_ buffer: SonicBuffer) -> Float {
        let energy = (vDSP.sumOfSquares(buffer.left) * vDSP.sumOfSquares(buffer.right)).squareRoot()
        return energy > 0 ? vDSP.dot(buffer.left, buffer.right) / energy : 1
    }
}
