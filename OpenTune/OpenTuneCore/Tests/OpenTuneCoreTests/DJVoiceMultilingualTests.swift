import Foundation
import Testing
@testable import OpenTuneCore

// Multilingual DJ commentary tests (2026-12-03).
//
// Coverage: every catalog language has a complete template table, every
// context produces a non-nil script in every language, no English
// template string leaks into a non-English script, previews are
// localized per language, and unknown languages still get nothing.
//
// Two deliberate omissions, not bugs: the pick's reason text and
// `DJEngine.elapsedText` are generated in English by `DJEngine`, so
// non-English scripts omit them rather than speaking English through a
// non-English voice. Song titles, artist names, album names and genre
// names are data, not template text, and pass through unchanged — the
// leak checks below target English template wording, never proper nouns.
// A profile with an unsupported language cannot be constructed at all:
// `DJVoiceProfile` derives its language from its voice, so the
// unknown-language case is covered at `supportsCommentaryLanguage` and
// `templates(for:)` level.

private typealias DJVoiceContext = DJVoiceScriptGenerator.Context

private let djVoiceMultiMidday = Date(timeIntervalSince1970: 1_780_318_800) // 2026-06-01 13:00 UTC
private let djVoiceMultiMorning = Date(timeIntervalSince1970: 1_780_300_800) // 2026-06-01 08:00 UTC
private let djVoiceMultiEvening = Date(timeIntervalSince1970: 1_780_347_600) // 2026-06-01 21:00 UTC
private let djVoiceMultiLateNight = Date(timeIntervalSince1970: 1_780_362_000) // 2026-06-02 01:00 UTC

/// One catalog voice per language, in catalog order.
private let djVoiceMultiVoiceIds: [(language: String, voiceId: String)] = [
    ("en-US", "af_heart"), ("en-GB", "bf_alice"), ("es-ES", "ef_dora"),
    ("fr-FR", "ff_siwis"), ("hi-IN", "hf_alpha"), ("it-IT", "if_sara"),
    ("ja-JP", "jf_nezumi"), ("zh-CN", "zf_xiaobei"), ("pt-BR", "pf_dora"),
]

private let djVoiceMultiNonEnglishLanguages = ["es-ES", "fr-FR", "hi-IN", "it-IT", "ja-JP", "zh-CN", "pt-BR"]

/// English template wording. A non-English script must contain none of
/// these (lowercased comparison). Song/artist/album data is excluded on
/// purpose: proper nouns are not template text.
private let djVoiceMultiEnglishFragments = [
    "good morning", "good afternoon", "good evening",
    "up next", "coming up", "thanks for listening", "that wraps up",
    "it's late", "winding down", "picking up the energy", "easing into",
    "moving on to", "switching from", "here's one of your favorites",
    "here's a favorite", "you have played", "you liked this",
    "you last played", "back to a favorite", "with plenty from",
    "this is your", "something new", "you haven't heard",
    "here's an artist", "similar to", "let's get into it",
    "let's take it easy", "welcome back to opentune",
    "welcome to opentune", "the dj is in",
]

private func djVoiceMultiSong(_ id: String, title: String, artist: String) -> Song {
    Song(videoId: id, title: title, artist: artist, durationText: "3:30", genre: "Indie", releaseYear: 1994)
}

private func djVoiceMultiPick() -> DJPick {
    DJPick(
        song: djVoiceMultiSong("song-1", title: "Midnight Static", artist: "The Analogues"),
        reason: DJReason(kind: .similarToSeed, text: "Similar to Title seed by Seed Artist"),
        isNew: true, confidence: 0.8
    )
}

private func djVoiceMultiProfile(language: String) -> DJVoiceProfile {
    let voiceId = djVoiceMultiVoiceIds.first { $0.language == language }?.voiceId ?? "af_heart"
    let profile = DJVoiceProfile(name: "Multi \(language)", voiceId: voiceId)
    #expect(profile.language == language, "Profile language must follow its voice")
    return profile
}

