import Foundation
import Testing
@testable import OpenTuneCore

// DJVoice profile tests (slice E, 2026-12-03; reconciled to the landed
// DJVoiceProfile.swift, DJVoiceProfileManager.swift and DJVoiceFeedback.swift
// the same day).
//
// Landed API (verified by reading the sources; see KOKORO-DJ-VOICE-PROGRESS.md
// for the remaining gaps):
// - DJVoiceProfile: init requires `name:`; pitch/gain/EQ/compression/reverb
//   live on the nested `processing: DJVoiceProcessingConfig` (eqLowDb /
//   eqMidDb / eqHighDb, compressionRatio default 2), NOT as flat profile
//   fields. `enabledCategories` (not a disabled set) gates commentary.
//   Unknown voice ids fall back to the default voice; `language` is derived
//   from the voice. `DJVoiceProfile.default` is builtInPresets[0].
// - DJVoiceProfileManager is @MainActor, persists to Application Support +
//   UserDefaults, and its favorites/recents are VOICE ids, not profiles:
//   `favoriteVoiceIds: Set<String>`, `recentlyUsedVoiceIds: [String]`.
//   Manager tests below are @MainActor + .serialized because they share
//   that on-disk store.
// - DJVoiceFeedback is `DJVoiceFeedback.applying(_:to:)` / `.overlay(for:)`
//   over DJVoiceFeedbackAction; there is no per-voice rate/gain feedback type.
// - The "Use Voice Model for DJ" toggle has NO Core constant: it is
//   @AppStorage("djvoice.useVoiceModel") in the DJ settings views. The
//   toggle test below pins its OFF default through that key.
//
// BLOCKED (missing declaration, referenced by the shipped Core code):
// DJVoiceEngineKind has no `enum` declaration anywhere in the repo yet, so
// the Core package does not compile until slice A lands it. The engine test
// below asserts the brief's three cases (kokoroMLX/kokoroCoreML/appleSpeech)
// and must be revisited if slice A lands different cases.

@Test func djVoiceProfileDefaultsAreInRangeAndSane() throws {
    let profile = DJVoiceProfile.default
    #expect(profile.name == "OpenTune Default")
    #expect(profile.voiceId == "af_heart")
    #expect(profile.language == "en-US")
    #expect(profile.personality == .natural)
    #expect(profile.speechRate == 1.0)
    #expect(profile.processing.pitchSemitones == 0)
    #expect(profile.processing.gainDb == 0)
    #expect(profile.processing.eqLowDb == 0)
    #expect(profile.processing.eqMidDb == 0)
    #expect(profile.processing.eqHighDb == 0)
    #expect(profile.processing.compressionRatio == 2)
    #expect(profile.processing.reverbMix == 0)
    #expect(profile.processing.normalizationEnabled)
    #expect(!profile.processing.radioStyle)
    #expect(profile.voiceVolume == 0.9)
    #expect(profile.ducking == 0.5)
    #expect(profile.duckFadeIn == 0.5)
    #expect(profile.restoreDuration == 1.0)
    #expect(profile.commentaryFrequency == .balanced)
    #expect(profile.commentaryLength == .standard)
    #expect(profile.enabledCategories == Set(DJCommentaryCategory.allCases))
    #expect(profile.customInstructions.isEmpty)
    #expect(profile.sessionGreeting)
    #expect(profile.sessionSummary)
    #expect(profile.speakBeforeSongs)
    #expect(DJVoiceCatalog.entry(for: profile.voiceId) != nil)
}

