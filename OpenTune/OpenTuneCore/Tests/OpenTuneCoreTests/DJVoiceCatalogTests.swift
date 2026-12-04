import Foundation
import Testing
@testable import OpenTuneCore

// DJVoice catalog tests (slice E, 2026-12-03; reconciled to the landed
// DJVoiceCatalog.swift the same day).
//
// Dylan's decision (2026-12-03): the FULL multilingual catalog ships from day
// one, not English-first. Every one of the 54 v1.0 voices is synthesizable.
// There is deliberately no English-only carve-out anywhere in this file.
//
// The landed API uses full BCP 47 tags with region ("es-ES", "pt-BR",
// "zh-CN", …) and the Mandarin list carries "zm_yunyang", not "zm_yunjie".
// Language/accent/gender all derive from the voice-id prefix: first letter
// = language family (a = American English, b = British English, e = Spanish,
// f = French, h = Hindi, i = Italian, j = Japanese, p = Brazilian
// Portuguese, z = Mandarin Chinese); second letter = gender (f/m); English
// voices also carry an accent (a = .us, b = .uk), non-English voices nil.

/// (voice id, BCP-47 language, gender) for every Kokoro-82M v1.0 voice.
private let djVoiceAll54: [(id: String, language: String, gender: DJVoiceGender)] = [
    // en-US (20)
    ("af_alloy", "en-US", .female), ("af_aoede", "en-US", .female), ("af_bella", "en-US", .female),
    ("af_heart", "en-US", .female), ("af_jessica", "en-US", .female), ("af_kore", "en-US", .female),
    ("af_nicole", "en-US", .female), ("af_nova", "en-US", .female), ("af_river", "en-US", .female),
    ("af_sarah", "en-US", .female), ("af_sky", "en-US", .female),
    ("am_adam", "en-US", .male), ("am_echo", "en-US", .male), ("am_eric", "en-US", .male),
    ("am_fenrir", "en-US", .male), ("am_liam", "en-US", .male), ("am_michael", "en-US", .male),
    ("am_onyx", "en-US", .male), ("am_puck", "en-US", .male), ("am_santa", "en-US", .male),
    // en-GB (8)
    ("bf_alice", "en-GB", .female), ("bf_emma", "en-GB", .female),
    ("bf_isabella", "en-GB", .female), ("bf_lily", "en-GB", .female),
    ("bm_daniel", "en-GB", .male), ("bm_fable", "en-GB", .male),
    ("bm_george", "en-GB", .male), ("bm_lewis", "en-GB", .male),
    // Spanish (3)
    ("ef_dora", "es-ES", .female), ("em_alex", "es-ES", .male), ("em_santa", "es-ES", .male),
    // French (1)
    ("ff_siwis", "fr-FR", .female),
    // Hindi (4)
    ("hf_alpha", "hi-IN", .female), ("hf_beta", "hi-IN", .female),
    ("hm_omega", "hi-IN", .male), ("hm_psi", "hi-IN", .male),
    // Italian (2)
    ("if_sara", "it-IT", .female), ("im_nicola", "it-IT", .male),
    // Japanese (5)
    ("jf_alpha", "ja-JP", .female), ("jf_gongitsune", "ja-JP", .female),
    ("jf_nezumi", "ja-JP", .female), ("jf_tebukuro", "ja-JP", .female), ("jm_kumo", "ja-JP", .male),
    // Brazilian Portuguese (3)
    ("pf_dora", "pt-BR", .female), ("pm_alex", "pt-BR", .male), ("pm_santa", "pt-BR", .male),
    // Mandarin Chinese (8)
    ("zf_xiaobei", "zh-CN", .female), ("zf_xiaoni", "zh-CN", .female),
    ("zf_xiaoxiao", "zh-CN", .female), ("zf_xiaoyi", "zh-CN", .female),
    ("zm_yunjian", "zh-CN", .male), ("zm_yunxi", "zh-CN", .male),
    ("zm_yunxia", "zh-CN", .male), ("zm_yunyang", "zh-CN", .male),
]

@Test func djVoiceCatalogHasAll54VoicesWithUniqueIds() throws {
    #expect(djVoiceAll54.count == 54)
    #expect(Set(djVoiceAll54.map(\.id)).count == 54)
    #expect(DJVoiceCatalog.expectedVoiceCount == 54)
    #expect(DJVoiceCatalog.all.count == 54)
    #expect(Set(DJVoiceCatalog.all.map(\.id)).count == 54)
    #expect(Set(DJVoiceCatalog.all.map(\.id)) == Set(djVoiceAll54.map(\.id)))
    #expect(DJVoiceCatalog.voiceIds.count == 54)
    #expect(DJVoiceCatalog.all.map(\.id) == DJVoiceCatalog.voiceIds)
}

