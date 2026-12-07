import Foundation
import AEFoundation

/// Minimal radix-2 complex FFT used by spatial filter design and the stereo up-mixer.
///
/// The transform is iterative, allocates only at construction, and is deterministic.
public struct AEComplexFFT: Sendable {
    public let size: Int
    private let cosine: [Double]
    private let sine: [Double]
    private let reversal: [Int]

    public init(size: Int) throws(AEError) {
        guard size >= 2, size & (size - 1) == 0 else {
            throw AEError(code: .invalidArgument, message: "FFT size \(size) must be a power of two ≥ 2.")
        }
        self.size = size
        var cosine = [Double](repeating: 0, count: size / 2)
        var sine = [Double](repeating: 0, count: size / 2)
        for index in 0..<(size / 2) {
            let angle = -2 * Double.pi * Double(index) / Double(size)
            cosine[index] = cos(angle)
            sine[index] = sin(angle)
        }
        self.cosine = cosine
        self.sine = sine
        var reversal = [Int](repeating: 0, count: size)
        let bits = Int(log2(Double(size)))
        for index in 0..<size {
            var reversed = 0
            var value = index
            for _ in 0..<bits {
                reversed = (reversed << 1) | (value & 1)
                value >>= 1
            }
            reversal[index] = reversed
        }
        self.reversal = reversal
    }

    /// In-place complex transform. `inverse` applies the 1/N scale.
    public func transform(real: inout [Double], imaginary: inout [Double], inverse: Bool = false) {
        precondition(real.count == size && imaginary.count == size)
        for index in 0..<size {
            let target = reversal[index]
            if target > index {
                real.swapAt(index, target)
                imaginary.swapAt(index, target)
            }
        }

        var length = 2
        while length <= size {
            let half = length / 2
            let step = size / length
            for start in stride(from: 0, to: size, by: length) {
                var twiddle = 0
                for offset in 0..<half {
                    let evenIndex = start + offset
                    let oddIndex = evenIndex + half
                    let wr = cosine[twiddle]
                    var wi = sine[twiddle]
                    if inverse { wi = -wi }
                    let oddReal = real[oddIndex] * wr - imaginary[oddIndex] * wi
                    let oddImaginary = real[oddIndex] * wi + imaginary[oddIndex] * wr
                    let evenReal = real[evenIndex]
                    let evenImaginary = imaginary[evenIndex]
                    real[evenIndex] = evenReal + oddReal
                    imaginary[evenIndex] = evenImaginary + oddImaginary
                    real[oddIndex] = evenReal - oddReal
                    imaginary[oddIndex] = evenImaginary - oddImaginary
                    twiddle += step
                }
            }
            length <<= 1
        }

        if inverse {
            let scale = 1.0 / Double(size)
            for index in 0..<size {
                real[index] *= scale
                imaginary[index] *= scale
            }
        }
    }

    /// Magnitude spectrum of a real signal padded/truncated to the FFT size.
    public func magnitude(of signal: [Double]) -> [Double] {
        var real = [Double](repeating: 0, count: size)
        var imaginary = [Double](repeating: 0, count: size)
        let count = min(size, signal.count)
        for index in 0..<count { real[index] = signal[index] }
        transform(real: &real, imaginary: &imaginary)
        return (0..<(size / 2 + 1)).map { bin in
            (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot()
        }
    }

    /// Real impulse response from a one-sided (Hermitian) complex response of length `size/2+1`.
    public func impulseResponse(real: [Double], imaginary: [Double]) -> [Double] {
        precondition(real.count >= size / 2 + 1 && imaginary.count >= size / 2 + 1)
        var spectrumReal = [Double](repeating: 0, count: size)
        var spectrumImaginary = [Double](repeating: 0, count: size)
        for bin in 0...(size / 2) {
            spectrumReal[bin] = real[bin]
            spectrumImaginary[bin] = imaginary[bin]
        }
        for bin in 1..<(size / 2) {
            spectrumReal[size - bin] = real[bin]
            spectrumImaginary[size - bin] = -imaginary[bin]
        }
        transform(real: &spectrumReal, imaginary: &spectrumImaginary, inverse: true)
        return spectrumReal
    }
}

// MARK: - Window helpers

public enum AEWindow {
    public static func hann(_ count: Int) -> [Double] {
        guard count > 1 else { return [1] }
        return (0..<count).map { index in
            0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(count))
        }
    }

    /// Hann with a periodic denominator, suitable for COLA overlap-add at 75 % overlap.
    public static func periodicHann(_ count: Int) -> [Double] {
        guard count > 1 else { return [1] }
        return (0..<count).map { index in
            0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(count))
        }
    }

    public static func kaiser(_ count: Int, beta: Double) -> [Double] {
        guard count > 1 else { return [1] }
        let denominator = besselI0(beta)
        let half = Double(count - 1) / 2
        return (0..<count).map { index in
            let ratio = (Double(index) - half) / half
            return besselI0(beta * (1 - ratio * ratio).squareRoot()) / denominator
        }
    }

    private static func besselI0(_ value: Double) -> Double {
        var sum = 1.0
        var term = 1.0
        let half = value / 2
        for k in 1...24 {
            term *= (half / Double(k)) * (half / Double(k))
            sum += term
        }
        return sum
    }
}
