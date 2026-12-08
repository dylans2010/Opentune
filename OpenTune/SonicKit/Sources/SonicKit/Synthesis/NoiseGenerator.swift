import Foundation

/// Seeded noise. The same seed always gives the same samples, so sounds built
/// on noise are identical from one launch to the next.
public struct NoiseGenerator: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    /// SplitMix64.
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// A value in 0..<1.
    public mutating func nextUnit() -> Float {
        Float(next() >> 40) / Float(1 << 24)
    }

    /// White noise in -1...1.
    public mutating func white(frameCount: Int) -> [Float] {
        (0..<max(frameCount, 0)).map { _ in nextUnit() * 2 - 1 }
    }

    /// Noise whose energy falls 3 dB per octave (Paul Kellet's filter), which
    /// sounds like air rather than hiss.
    public mutating func pink(frameCount: Int) -> [Float] {
        var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
        return (0..<max(frameCount, 0)).map { _ in
            let white = nextUnit() * 2 - 1
            b0 = 0.99886 * b0 + white * 0.0555179
            b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520
            b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522
            b5 = -0.7616 * b5 - white * 0.0168980
            let sample = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
            b6 = white * 0.115926
            return sample * 0.11
        }
    }
}