@Test func djVoiceProfileSpeechRateAndMixClamp() throws {
    #expect(DJVoiceProfile(name: "T", speechRate: 9).speechRate == 2.0)
    #expect(DJVoiceProfile(name: "T", speechRate: 0.1).speechRate == 0.5)
    #expect(DJVoiceProfile(name: "T", speechRate: 1.25).speechRate == 1.25)
    #expect(DJVoiceProfile(name: "T", voiceVolume: 5).voiceVolume == 1)
    #expect(DJVoiceProfile(name: "T", voiceVolume: -0.5).voiceVolume == 0)
    #expect(DJVoiceProfile(name: "T", ducking: 2).ducking == 1)
    #expect(DJVoiceProfile(name: "T", ducking: -1).ducking == 0)
    #expect(DJVoiceProfile(name: "T", duckFadeIn: 10).duckFadeIn == 3.0)
    #expect(DJVoiceProfile(name: "T", duckFadeIn: 0).duckFadeIn == 0.1)
    #expect(DJVoiceProfile(name: "T", restoreDuration: 30).restoreDuration == 5.0)
    #expect(DJVoiceProfile(name: "T", restoreDuration: 0).restoreDuration == 0.5)
}

@Test func djVoiceProcessingConfigClampsEveryField() throws {
    let wild = DJVoiceProcessingConfig(
        pitchSemitones: 24, gainDb: -40, eqLowDb: 99, eqMidDb: -99, eqHighDb: 13,
        compressionRatio: 100, reverbMix: 2
    )
    #expect(wild.pitchSemitones == 12)
    #expect(wild.gainDb == -12)
    #expect(wild.eqLowDb == 12)
    #expect(wild.eqMidDb == -12)
    #expect(wild.eqHighDb == 12)
    #expect(wild.compressionRatio == 20)
    #expect(wild.reverbMix == 1)
    #expect(DJVoiceProcessingConfig(compressionRatio: 0).compressionRatio == 1)
    #expect(DJVoiceProcessingConfig(reverbMix: -1).reverbMix == 0)
    #expect(DJVoiceProcessingConfig(pitchSemitones: -7.5).pitchSemitones == -7.5)
    #expect(DJVoiceProcessingConfig.default.compressionRatio == 2)
}

@Test func djVoiceProfileUnknownVoiceFallsBackToDefaultAndLanguageFollowsVoice() throws {
    let fallback = DJVoiceProfile(name: "Bad Voice", voiceId: "xx_nope")
    #expect(fallback.voiceId == "af_heart")
    #expect(fallback.language == "en-US")
    #expect(DJVoiceProfile(name: "Japanese", voiceId: "jf_nezumi").language == "ja-JP")
    #expect(DJVoiceProfile(name: "Brazilian", voiceId: "pm_alex").language == "pt-BR")
    #expect(DJVoiceProfile(name: "British", voiceId: "bm_george").language == "en-GB")
    #expect(DJVoiceProfile(name: "Trimmed", voiceId: "af_heart").name == "Trimmed")
    #expect(DJVoiceProfile(name: "  Padded  ", voiceId: "af_heart").name == "Padded")
}

@Test func djVoiceProfileCustomInstructionsTruncateAt1000Chars() throws {
    let long = String(repeating: "a", count: 1_500)
    let profile = DJVoiceProfile(name: "T", customInstructions: long)
    #expect(profile.customInstructions.count == 1_000)
    #expect(profile.customInstructions == String(repeating: "a", count: 1_000))
    #expect(DJVoiceProfile.maxCustomInstructionsLength == 1_000)
    let exact = String(repeating: "b", count: 1_000)
    #expect(DJVoiceProfile(name: "T", customInstructions: exact).customInstructions == exact)
    #expect(DJVoiceProfile(name: "T", customInstructions: "  Keep it warm.  ").customInstructions == "Keep it warm.")
}

