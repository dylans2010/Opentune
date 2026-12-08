import Foundation
import Testing
@testable import OpenTuneCore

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
    #expect(DJVoiceProcessingConfig(pitchSemitones: 24).fingerprint() == DJVoiceProcessingConfig(pitchSemitones: 12).fingerprint())
    #expect(DJVoiceProcessingConfig(reverbMix: 2).fingerprint() == DJVoiceProcessingConfig(reverbMix: 1).fingerprint())
    #expect(DJVoiceProcessingConfig(compressionRatio: 0).fingerprint() == DJVoiceProcessingConfig(compressionRatio: 1).fingerprint())
}

@Test func djVoiceProcessingFingerprintIsLocaleIndependent() throws {
    let fingerprint = DJVoiceProcessingConfig(pitchSemitones: 1.5, gainDb: -0.5, reverbMix: 0.25).fingerprint()
    #expect(!fingerprint.contains(","))
    #expect(fingerprint.contains("1.50"))
    #expect(fingerprint.contains("-0.50"))
    #expect(fingerprint.contains("0.25"))
}
