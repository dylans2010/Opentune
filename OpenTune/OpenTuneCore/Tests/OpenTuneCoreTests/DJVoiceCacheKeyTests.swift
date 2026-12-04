import Foundation
import Testing
@testable import OpenTuneCore

// DJVoice cache-key tests (slice E, 2026-12-03; reconciled to the landed API
// the same day).
//
// What landed: `DJVoiceProcessingConfig.fingerprint()` — the deterministic
// fingerprint of the processing settings, used as part of the synthesis
// request's cache key (see DJVoiceProfile.swift). These tests pin that
// fingerprint: same processing values always give the same fingerprint, and
// any processing change gives a different one.
//
// What has NOT landed: a request-level cache-key type. The brief's
// `DJVoiceRequest` (text/voiceId/speechRate/modelVersion/
// processingFingerprint + a `cacheKey`) has no declaration anywhere in the
// repo — the app-side `DJVoicePlaybackCoordinator` builds a
// `DJVoiceRequest(...)` that does not resolve, and no `cacheKey` member
// exists on any type. Request-level tests (same inputs → same key; each
// input change → different key; filesystem-safe, bounded key) are therefore
// BLOCKED on slice A/D landing the request type; add them here when it
// lands, and do not present the fingerprint tests below as verification of
// request caching.

@Test func djVoiceProcessingFingerprintIsDeterministic() throws {
    let first = DJVoiceProcessingConfig.default
    let second = DJVoiceProcessingConfig.default
    #expect(first.fingerprint() == second.fingerprint())
    #expect(!first.fingerprint().isEmpty)
    #expect(DJVoiceProcessingConfig(pitchSemitones: -2, gainDb: 1).fingerprint()
        == DJVoiceProcessingConfig(pitchSemitones: -2, gainDb: 1).fingerprint())
}

@Test func djVoiceProcessingFingerprintChangesWhenAnyProcessingValueChanges() throws {
    let base = DJVoiceProcessingConfig.default
    #expect(DJVoiceProcessingConfig(pitchSemitones: 1).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(gainDb: 1).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(eqLowDb: 2).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(eqMidDb: 2).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(eqHighDb: 2).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(compressionRatio: 4).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(reverbMix: 0.1).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(normalizationEnabled: false).fingerprint() != base.fingerprint())
    #expect(DJVoiceProcessingConfig(radioStyle: true).fingerprint() != base.fingerprint())
}

@Test func djVoiceProcessingFingerprintIsStableText() throws {
    // The fingerprint travels inside cache keys, so it must be plain,
    // bounded, slash-free text.
    let fingerprint = DJVoiceProcessingConfig(
        pitchSemitones: -2, gainDb: 1, eqLowDb: 3, eqMidDb: 0, eqHighDb: -2,
        compressionRatio: 4, reverbMix: 0.15, normalizationEnabled: true, radioStyle: true
    ).fingerprint()
    #expect(!fingerprint.isEmpty)
    #expect(!fingerprint.contains("/"))
    #expect(!fingerprint.contains("\\"))
    #expect(!fingerprint.contains(" "))
    #expect(fingerprint.count <= 128)
}

@Test func djVoiceProcessingFingerprintIgnoresNonProcessingChanges() throws {
    // A profile rename, a different voice, or different custom
    // instructions must not invalidate cached audio that was processed
    // identically; only processing settings matter.
    let base = DJVoiceProfile.default.processing.fingerprint()
    #expect(DJVoiceProfile(name: "Renamed").processing.fingerprint() == base)
    #expect(DJVoiceProfile(name: "Other Voice", voiceId: "bf_emma").processing.fingerprint() == base)
    #expect(DJVoiceProfile(name: "Other Voice", voiceId: "bf_emma", customInstructions: "Be warmer.").processing.fingerprint() == base)
    #expect(DJVoiceProfile(name: "Other Voice", voiceId: "bf_emma", speechRate: 1.5).processing.fingerprint() == base,
             "Speech rate is a synthesis input, not a processing value, so it does not enter this fingerprint")
}

@Test func djVoiceProcessingFingerprintFollowsThePreset() throws {
    let natural = DJVoiceProcessingPreset.natural.config()?.fingerprint()
    #expect(natural == DJVoiceProcessingConfig.default.fingerprint())
    let warm = try #require(DJVoiceProcessingPreset.warm.config())
    let clear = try #require(DJVoiceProcessingPreset.clear.config())
    #expect(warm.fingerprint() != clear.fingerprint())
    #expect(warm.fingerprint() != DJVoiceProcessingConfig.default.fingerprint())
    #expect(DJVoiceProcessingPreset.custom.config() == nil, "Custom has no fixed values")
    let warmProfile = DJVoiceProfile(name: "Warm", processingPreset: .warm)
    #expect(warmProfile.processing.fingerprint() == warm.fingerprint())
}

@Test func djVoiceProcessingFingerprintSeesClampedValuesNotRawOnes() throws {
    // Out-of-range values clamp on construction, so a wild config and the
    // clamped config it becomes must fingerprint identically.
    #expect(DJVoiceProcessingConfig(pitchSemitones: 24).fingerprint() == DJVoiceProcessingConfig(pitchSemitones: 12).fingerprint())
    #expect(DJVoiceProcessingConfig(reverbMix: 2).fingerprint() == DJVoiceProcessingConfig(reverbMix: 1).fingerprint())
    #expect(DJVoiceProcessingConfig(compressionRatio: 0).fingerprint() == DJVoiceProcessingConfig(compressionRatio: 1).fingerprint())
}

@Test func djVoiceProcessingFingerprintIsLocaleIndependent() throws {
    // Two-decimal formatting uses en_US_POSIX, so the fingerprint must not
    // change with the device locale (no comma decimals, no grouping).
    let fingerprint = DJVoiceProcessingConfig(pitchSemitones: 1.5, gainDb: -0.5, reverbMix: 0.25).fingerprint()
    #expect(!fingerprint.contains(","))
    #expect(fingerprint.contains("1.50"))
    #expect(fingerprint.contains("-0.50"))
    #expect(fingerprint.contains("0.25"))
}
