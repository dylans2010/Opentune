import Accelerate
import Foundation

/// Fixed biquad filters (through vDSP) and a swept state-variable filter for
/// cutoffs that move.
public struct FilterProcessor: Sendable {
    public enum Kind: Sendable {
        case lowpass
        case highpass
        case bandpass
        case lowShelf(gainDB: Float)
        case highShelf(gainDB: Float)
    }

    public let sampleRate: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    /// Robert Bristow-Johnson's cookbook coefficients, as `[b0, b1, b2, a1, a2]`
    /// normalized by `a0`.
    public func coefficients(_ kind: Kind, frequency: Float, q: Float = 0.7071) -> [Double] {
        let clamped = Double(min(max(frequency, 10), Float(sampleRate) * 0.45))
        let omega = 2 * Double.pi * clamped / sampleRate
        let cosine = cos(omega)
        let alpha = sin(omega) / (2 * Double(max(q, 0.05)))
        let b0, b1, b2, a0, a1, a2: Double
        switch kind {
        case .lowpass:
            b0 = (1 - cosine) / 2; b1 = 1 - cosine; b2 = (1 - cosine) / 2
            a0 = 1 + alpha; a1 = -2 * cosine; a2 = 1 - alpha
        case .highpass:
            b0 = (1 + cosine) / 2; b1 = -(1 + cosine); b2 = (1 + cosine) / 2
            a0 = 1 + alpha; a1 = -2 * cosine; a2 = 1 - alpha
        case .bandpass:
            b0 = alpha; b1 = 0; b2 = -alpha
            a0 = 1 + alpha; a1 = -2 * cosine; a2 = 1 - alpha
        case .lowShelf(let gainDB):
            let amplitude = pow(10, Double(gainDB) / 40)
            let root = 2 * amplitude.squareRoot() * alpha
            b0 = amplitude * ((amplitude + 1) - (amplitude - 1) * cosine + root)
            b1 = 2 * amplitude * ((amplitude - 1) - (amplitude + 1) * cosine)
            b2 = amplitude * ((amplitude + 1) - (amplitude - 1) * cosine - root)
            a0 = (amplitude + 1) + (amplitude - 1) * cosine + root
            a1 = -2 * ((amplitude - 1) + (amplitude + 1) * cosine)
            a2 = (amplitude + 1) + (amplitude - 1) * cosine - root
        case .highShelf(let gainDB):
            let amplitude = pow(10, Double(gainDB) / 40)
            let root = 2 * amplitude.squareRoot() * alpha
            b0 = amplitude * ((amplitude + 1) + (amplitude - 1) * cosine + root)
            b1 = -2 * amplitude * ((amplitude - 1) + (amplitude + 1) * cosine)
            b2 = amplitude * ((amplitude + 1) + (amplitude - 1) * cosine - root)
            a0 = (amplitude + 1) - (amplitude - 1) * cosine + root
            a1 = 2 * ((amplitude - 1) - (amplitude + 1) * cosine)
            a2 = (amplitude + 1) - (amplitude - 1) * cosine - root
        }
        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    public func apply(_ kind: Kind, frequency: Float, q: Float = 0.7071, to signal: [Float]) -> [Float] {
        guard !signal.isEmpty,
              var biquad = vDSP.Biquad(
                  coefficients: coefficients(kind, frequency: frequency, q: q),
                  channelCount: 1,
                  sectionCount: 1,
                  ofType: Float.self
              ) else { return signal }
        return biquad.apply(input: signal)
    }

    public func apply(_ kind: Kind, frequency: Float, q: Float = 0.7071, to buffer: SonicBuffer) -> SonicBuffer {
        SonicBuffer(
            left: apply(kind, frequency: frequency, q: q, to: buffer.left),
            right: apply(kind, frequency: frequency, q: q, to: buffer.right),
            sampleRate: buffer.sampleRate
        )
    }

    public enum SweptResponse: Sendable {
        case lowpass
        case bandpass
    }

    /// Filters along `cutoffs`, one cutoff per sample, with a zero-delay-feedback
    /// state-variable filter that stays stable however fast the cutoff moves.
    public func swept(_ response: SweptResponse, cutoffs: [Float], q: Float = 0.7071, to signal: [Float]) -> [Float] {
        let count = min(signal.count, cutoffs.count)
        guard count > 0 else { return [] }
        let limit = Float(sampleRate) * 0.45
        let scale = Float.pi / Float(sampleRate)
        let warped = vForce.tan(cutoffs[0..<count].map { min(max($0, 10), limit) * scale })
        let damping = 1 / max(q, 0.05)
        var output = [Float](repeating: 0, count: count)
        var first: Float = 0
        var second: Float = 0
        for index in 0..<count {
            let g = warped[index]
            let a1 = 1 / (1 + g * (g + damping))
            let a2 = g * a1
            let a3 = g * a2
            let v3 = signal[index] - second
            let v1 = a1 * first + a2 * v3
            let v2 = second + a2 * first + a3 * v3
            first = 2 * v1 - first
            second = 2 * v2 - second
            output[index] = response == .lowpass ? v2 : v1 * damping
        }
        return output
    }
}