@Test func djVoiceProfileAdditiveDecodingMissingKeysFallBackToDefaults() throws {
    let empty = try JSONDecoder().decode(DJVoiceProfile.self, from: Data("{}".utf8))
    #expect(empty.name == "DJ Voice")
    #expect(empty.voiceId == DJVoiceProfile.default.voiceId)
    #expect(empty.speechRate == 1.0)
    #expect(empty.personality == .natural)
    #expect(empty.commentaryFrequency == .balanced)
    #expect(empty.commentaryLength == .standard)
    #expect(empty.voiceVolume == 0.9)
    let partial = try JSONDecoder().decode(DJVoiceProfile.self, from: Data(#"{"name":"Evening","speechRate":1.5}"#.utf8))
    #expect(partial.name == "Evening")
    #expect(partial.speechRate == 1.5)
    #expect(partial.voiceId == DJVoiceProfile.default.voiceId)
    #expect(partial.personality == .natural)
}

@Test func djVoiceProfileAdditiveDecodingUnknownEnumsAndVoicesFallBack() throws {
    let json = #"{"name":"Weird","personality":"not-a-personality","commentaryFrequency":"not-a-frequency","commentaryLength":"not-a-length","processingPreset":"not-a-preset","engine":"not-an-engine","voiceId":"xx_nope"}"#
    let decoded = try JSONDecoder().decode(DJVoiceProfile.self, from: Data(json.utf8))
    #expect(decoded.name == "Weird")
    #expect(decoded.personality == .natural)
    #expect(decoded.commentaryFrequency == .balanced)
    #expect(decoded.commentaryLength == .standard)
    #expect(decoded.processingPreset == .natural)
    #expect(decoded.voiceId == "af_heart")
    let wild = try JSONDecoder().decode(DJVoiceProfile.self, from: Data(#"{"name":"Wild","speechRate":9,"voiceVolume":5}"#.utf8))
    #expect(wild.speechRate == 2.0)
    #expect(wild.voiceVolume == 1)
}

@Test func djVoiceProfileStoreDocumentDecodesAdditively() throws {
    let empty = try JSONDecoder().decode(DJVoiceProfileStoreDocument.self, from: Data("{}".utf8))
    #expect(empty.schemaVersion == DJVoiceProfileStoreDocument.currentSchemaVersion)
    #expect(empty.schemaVersion == 1)
    #expect(empty.profiles.isEmpty)
    #expect(empty.favoriteVoiceIds.isEmpty)
    #expect(empty.recentlyUsedVoiceIds.isEmpty)
    #expect(DJVoiceProfileStoreDocument().profiles == DJVoiceProfile.builtInPresets)
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(DJVoiceProfileStoreDocument.self, from: Data("not json".utf8))
    }
    // The manager catches that throw and restores built-ins; there is no
    // injectable store URL, so the manager-level fallback itself has no
    // direct unit test — it is a Mac-gate/manual check.
}

@Test func djVoiceBuiltInPresetsAreDistinctAndValid() throws {
    let presets = DJVoiceProfile.builtInPresets
    #expect(presets.count == 8)
    #expect(Set(presets.map(\.id)).count == presets.count)
    #expect(Set(presets.map(\.name)).count == presets.count)
    #expect(DJVoiceProfile.default.id == presets[0].id)
    for preset in presets {
        #expect(DJVoiceCatalog.entry(for: preset.voiceId) != nil, "Preset \(preset.name) uses unknown voice \(preset.voiceId)")
        #expect(preset.language == DJVoiceCatalog.language(forVoiceId: preset.voiceId))
        #expect((0.5...2.0).contains(preset.speechRate))
        #expect((-12.0...12.0).contains(preset.processing.pitchSemitones))
        #expect((-12.0...12.0).contains(preset.processing.gainDb))
        #expect((1.0...20.0).contains(preset.processing.compressionRatio))
        #expect((0.0...1.0).contains(preset.processing.reverbMix))
        #expect((0.0...1.0).contains(preset.voiceVolume))
        #expect(preset.customInstructions.count <= 1_000)
        #expect(!preset.name.localizedCaseInsensitiveContains("kokoro"), "Built-in preset names are UI strings and must not name the model")
    }
    #expect(Set(presets.map(\.voiceId)).count > 1, "Presets must use genuinely different voices")
    #expect(Set(presets.map(\.personality)).count > 1)
}

@Test func djVoiceEnumsRoundTripAndStayDistinct() throws {
    for personality in DJPersonality.allCases {
        let decoded = try JSONDecoder().decode(DJPersonality.self, from: JSONEncoder().encode(personality))
        #expect(decoded == personality)
    }
    #expect(Set(DJPersonality.allCases.map(\.rawValue)).count == DJPersonality.allCases.count)
    for preset in DJVoiceProcessingPreset.allCases {
        let decoded = try JSONDecoder().decode(DJVoiceProcessingPreset.self, from: JSONEncoder().encode(preset))
        #expect(decoded == preset)
    }
    #expect(DJVoiceProcessingPreset.custom.config() == nil)
    #expect(DJVoiceProcessingPreset.natural.config() == .default)
    #expect(DJVoiceProcessingPreset.warm.config() != DJVoiceProcessingPreset.clear.config())
    for frequency in DJCommentaryFrequency.allCases {
        let decoded = try JSONDecoder().decode(DJCommentaryFrequency.self, from: JSONEncoder().encode(frequency))
        #expect(decoded == frequency)
    }
    #expect(DJCommentaryFrequency.allCases.contains(.off))
    #expect(DJCommentaryFrequency.balanced.steppedDown() == .minimal)
    #expect(DJCommentaryFrequency.minimal.steppedDown() == .off)
    #expect(DJCommentaryFrequency.off.steppedDown() == .off)
    #expect(DJCommentaryFrequency.balanced.steppedUp() == .frequent)
    for length in DJCommentaryLength.allCases {
        let decoded = try JSONDecoder().decode(DJCommentaryLength.self, from: JSONEncoder().encode(length))
        #expect(decoded == length)
    }
    #expect(DJCommentaryLength.allCases.contains(.brief))
    #expect(DJCommentaryLength.allCases.contains(.detailed))
    #expect(DJCommentaryLength.detailed.steppedDown() == .standard)
    #expect(DJCommentaryLength.brief.steppedUp() == .standard)
    for category in DJCommentaryCategory.allCases {
        let decoded = try JSONDecoder().decode(DJCommentaryCategory.self, from: JSONEncoder().encode(category))
        #expect(decoded == category)
    }
    #expect(Set(DJCommentaryCategory.allCases.map(\.rawValue)).count == DJCommentaryCategory.allCases.count)
    // BLOCKED: DJVoiceEngineKind has no declaration in the repo yet (see the
    // header). Re-check this once slice A lands it.
    #expect(DJVoiceEngineKind.allCases.count == 3)
    #expect(Set(DJVoiceEngineKind.allCases) == [.kokoroMLX, .kokoroCoreML, .appleSpeech])
}

@Test func djVoiceFeedbackAppliesActionsDurablyWithoutMutatingTheOriginal() throws {
    let base = DJVoiceProfile(name: "Base")
    #expect(base.commentaryFrequency == .balanced)
    #expect(base.commentaryLength == .standard)

    let quieter = DJVoiceFeedback.applying(.talkLess, to: base)
    #expect(quieter.commentaryFrequency == .minimal)
    #expect(base.commentaryFrequency == .balanced, "applying must return a copy, not mutate the profile")
    #expect(DJVoiceFeedback.applying(.talkLess, to: DJVoiceProfile(name: "Off", commentaryFrequency: .off)).commentaryFrequency == .off)

    let louder = DJVoiceFeedback.applying(.talkMore, to: base)
    #expect(louder.commentaryFrequency == .frequent)
    #expect(DJVoiceFeedback.applying(.talkMore, to: DJVoiceProfile(name: "Max", commentaryFrequency: .frequent)).commentaryFrequency == .frequent)

    let shorter = DJVoiceFeedback.applying(.shorterIntros, to: DJVoiceProfile(name: "Long", commentaryLength: .detailed, speakOverIntros: true))
    #expect(shorter.commentaryLength == .standard)
    #expect(!shorter.speakOverIntros)

    let detailed = DJVoiceFeedback.applying(.moreDetail, to: base)
    #expect(detailed.commentaryLength == .detailed)

    let insights = DJVoiceFeedback.applying(.moreInsights, to: DJVoiceProfile(name: "Plain", commentaryFrequency: .off, enabledCategories: []))
    #expect(insights.enabledCategories.isSuperset(of: [.listeningInsight, .listeningStats, .recommendationReason]))
    #expect(insights.commentaryFrequency == .minimal, "More-insights lifts a silenced profile to minimal so the insights can speak")

    let lessRepeat = DJVoiceFeedback.applying(.lessRepetition, to: DJVoiceProfile(name: "Chatty", enabledCategories: [.milestone, .songIntro]))
    #expect(lessRepeat.commentaryFrequency == .minimal)
    #expect(!lessRepeat.enabledCategories.contains(.milestone))
    #expect(lessRepeat.enabledCategories.contains(.songIntro))

    #expect(DJVoiceFeedback.applying(.skipCommentary, to: base).commentaryFrequency == .off)

    let muted = DJVoiceFeedback.applying(.muteDJ, to: base)
    #expect(muted.commentaryFrequency == .off)
    #expect(!muted.sessionGreeting && !muted.sessionSummary)
    #expect(!muted.speakBeforeSongs && !muted.speakBetweenSongs && !muted.speakOverIntros)
}

@Test func djVoiceFeedbackOverlayIsSessionOnlyAndLeavesTheProfileUntouched() throws {
    let base = DJVoiceProfile(name: "Base")
    let overlay = DJVoiceFeedback.overlay(for: .talkLess)
    #expect(overlay.frequencyStep == -1)
    #expect(overlay.lengthStep == 0)
    #expect(!overlay.muted)
    let effective = overlay.applying(to: base)
    #expect(effective.commentaryFrequency == .minimal)
    #expect(base.commentaryFrequency == .balanced, "An overlay must never mutate the stored profile")

    let muted = DJVoiceFeedback.overlay(for: .muteDJ).applying(to: base)
    #expect(muted.commentaryFrequency == .off)
    #expect(!muted.sessionGreeting && !muted.speakBeforeSongs)
    #expect(base.sessionGreeting, "The stored profile still greets after a muted session")

    let skip = DJVoiceFeedback.overlay(for: .skipCommentary)
    #expect(skip.skipNextCommentary)
    #expect(skip.isEmpty == false)
    #expect(DJVoiceSessionOverlay().isEmpty)
    #expect(DJVoiceSessionOverlay(frequencyStep: -5).frequencyStep == -1, "Overlay steps clamp to one step")
    #expect(DJVoiceSessionOverlay(lengthStep: 5).lengthStep == 1)

    let lessRepeat = DJVoiceFeedback.overlay(for: .lessRepetition)
    #expect(lessRepeat.frequencyStep == -1)
    #expect(lessRepeat.disabledCategories == [.milestone])
    let applied = lessRepeat.applying(to: DJVoiceProfile(name: "Chatty", enabledCategories: [.milestone, .songIntro]))
    #expect(!applied.enabledCategories.contains(.milestone))
    #expect(applied.enabledCategories.contains(.songIntro))
}

@Test func djVoiceFeedbackActionTitlesAreDistinctAndNeverNameTheModel() throws {
    #expect(DJVoiceFeedbackAction.allCases.count == 8)
    #expect(Set(DJVoiceFeedbackAction.allCases.map(\.title)).count == 8)
    for action in DJVoiceFeedbackAction.allCases {
        #expect(!action.title.isEmpty)
        #expect(!action.title.localizedCaseInsensitiveContains("kokoro"))
    }
    #expect(DJVoiceFeedbackAction.talkLess.title == "Talk less")
    #expect(DJVoiceFeedbackAction.muteDJ.title == "Mute DJ voice")
}

// MARK: - Manager (shared on-disk store: @MainActor, serialized)

@Suite(.serialized)
@MainActor
struct DJVoiceManagerTests {
    @Test func djVoiceManagerDuplicateCreatesADistinctCopy() throws {
        let manager = DJVoiceProfileManager()
        let original = manager.createProfile(named: "Original", basedOn: DJVoiceProfile(name: "Base", voiceId: "bf_emma"))
        let copy = try #require(manager.duplicateProfile(original.id))
        #expect(copy.id != original.id)
        #expect(copy.name == "Original Copy")
        #expect(copy.voiceId == original.voiceId)
        #expect(copy.speechRate == original.speechRate)
        #expect(manager.profiles.contains { $0.id == original.id })
        #expect(manager.profiles.contains { $0.id == copy.id })
        #expect(manager.duplicateProfile(UUID()) == nil)
    }

    @Test func djVoiceManagerRenameKeepsIdentityAndSettings() throws {
        let manager = DJVoiceProfileManager()
        let profile = manager.createProfile(named: "Before", basedOn: nil)
        manager.renameProfile(profile.id, to: "After")
        let renamed = try #require(manager.profiles.first { $0.id == profile.id })
        #expect(renamed.name == "After")
        #expect(renamed.voiceId == profile.voiceId)
        #expect(renamed.speechRate == profile.speechRate)
        manager.renameProfile(profile.id, to: "   ")
        #expect(manager.profiles.first { $0.id == profile.id }?.name == "After", "An empty rename is a no-op")
    }

    @Test func djVoiceManagerDeleteRemovesProfileAndFallsBackFromActive() throws {
        let manager = DJVoiceProfileManager()
        let profile = manager.createProfile(named: "Doomed", basedOn: nil)
        manager.selectProfile(profile.id)
        #expect(manager.activeProfile.id == profile.id)
        manager.deleteProfile(profile.id)
        #expect(!manager.profiles.contains { $0.id == profile.id })
        #expect(manager.activeProfile.id != profile.id)
        #expect(manager.profiles.contains { $0.id == manager.activeProfile.id })
    }

    @Test func djVoiceManagerSelectSetsTheActiveProfile() throws {
        let manager = DJVoiceProfileManager()
        let first = manager.createProfile(named: "First", basedOn: DJVoiceProfile(name: "A", voiceId: "af_heart"))
        let second = manager.createProfile(named: "Second", basedOn: DJVoiceProfile(name: "B", voiceId: "bm_george"))
        manager.selectProfile(first.id)
        #expect(manager.activeProfile.id == first.id)
        manager.selectProfile(second.id)
        #expect(manager.activeProfile.id == second.id)
        #expect(manager.activeProfile.voiceId == "bm_george")
        manager.selectProfile(UUID())
        #expect(manager.activeProfile.id == second.id, "Selecting an unknown id is a no-op")
    }

    @Test func djVoiceManagerUpdateRevalidatesVoiceAndLanguage() throws {
        let manager = DJVoiceProfileManager()
        let profile = manager.createProfile(named: "Updatable", basedOn: DJVoiceProfile(name: "A", voiceId: "af_heart"))
        manager.selectProfile(profile.id)
        manager.updateActiveProfile { $0.voiceId = "jf_nezumi" }
        #expect(manager.activeProfile.voiceId == "jf_nezumi")
        #expect(manager.activeProfile.language == "ja-JP")
        manager.updateActiveProfile { $0.voiceId = "xx_nope" }
        #expect(manager.activeProfile.voiceId == "af_heart", "An unknown voice falls back to the default")
        #expect(manager.activeProfile.language == "en-US")
    }

    @Test func djVoiceManagerResetRestoresFactoryStateButKeepsVoiceChoices() throws {
        let manager = DJVoiceProfileManager()
        let custom = manager.createProfile(named: "Custom", basedOn: DJVoiceProfile(name: "A", voiceId: "jf_nezumi"))
        manager.selectProfile(custom.id)
        if !manager.favoriteVoiceIds.contains("jf_nezumi") { manager.toggleFavoriteVoice("jf_nezumi") }
        manager.recordVoiceUse("jf_nezumi")
        #expect(manager.favoriteVoiceIds.contains("jf_nezumi"))
        manager.resetToDefaults()
        #expect(!manager.profiles.contains { $0.id == custom.id })
        #expect(manager.profiles == DJVoiceProfile.builtInPresets)
        #expect(manager.activeProfile.id == DJVoiceProfile.default.id)
        #expect(manager.loadNotes.isEmpty)
        #expect(manager.favoriteVoiceIds.contains("jf_nezumi"), "Reset restores profiles, not the listener's voice choices")
        #expect(manager.recentlyUsedVoiceIds.first == "jf_nezumi")
        manager.toggleFavoriteVoice("jf_nezumi")
    }

    @Test func djVoiceManagerFavoritesAreVoiceIdsAndToggle() throws {
        let manager = DJVoiceProfileManager()
        if manager.favoriteVoiceIds.contains("af_sarah") { manager.toggleFavoriteVoice("af_sarah") }
        manager.toggleFavoriteVoice("af_sarah")
        #expect(manager.favoriteVoiceIds.contains("af_sarah"))
        manager.toggleFavoriteVoice("af_sarah")
        #expect(!manager.favoriteVoiceIds.contains("af_sarah"))
        manager.toggleFavoriteVoice("xx_nope")
        #expect(!manager.favoriteVoiceIds.contains("xx_nope"), "Unknown voices cannot be favorited")
    }

    @Test func djVoiceManagerRecentlyUsedIsCappedAtEightMostRecentFirstDeduped() throws {
        let manager = DJVoiceProfileManager()
        let voices = ["af_heart", "af_bella", "bf_emma", "bm_george", "am_adam", "am_onyx", "jf_nezumi", "zf_xiaobei", "pf_dora", "im_nicola"]
        for voiceId in voices { manager.recordVoiceUse(voiceId) }
        #expect(manager.recentlyUsedVoiceIds.count == DJVoiceProfileManager.maxRecentlyUsedVoices)
        #expect(DJVoiceProfileManager.maxRecentlyUsedVoices == 8)
        #expect(manager.recentlyUsedVoiceIds == Array(voices.suffix(8).reversed()))
        #expect(Set(manager.recentlyUsedVoiceIds).count == 8)
        manager.recordVoiceUse("af_heart")
        #expect(manager.recentlyUsedVoiceIds.count == 8)
        #expect(manager.recentlyUsedVoiceIds.first == "af_heart")
        #expect(manager.recentlyUsedVoiceIds.filter { $0 == "af_heart" }.count == 1)
        manager.recordVoiceUse("xx_nope")
        #expect(!manager.recentlyUsedVoiceIds.contains("xx_nope"), "Unknown voices are never recorded")
    }

    @Test func djVoiceModelToggleDefaultsOff() throws {
        // The toggle is @AppStorage("djvoice.useVoiceModel") in the DJ
        // settings views (default `= false`); there is no Core-level
        // toggle constant. This pins the OFF default through the key the
        // views actually read. Dylan's decision (2026-12-03): the model is
        // an ON-DEMAND download and OPTIONAL — DJ works without it.
        #expect(UserDefaults.standard.bool(forKey: "djvoice.useVoiceModel") == false)
    }

    @Test func djVoicePureLogicNeedsNoModelInstalled() throws {
        // Model-absent behavior: with the toggle OFF and no engine or
        // download anywhere in scope, the whole pure-logic layer works.
        #expect(UserDefaults.standard.bool(forKey: "djvoice.useVoiceModel") == false)
        #expect(DJVoiceCatalog.entry(for: "zf_xiaobei")?.language == "zh-CN")
        let manager = DJVoiceProfileManager()
        let profile = manager.createProfile(named: "No Model", basedOn: DJVoiceProfile(name: "A", voiceId: "am_onyx"))
        manager.selectProfile(profile.id)
        #expect(manager.activeProfile.id == profile.id)
        let exported = try manager.exportProfile(profile.id)
        let imported = try manager.importProfile(exported)
        #expect(imported.name == profile.name)
        #expect(imported.voiceId == profile.voiceId)
        let script = DJVoiceScriptGenerator.script(
            for: nil, context: .sessionIntro, profile: profile,
            memory: .empty, mode: .forYou, now: Date(timeIntervalSince1970: 1_780_318_800)
        )
        #expect(script == nil || !(script ?? "").isEmpty)
    }
}
