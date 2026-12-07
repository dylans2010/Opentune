import XCTest
import Foundation
import AEFoundation
@testable import AEStudio

/// A synthetic vowel with known formants proves that the post-WSOLA envelope stage keeps the
/// resonances in place while the harmonic series moves.
final class FormantPreservationTests: XCTestCase {
    private func vowel(seconds: Double = 0.6, sampleRate: Double = 48_000) -> [Float] {
        let count = Int(seconds * sampleRate)
        let fundamental = 120.0
        var samples = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let time = Double(index) / sampleRate
            var value = 0.0
            for harmonic in 1...40 {
                let frequency = fundamental * Double(harmonic)
                guard frequency < 8_000 else { break }
                let first = exp(-pow((frequency - 700) / 160, 2))
                let second = 0.8 * exp(-pow((frequency - 1_200) / 220, 2))
                let amplitude = (first + second + 0.03) / Double(harmonic)
                value += amplitude * sin(2 * Double.pi * frequency * time)
            }
            samples[index] = Float(value * 0.2)
        }
        return samples
    }

    private func process(_ samples: [Float], semitones: Double, formantPreservation: Bool) throws -> [Float] {
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .mono, codec: "F32")
        let input = AEFloatPCM(format: format, channels: [samples])
        let controller = try AEPitchTempoController(
            sampleRate: 48_000,
            channelCount: 1,
            configuration: AEPitchTempoConfiguration(speed: 1, semitones: semitones, formantPreservation: formantPreservation)
        )
        return try controller.process(input).channels[0]
    }

    /// Largest magnitude in a band after smoothing the log spectrum.
    private func peak(in samples: [Float], between low: Double, and high: Double) -> Double? {
        let window = 8_192
        guard samples.count >= window else { return nil }
        let start = (samples.count - window) / 2
        let slice = Array(samples[start..<(start + window)])
        guard let envelope = FormantPreserver.spectralEnvelope(of: slice) else { return nil }
        let binHz = 48_000.0 / Double(window)
        let magnitudes = Array(envelope.prefix(window / 2))
        let lowerBin = max(1, Int(low / binHz))
        let upperBin = min(magnitudes.count - 1, Int(high / binHz))
        guard lowerBin < upperBin else { return nil }
        var best = lowerBin
        for index in lowerBin...upperBin where magnitudes[index] > magnitudes[best] { best = index }
        return Double(best) * binHz
    }

    func testUnityTranspositionIsBitExactEvenWithFormantRequest() throws {
        let samples = vowel(seconds: 0.2)
        let output = try process(samples, semitones: 0, formantPreservation: true)
        XCTAssertEqual(output.count, samples.count)
        XCTAssertEqual(output, samples)
    }

    func testFormantsStayPutWhileHarmonicsShift() throws {
        let samples = vowel()
        let shifted = try process(samples, semitones: 5, formantPreservation: false)
        let preserved = try process(samples, semitones: 5, formantPreservation: true)
        let originalFirst = try XCTUnwrap(peak(in: samples, between: 500, and: 900))
        let shiftedFirst = try XCTUnwrap(peak(in: shifted, between: 500, and: 1_200))
        let preservedFirst = try XCTUnwrap(peak(in: preserved, between: 500, and: 900))
        XCTAssertEqual(originalFirst, 832, accuracy: 90)
        XCTAssertGreaterThan(shiftedFirst, originalFirst * 1.15, "WSOLA without preservation must move formants")
        XCTAssertEqual(preservedFirst, originalFirst, accuracy: 90, "The envelope stage must restore the formant")
    }

    func testPreservationInterpolatesToMonoAndStereo() throws {
        let mono = vowel(seconds: 0.1)
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .stereo, codec: "F32")
        let controller = try AEPitchTempoController(
            sampleRate: 48_000,
            channelCount: 2,
            configuration: AEPitchTempoConfiguration(speed: 1, semitones: 3, formantPreservation: true)
        )
        let output = try controller.process(AEFloatPCM(format: format, channels: [mono, mono]))
        XCTAssertEqual(output.channelCount, 2)
        XCTAssertEqual(output.channels[0].count, output.channels[1].count)
    }
}
