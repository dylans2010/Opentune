import Foundation
import Testing
@testable import RecommendationKit
import RecommendationNative

// Native execution verification (§74) and the audio-intelligence seam:
// the C kernel must produce mathematically established values for known
// signals, the cache contract must actually hit, and the catalog's
// optional PCM seam must default to "unavailable", never to a guess.

@Suite("Native and audio-intelligence verification")
struct NativeAudioTests {
    /// A deterministic full-scale sine at 440 Hz, 44.1 kHz, three seconds.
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
        // RMS of a full-scale sine is 1/sqrt(2) within the frame window.
        #expect(features.rms > 0.68 && features.rms < 0.73)
        // The centroid of a pure tone sits at the tone frequency, within
        // the documented DFT resolution.
        #expect(features.spectral_centroid_hz > 380 && features.spectral_centroid_hz < 520)
        // Analysis is deterministic: the same input yields the same output.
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
        // Zero tempo means "not estimable", which the struct documents.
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
        // Before the fix, the versioned lookup never matched the stored
        // key and every read was a miss.
        let cachedByVersion = await engine.cachedFeatures(for: "track-1", version: "v1")
        #expect(cachedByVersion?.rms == first?.rms)
        let cachedAny = await engine.anyCachedFeatures(for: "track-1")
        #expect(cachedAny != nil)
        let missing = await engine.anyCachedFeatures(for: "track-2")
        #expect(missing == nil)
        let analyzed = await engine.analyzedCount
        // One analysis only: the second read must not re-analyse.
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
        // The buffer must be left untouched by a rejected step.
        #expect(values[1...3].allSatisfy { $0 == 1 })
        let similarity = [1, 0, 0].withUnsafeBufferPointer { left in
            [0, 1, 0].withUnsafeBufferPointer { right in
                rk_cosine_similarity(left.baseAddress, right.baseAddress, 3)
            }
        }
        #expect(similarity == 0)
    }
}