private func djVoiceMultiScript(
    for pick: DJPick? = nil, context: DJVoiceContext = .sessionIntro,
    language: String, memory: MusicMemorySnapshot = .empty,
    mode: DJListeningMode = .forYou, now: Date = djVoiceMultiMidday
) -> String? {
    DJVoiceScriptGenerator.script(
        for: pick, context: context, profile: djVoiceMultiProfile(language: language),
        memory: memory, mode: mode, now: now)
}

private func djVoiceMultiSession(_ song: Song, at date: Date) -> ListeningSession {
    ListeningSession(song: song, startedAt: date, endedAt: date.addingTimeInterval(210), listenedMs: 210_000, trackDurationMs: 210_000, endReason: .finished)
}

private func djVoiceMultiHasEnglishTemplateText(_ script: String) -> Bool {
    let lowered = script.lowercased()
    return djVoiceMultiEnglishFragments.contains { lowered.contains($0) }
}

@Test func djVoiceMultilingualSupportsExactlyTheCatalogLanguages() throws {
    for language in DJVoiceCatalog.languages {
        #expect(DJVoiceScriptGenerator.supportsCommentaryLanguage(language), "\(language) is a catalog language")
    }
    for language in ["de-DE", "pt-PT", "zh-TW", "en", "EN-US", "", "fr", "ja"] {
        #expect(!DJVoiceScriptGenerator.supportsCommentaryLanguage(language), "\(language) is not a catalog language")
    }
}

@Test func djVoiceMultilingualTemplatesExistForEveryCatalogLanguage() throws {
    #expect(DJVoiceCatalog.languages.count == 9)
    for language in DJVoiceCatalog.languages {
        let templates = try #require(DJVoiceLocalizedTemplates.templates(for: language), "Missing table for \(language)")
        #expect(!templates.allTemplateStrings.contains { $0.isEmpty }, "Empty template in \(language)")
        #expect(!templates.allTemplateStrings.contains { $0.contains("Kokoro") }, "Model name in \(language) templates")
        #expect(templates.modeTitles.count == DJListeningMode.allCases.count, "Mode titles incomplete in \(language)")
        for mode in DJListeningMode.allCases {
            #expect(templates.modeTitles[mode.rawValue] != nil, "Missing mode title for \(mode) in \(language)")
        }
    }
    #expect(DJVoiceLocalizedTemplates.templates(for: "de-DE") == nil)
    #expect(DJVoiceLocalizedTemplates.templates(for: "") == nil)
}

@Test func djVoiceMultilingualScriptExistsInEveryContextForEveryLanguage() throws {
    let pick = djVoiceMultiPick()
    let other = djVoiceMultiSong("song-2", title: "Second Light", artist: "Night Drive")
    let contexts: [DJVoiceContext] = [
        .sessionIntro, .songIntro, .artistDiscovery, .favoriteSong, .lateNight,
        .energeticTransition, .relaxedTransition,
        .transition(from: pick.song, to: other), .transition(from: nil, to: other),
        .sessionSummary,
    ]
    for language in DJVoiceCatalog.languages {
        for context in contexts {
            let script = djVoiceMultiScript(for: pick, context: context, language: language)
            #expect(script != nil, "No script for \(language) in \(context)")
            #expect(!(script?.isEmpty ?? true), "Empty script for \(language) in \(context)")
        }
    }
}

@Test func djVoiceMultilingualScriptsContainNoEnglishTemplateText() throws {
    let pick = djVoiceMultiPick()
    let other = djVoiceMultiSong("song-2", title: "Second Light", artist: "Night Drive")
    let contexts: [DJVoiceContext] = [
        .sessionIntro, .songIntro, .artistDiscovery, .favoriteSong, .lateNight,
        .energeticTransition, .relaxedTransition,
        .transition(from: pick.song, to: other), .sessionSummary,
    ]
    for language in djVoiceMultiNonEnglishLanguages {
        for context in contexts {
            let script = try #require(
                djVoiceMultiScript(for: pick, context: context, language: language),
                "No script for \(language) in \(context)")
            #expect(!djVoiceMultiHasEnglishTemplateText(script), "\(language) \(context) leaked English: \(script)")
        }
    }
}

