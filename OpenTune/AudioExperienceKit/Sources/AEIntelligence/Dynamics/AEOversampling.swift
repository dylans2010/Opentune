import Foundation

/// 4x polyphase windowed-sinc oversampler used for true-peak measurement.
public struct AEOversampler4x: Sendable {
    public static let factor = 4
    private let tapsPerPhase: Int
    private let coefficients: [[Double]]

    public init(tapsPerPhase: Int = 16) {
        let taps = max(4, tapsPerPhase)
        self.tapsPerPhase = taps
        let totalTaps = taps * AEOversampler4x.factor
        var prototype = [Double](repeating: 0, count: totalTaps)
        let center = Double(totalTaps - 1) / 2
        let cutoff = 0.5 / Double(AEOversampler4x.factor) * 0.96
        for index in 0..<totalTaps {
            let x = Double(index) - center
            let sinc = abs(x) < 1e-9 ? 1 : sin(2 * Double.pi * cutoff * x) / (2 * Double.pi * cutoff * x)
            let window = 0.42 - 0.5 * cos(2 * Double.pi * Double(index) / Double(totalTaps - 1))
                + 0.08 * cos(4 * Double.pi * Double(index) / Double(totalTaps - 1))
            prototype[index] = sinc * window
        }
        var phases: [[Double]] = []
        for phase in 0..<AEOversampler4x.factor {
            var weights = [Double](repeating: 0, count: taps)
            var sum = 0.0
            for tap in 0..<taps {
                let weight = prototype[tap * AEOversampler4x.factor + phase]
                weights[tap] = weight
                sum += weight
            }
            if sum != 0 { weights = weights.map { $0 / sum } }
            phases.append(weights)
        }
        self.coefficients = phases
    }

    /// Returns the 4x oversampled signal.
    public func upsample(_ input: [Float]) -> [Float] {
        guard !input.isEmpty else { return [] }
        var output = [Float](repeating: 0, count: input.count * AEOversampler4x.factor)
        for sample in 0..<input.count {
            for phase in 0..<AEOversampler4x.factor {
                var sum = 0.0
                for tap in 0..<tapsPerPhase {
                    let index = sample - tap
                    guard index >= 0 else { continue }
                    sum += Double(input[index]) * coefficients[phase][tap]
                }
                output[sample * AEOversampler4x.factor + phase] = Float(sum)
            }
        }
        return output
    }

    public func truePeak(_ channels: [[Float]]) -> Float {
        var peak: Float = 0
        for channel in channels {
            for value in upsample(channel) { peak = max(peak, abs(value)) }
        }
        return peak
    }
}
