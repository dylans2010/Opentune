import AEFoundation
import Foundation

public struct AELinearPhaseFIR: Sendable, Hashable {
    public var coefficients: [Double]
    public var sampleRate: Double

    public init(coefficients: [Double], sampleRate: Double) {
        self.coefficients = coefficients
        self.sampleRate = sampleRate
    }

    public var taps: Int { coefficients.count }
    public var latencyFrames: Int { taps / 2 }

    public var isSymmetric: Bool {
        guard taps > 1 else { return true }
        for index in 0..<(taps / 2) where abs(coefficients[index] - coefficients[taps - 1 - index]) > 1e-12 {
            return false
        }
        return true
    }

    public func response(at frequency: Double) -> AEComplexResponse {
        guard sampleRate > 0, frequency >= 0 else { return AEComplexResponse(magnitude: 0, phaseRadians: 0) }
        let omega = 2 * Double.pi * frequency / sampleRate
        var real = 0.0
        var imaginary = 0.0
        for (index, coefficient) in coefficients.enumerated() {
            real += coefficient * cos(-omega * Double(index))
            imaginary += coefficient * sin(-omega * Double(index))
        }
        let magnitude = (real * real + imaginary * imaginary).squareRoot()
        return AEComplexResponse(magnitude: magnitude, phaseRadians: atan2(imaginary, real))
    }

    public func magnitudeDB(at frequency: Double) -> Double {
        response(at: frequency).magnitudeDB
    }
}

public enum LinearPhaseFIRDesigner {

    public enum Window: String, Sendable, CaseIterable, Hashable {
        case rectangular
        case blackman
        case hann

        public var displayName: String {
            switch self {
            case .rectangular: "Rectangular"
            case .blackman: "Blackman"
            case .hann: "Hann"
            }
        }
    }

    public static func design(
        bands: [AEEQBand],
        sampleRate: Double,
        taps requestedTaps: Int = 511,
        window: Window = .rectangular
    ) -> AELinearPhaseFIR {
        let taps = max(31, min(requestedTaps | 1, 8_193))
        guard sampleRate > 0 else {
            var identity = [Double](repeating: 0, count: taps)
            identity[taps / 2] = 1
            return AELinearPhaseFIR(coefficients: identity, sampleRate: sampleRate)
        }

        let designer = ParametricEQDesigner(sampleRate: sampleRate, bands: bands)
        let half = (taps - 1) / 2
        var amplitudes = [Double](repeating: 0, count: half + 1)
        for bin in 0...half {
            let frequency = Double(bin) * sampleRate / Double(taps)
            let magnitude = pow(10, designer.magnitudeDB(at: frequency) / 20)
            amplitudes[bin] = magnitude
        }

        var kernel = [Double](repeating: 0, count: taps)
        for index in 0..<taps {
            let offset = Double(index - half)
            var sum = amplitudes[0]
            if half > 0 {
                for bin in 1...half {
                    let weight: Double = (bin == half && taps % 2 == 0) ? 1 : 2
                    let phase: Double = 2 * Double.pi * Double(bin) * offset / Double(taps)
                    sum += weight * amplitudes[bin] * cos(phase)
                }
            }
            kernel[index] = sum / Double(taps)
        }

        switch window {
        case .rectangular:
            break
        case .hann:
            for index in 0..<taps {
                let phase: Double = 2 * Double.pi * Double(index) / Double(taps - 1)
                let factor: Double = 0.5 - 0.5 * cos(phase)
                kernel[index] *= factor
            }
        case .blackman:
            for index in 0..<taps {
                let phase: Double = 2 * Double.pi * Double(index) / Double(taps - 1)
                let factor: Double = 0.42 - 0.5 * cos(phase) + 0.08 * cos(2 * phase)
                kernel[index] *= factor
            }
        }

        let reference = min(sampleRate * 0.02, 200)
        let fir = AELinearPhaseFIR(coefficients: kernel, sampleRate: sampleRate)
        let referenceMagnitude = fir.response(at: reference).magnitude
        if referenceMagnitude > 1e-12 {
            kernel = kernel.map { $0 / referenceMagnitude }
        }
        return AELinearPhaseFIR(coefficients: kernel, sampleRate: sampleRate)
    }
}
