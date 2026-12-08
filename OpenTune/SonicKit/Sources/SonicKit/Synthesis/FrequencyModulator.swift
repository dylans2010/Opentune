import Accelerate
import Foundation

public struct FrequencyModulator: Sendable {
    public let sampleRate: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    public func render(carrier: Float, ratio: Float, index: [Float]) -> [Float] {
        guard !index.isEmpty else { return [] }
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let modulator = oscillator.render(.sine, frequency: carrier * ratio, frameCount: index.count)
        let carrierIncrement = 2 * Double.pi * Double(carrier) / sampleRate
        var phases = [Float](repeating: 0, count: index.count)
        var current = 0.0
        for sample in index.indices {
            phases[sample] = Float(current) + index[sample] * modulator[sample]
            current += carrierIncrement
            if current >= 2 * .pi { current -= 2 * .pi }
        }
        return vForce.sin(phases)
    }

    public func lfo(rate: Float, frameCount: Int, phase: Float = 0) -> [Float] {
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let wave = oscillator.render(.sine, frequency: rate, frameCount: frameCount, phase: phase)
        return vDSP.add(0.5, vDSP.multiply(0.5, wave))
    }

    public func tremolo(rate: Float, depth: Float, frameCount: Int, phase: Float = 0) -> [Float] {
        vDSP.add(1, vDSP.multiply(-depth, lfo(rate: rate, frameCount: frameCount, phase: phase)))
    }

    public func vibrato(frequency: Float, cents: Float, rate: Float, frameCount: Int, phase: Float = 0) -> [Float] {
        let oscillator = OscillatorEngine(sampleRate: sampleRate)
        let wave = oscillator.render(.sine, frequency: rate, frameCount: frameCount, phase: phase)
        let depth = frequency * (pow(2, cents / 1200) - 1)
        return vDSP.add(frequency, vDSP.multiply(depth, wave))
    }
}