@Test func djVoiceCatalogCoversEveryLanguageGroup() throws {
    let counts = Dictionary(grouping: DJVoiceCatalog.all, by: \.language).mapValues(\.count)
    #expect(counts == [
        "en-US": 20, "en-GB": 8, "es-ES": 3, "fr-FR": 1, "hi-IN": 4,
        "it-IT": 2, "ja-JP": 5, "pt-BR": 3, "zh-CN": 8,
    ])
    #expect(DJVoiceCatalog.languages == ["en-US", "en-GB", "es-ES", "fr-FR", "hi-IN", "it-IT", "ja-JP", "zh-CN", "pt-BR"])
    #expect(DJVoiceCatalog.voices(forLanguage: "en-US").count == 20)
    #expect(DJVoiceCatalog.voices(forLanguage: "ja-JP").count == 5)
    #expect(DJVoiceCatalog.voices(forLanguage: "zh-CN").count == 8)
    #expect(DJVoiceCatalog.voices(forLanguage: "xx-YY").isEmpty)
}

@Test func djVoiceEveryVoiceIsSynthesizableInV1() throws {
    // Full multilingual catalog from day one (Dylan, 2026-12-03): no language
    // is gated behind a later release, so every entry must be synthesizable.
    #expect(DJVoiceCatalog.all.allSatisfy { $0.isSynthesizableInV1 })
    for expected in djVoiceAll54 {
        #expect(DJVoiceCatalog.entry(for: expected.id)?.isSynthesizableInV1 == true)
    }
}

@Test func djVoiceLanguageAndGenderDeriveFromIdPrefix() throws {
    for expected in djVoiceAll54 {
        let entry = try #require(DJVoiceCatalog.entry(for: expected.id))
        #expect(entry.language == expected.language, "Voice \(expected.id) should be \(expected.language)")
        #expect(entry.gender == expected.gender, "Voice \(expected.id) should be \(expected.gender)")
    }
}

@Test func djVoiceAccentDerivesFromIdPrefixForEnglishOnly() throws {
    for expected in djVoiceAll54 {
        let entry = try #require(DJVoiceCatalog.entry(for: expected.id))
        switch expected.language {
        case "en-US": #expect(entry.accent == .us, "Voice \(expected.id) should be the American accent")
        case "en-GB": #expect(entry.accent == .uk, "Voice \(expected.id) should be the British accent")
        default: #expect(entry.accent == nil, "Voice \(expected.id) should have no accent value")
        }
    }
    #expect(DJVoiceCatalog.language(forVoiceId: "ef_dora") == "es-ES")
    #expect(DJVoiceCatalog.language(forVoiceId: "xx_nope") == nil)
    #expect(DJVoiceCatalog.contains(id: "af_heart"))
    #expect(!DJVoiceCatalog.contains(id: "xx_nope"))
}

@Test func djVoiceGenderBalanceMatchesTheVoicePack() throws {
    #expect(DJVoiceCatalog.voices(forGender: .female).count == 29)
    #expect(DJVoiceCatalog.voices(forGender: .male).count == 25)
    #expect(DJVoiceCatalog.voices(forLanguage: "en-US", gender: .female).count == 11)
    #expect(DJVoiceCatalog.voices(forLanguage: "en-US", gender: .male).count == 9)
}

@Test func djVoiceDefaultVoiceIsAfHeartAndSynthesizable() throws {
    #expect(DJVoiceCatalog.defaultVoiceId == "af_heart")
    let entry = try #require(DJVoiceCatalog.entry(for: DJVoiceCatalog.defaultVoiceId))
    #expect(entry.id == "af_heart")
    #expect(entry.language == "en-US")
    #expect(entry.gender == .female)
    #expect(entry.accent == .us)
    #expect(entry.displayName == "Heart")
    #expect(entry.isSynthesizableInV1)
}

