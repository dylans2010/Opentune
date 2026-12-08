import Accelerate
import Foundation

public enum StereoProcessor {
    public static func pan(_ mono: [Float], position: Float, sampleRate: Double) -> SonicBuffer {
        var buffer = SonicBuffer(frameCount: mono.count, sampleRate: sampleRate)
        buffer.mix(mono: mono, pan: position)
        return buffer
    }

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

    public static func width(_ buffer: SonicBuffer, amount: Float) -> SonicBuffer {
        let mid = vDSP.multiply(0.5, vDSP.add(buffer.left, buffer.right))
        let side = vDSP.multiply(0.5 * amount, vDSP.subtract(buffer.left, buffer.right))
        return SonicBuffer(left: vDSP.add(mid, side), right: vDSP.subtract(mid, side), sampleRate: buffer.sampleRate)
    }

    public static func correlation(_ buffer: SonicBuffer) -> Float {
        let energy = (vDSP.sumOfSquares(buffer.left) * vDSP.sumOfSquares(buffer.right)).squareRoot()
        return energy > 0 ? vDSP.dot(buffer.left, buffer.right) / energy : 1
    }
}
