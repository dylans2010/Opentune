import Foundation
import Testing
@testable import RecommendationKit
import RecommendationNative

@Suite("Native and audio-intelligence verification")
struct NativeAudioTests {
    private static func sine(
        frequency: Double = 440,
        sampleRate: Double = 44_100,
        seconds: Double = 1.5
    ) -> [Float] {
        let count = Int(sampleRate * seconds)
        var samples = [Float]()
        samples.reserveCapacity(count)
        for index in 0..<count {
            samples.append(Float(sin(2 * Double.pi * frequency * Double(index) / sampleRate)))
        }
        return samples
    }

    @Test("The C audio kernel measures a known signal correctly")
    func kernelOnSineWave() {
        let samples = Self.sine()
        let features = AudioIntelligenceEngine.analyse(samples: samples, sampleRate: 44_100)
        guard let features else { Issue.record("analysis returned nil"); return }
        #expect(features.analyzed_frames > 0)
        #expect(features.rms > 0.68 && features.rms < 0.73)
        #expect(features.spectral_centroid_hz > 380 && features.spectral_centroid_hz < 520)
        let again = AudioIntelligenceEngine.analyse(samples: samples, sampleRate: 44_100)
        #expect(again?.rms == features.rms)
        #expect(again?.spectral_flux == features.spectral_flux)
    }

    @Test("Silence analyses as silence, never as fabricated features")
    func kernelOnSilence() {
        let samples = [Float](repeating: 0, count: 44_100)
        let features = AudioIntelligenceEngine.analyse(samples: samples, sampleRate: 44_100)
        guard let features else { Issue.record("analysis returned nil"); return }
        #expect(features.rms == 0)
        #expect(features.spectral_flux == 0)
        #expect(features.tempo_bpm == 0)
    }

    @Test("The analysis cache actually hits and the version lookup works")
    func cacheContract() async {
        let engine = AudioIntelligenceEngine()
        let samples = Self.sine(frequency: 220, seconds: 0.8)
        let first = await engine.features(
            for: "track-1", version: "v1", samples: samples, sampleRate: 44_100
        )
        #expect(first != nil)
        let cachedByVersion = await engine.cachedFeatures(for: "track-1", version: "v1")
        #expect(cachedByVersion?.rms == first?.rms)
        let cachedAny = await engine.anyCachedFeatures(for: "track-1")
        #expect(cachedAny != nil)
        let missing = await engine.anyCachedFeatures(for: "track-2")
        #expect(missing == nil)
        let analyzed = await engine.analyzedCount
        _ = await engine.features(
            for: "track-1", version: "v1", samples: samples, sampleRate: 44_100
        )
        #expect(await engine.analyzedCount == analyzed)
    }

    @Test("A catalog without local audio reports features as unavailable")
    func catalogSeamDefaultsToUnavailable() async {
        struct Empty: RecommendationCatalog {
            func item(id: String) async -> MusicItem? { nil }
        }
        let catalog = Empty()
        #expect(await catalog.audioSamples(for: "x") == nil)
        #expect(await catalog.libraryItems(limit: 10).isEmpty)
    }

    @Test("Numeric kernels reject invalid input instead of propagating NaN")
    func kernelsRejectGarbage() {
        var values = [Double]([Double.nan, 1, 1, 1])
        let status = values.withUnsafeMutableBufferPointer {
            rk_l2_normalize($0.baseAddress, $0.count)
        }
        #expect(status != 0)
        #expect(values[1...3].allSatisfy { $0 == 1 })
        let similarity = [1, 0, 0].withUnsafeBufferPointer { left in
            [0, 1, 0].withUnsafeBufferPointer { right in
                rk_cosine_similarity(left.baseAddress, right.baseAddress, 3)
            }
        }
        #expect(similarity == 0)
    }
}