@Test func djVoiceMultilingualSongIntroKeepsTheRealSongAndOmitsTheEnglishReason() throws {
    for language in djVoiceMultiNonEnglishLanguages {
        let script = try #require(djVoiceMultiScript(
            for: djVoiceMultiPick(), context: .songIntro, language: language))
        #expect(script.contains("Midnight Static"))
        #expect(script.contains("The Analogues"))
        #expect(script.contains("1994"), "The localized song line honestly carries the real release year")
        #expect(!script.contains("Similar to"), "The English reason text must not be spoken in \(language)")
    }
}

@Test func djVoiceMultilingualMemoryCountsAreLocalized() throws {
    var memory = MusicMemorySnapshot()
    let song = djVoiceMultiSong("song-1", title: "Midnight Static", artist: "The Analogues")
    for day in 1...3 {
        memory.record(djVoiceMultiSession(song, at: djVoiceMultiMidday.addingTimeInterval(-Double(day) * 86_400)))
    }
    let spanish = try #require(DJVoiceScriptGenerator.script(
        for: djVoiceMultiPick(), context: .songIntro,
        profile: DJVoiceProfile(name: "Detailed ES", voiceId: "ef_dora", commentaryLength: .detailed),
        memory: memory, mode: .forYou, now: djVoiceMultiMidday))
    #expect(spanish.contains("3 veces"), "Three real completions may be reported as three, in Spanish: \(spanish)")
    #expect(!spanish.lowercased().contains("times"))
    let japanese = try #require(DJVoiceScriptGenerator.script(
        for: djVoiceMultiPick(), context: .songIntro,
        profile: DJVoiceProfile(name: "Detailed JA", voiceId: "jf_nezumi", commentaryLength: .detailed),
        memory: memory, mode: .forYou, now: djVoiceMultiMidday))
    #expect(japanese.contains("3回"), "Three real completions may be reported as three, in Japanese: \(japanese)")
    #expect(!japanese.lowercased().contains("times"))
}

@Test func djVoiceMultilingualGreetingFollowsTheHour() throws {
    func spanishGreeting(for date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: return "Buenos días"
        case 12..<17: return "Buenas tardes"
        default: return "Buenas noches"
        }
    }
    let morning = try #require(djVoiceMultiScript(context: .sessionIntro, language: "es-ES", now: djVoiceMultiMorning))
    #expect(morning.contains(spanishGreeting(for: djVoiceMultiMorning)))
    let evening = try #require(djVoiceMultiScript(context: .sessionIntro, language: "es-ES", now: djVoiceMultiEvening))
    #expect(evening.contains(spanishGreeting(for: djVoiceMultiEvening)))
    #expect(morning != evening, "Twelve hours apart, the greeting must change")
    let japaneseMorning = try #require(djVoiceMultiScript(context: .sessionIntro, language: "ja-JP", now: djVoiceMultiMorning))
    let expectedJapaneseGreeting: String
    switch Calendar.current.component(.hour, from: djVoiceMultiMorning) {
    case 5..<12: expectedJapaneseGreeting = "おはようございます"
    case 12..<17: expectedJapaneseGreeting = "こんにちは"
    default: expectedJapaneseGreeting = "こんばんは"
    }
    #expect(japaneseMorning.contains(expectedJapaneseGreeting))
}