@Test func djVoiceCatalogLookupReturnsNilForUnknownIds() throws {
    #expect(DJVoiceCatalog.entry(for: "xx_unknown") == nil)
    #expect(DJVoiceCatalog.entry(for: "") == nil)
    #expect(DJVoiceCatalog.entry(for: "af_heart2") == nil)
    #expect(DJVoiceCatalog.entry(for: "af-heart") == nil)
    #expect(DJVoiceCatalog.entry(for: "af_heart ") == nil)
    #expect(DJVoiceCatalog.entry(for: "zm_yunjie") == nil, "zm_yunjie is not a v1.0 voice; the Mandarin voice is zm_yunyang")
    #expect(DJVoiceCatalog.entry(for: "zm_yunyang") != nil)
}

@Test func djVoiceCatalogEntryInitDerivesFieldsAndRejectsMalformedIds() throws {
    let entry = try #require(DJVoiceCatalogEntry(id: "jf_nezumi"))
    #expect(entry.displayName == "Nezumi")
    #expect(entry.language == "ja-JP")
    #expect(entry.gender == .female)
    #expect(entry.accent == nil)
    #expect(entry.isSynthesizableInV1)
    #expect(DJVoiceCatalogEntry(id: "xx") == nil)
    #expect(DJVoiceCatalogEntry(id: "af") == nil)
    #expect(DJVoiceCatalogEntry(id: "af_") == nil)
    #expect(DJVoiceCatalogEntry(id: "a_heart") == nil)
    #expect(DJVoiceCatalogEntry(id: "afx_heart") == nil)
    #expect(DJVoiceCatalogEntry(id: "af-heart") == nil)
    #expect(DJVoiceCatalogEntry(id: "af_heart ") == nil)
    #expect(DJVoiceCatalogEntry(id: "zz_unknown") == nil)
}

@Test func djVoiceCatalogAvailabilityReflectsModelDownloadState() throws {
    // The model is an optional on-demand download, so catalog entries start
    // out requiring it; availability is install state, never language.
    for entry in DJVoiceCatalog.all {
        #expect(entry.availability == .requiresModelDownload)
        #expect(entry.resolvedAvailability(modelDownloaded: false) == .requiresModelDownload)
        #expect(entry.resolvedAvailability(modelDownloaded: true) == .available)
    }
}

@Test func djVoiceCatalogDisplayNamesNeverNameTheModel() throws {
    // Dylan's decision (2026-12-03): no user-facing string may contain the
    // model name. Catalog display names are UI strings, so none may contain
    // "Kokoro" (or any other model name) in any casing.
    for entry in DJVoiceCatalog.all {
        #expect(!entry.displayName.isEmpty, "Voice \(entry.id) needs a display name")
        #expect(!entry.displayName.localizedCaseInsensitiveContains("kokoro"), "Display name for \(entry.id) must not name the model")
    }
    for language in DJVoiceCatalog.languages {
        let name = DJVoiceCatalogEntry.languageDisplayName(for: language)
        #expect(!name.isEmpty)
        #expect(!name.localizedCaseInsensitiveContains("kokoro"))
    }
    #expect(DJVoiceCatalogEntry.languageDisplayName(for: "en-US") == "English (US)")
    #expect(DJVoiceCatalogEntry.languageDisplayName(for: "en-GB") == "English (UK)")
    #expect(DJVoiceCatalogEntry.languageDisplayName(for: "es-ES") == "Spanish")
    #expect(DJVoiceCatalogEntry.languageDisplayName(for: "pt-BR") == "Portuguese (Brazil)")
    #expect(DJVoiceCatalogEntry.languageDisplayName(for: "zh-CN") == "Mandarin")
}

@Test func djVoiceCatalogSearchMatchesNameAndId() throws {
    #expect(DJVoiceCatalog.search("") == DJVoiceCatalog.all)
    #expect(DJVoiceCatalog.search("   ") == DJVoiceCatalog.all)
    #expect(DJVoiceCatalog.search("heart").map(\.id) == ["af_heart"])
    #expect(DJVoiceCatalog.search("HEART").map(\.id) == ["af_heart"])
    #expect(DJVoiceCatalog.search("nezumi").map(\.id) == ["jf_nezumi"])
    #expect(DJVoiceCatalog.search("definitely-not-a-voice").isEmpty)
}

@Test func djVoiceCatalogEntryRoundTripsThroughJSON() throws {
    let entry = try #require(DJVoiceCatalog.entry(for: "jf_nezumi"))
    let decoded = try JSONDecoder().decode(DJVoiceCatalogEntry.self, from: JSONEncoder().encode(entry))
    #expect(decoded == entry)
    #expect(decoded.language == "ja-JP")
    #expect(decoded.gender == .female)
}