@Test func djVoiceMultilingualElapsedTimeIsLocalized() throws {
    var memory = MusicMemorySnapshot()
    let song = djVoiceMultiSong("song-1", title: "Midnight Static", artist: "The Analogues")
    memory.record(djVoiceMultiSession(song, at: djVoiceMultiMidday.addingTimeInterval(-3 * 86_400)))
    let spanish = try #require(DJVoiceScriptGenerator.script(
        for: djVoiceMultiPick(), context: .favoriteSong,
        profile: djVoiceMultiProfile(language: "es-ES"),
        memory: memory, mode: .forYou, now: djVoiceMultiMidday))
    #expect(spanish.contains("3 días"), "Last played 3 days ago, in Spanish: \(spanish)")
    #expect(!spanish.lowercased().contains("days"))
    #expect(!spanish.lowercased().contains("ago"))
}

@Test func djVoiceMultilingualDefaultPreviewIsLocalized() throws {
    #expect(DJVoiceScriptGenerator.defaultPreviewScript()
        == "Hey, welcome back to OpenTune. I've put together some music I think you're going to enjoy. Let's get into it.")
    #expect(DJVoiceScriptGenerator.defaultPreviewScript(language: "en-US")
        == DJVoiceScriptGenerator.defaultPreviewScript())
    let english = DJVoiceScriptGenerator.defaultPreviewScript(language: "en-US")
    for language in djVoiceMultiNonEnglishLanguages {
        let preview = DJVoiceScriptGenerator.defaultPreviewScript(language: language)
        #expect(!preview.isEmpty)
        #expect(preview != english, "Preview for \(language) must not be the English line")
        #expect(!djVoiceMultiHasEnglishTemplateText(preview), "Preview for \(language) leaked English: \(preview)")
    }
    #expect(DJVoiceScriptGenerator.defaultPreviewScript(language: "ja-JP").contains("OpenTune"))
    #expect(DJVoiceScriptGenerator.defaultPreviewScript(language: "de-DE") == english, "Unknown language falls back to the generic English preview line")
}

@Test func djVoiceMultilingualPreviewScriptsAreLocalized() throws {
    let contexts: [DJVoiceContext] = [
        .sessionIntro, .songIntro, .artistDiscovery, .favoriteSong, .lateNight,
        .energeticTransition, .relaxedTransition, .sessionSummary,
    ]
    for language in djVoiceMultiNonEnglishLanguages {
        let profile = djVoiceMultiProfile(language: language)
        for context in contexts {
            let preview = DJVoiceScriptGenerator.previewScript(
                for: context, profile: profile, pick: nil, now: djVoiceMultiLateNight)
            #expect(!preview.isEmpty)
            #expect(!djVoiceMultiHasEnglishTemplateText(preview), "\(language) \(context) preview leaked English: \(preview)")
        }
    }
    let frenchSummary = DJVoiceScriptGenerator.previewScript(
        for: .sessionSummary, profile: djVoiceMultiProfile(language: "fr-FR"), pick: nil)
    #expect(frenchSummary.contains("Merci"))
}

@Test func djVoiceMultilingualUnknownLanguageHasNoCommentary() throws {
    #expect(!DJVoiceScriptGenerator.supportsCommentaryLanguage("de-DE"))
    #expect(!DJVoiceScriptGenerator.supportsCommentaryLanguage("xx-YY"))
    #expect(DJVoiceLocalizedTemplates.templates(for: "de-DE") == nil)
    #expect(DJVoiceLocalizedTemplates.templates(for: "xx-YY") == nil)
}

@Test func djVoiceMultilingualEnglishBehaviorIsUnchanged() throws {
    let script = try #require(djVoiceMultiScript(for: djVoiceMultiPick(), context: .songIntro, language: "en-US"))
    #expect(script.contains("Up next"))
    #expect(script.contains("Midnight Static"))
    #expect(script.contains("Similar to Title seed by Seed Artist"), "English scripts still speak the reason verbatim")
    let british = try #require(djVoiceMultiScript(context: .sessionIntro, language: "en-GB", now: djVoiceMultiMorning))
    #expect(british.contains("Good morning") || british.contains("Good afternoon") || british.contains("Good evening"))
}
