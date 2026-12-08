import Foundation
import Testing
@testable import OpenTuneCore

private typealias DJVoiceContext = DJVoiceScriptGenerator.Context

private let djVoiceMorning = Date(timeIntervalSince1970: 1_780_300_800)
private let djVoiceMidday = Date(timeIntervalSince1970: 1_780_318_800)
private let djVoiceEvening = Date(timeIntervalSince1970: 1_780_347_600)
private let djVoiceLateNight = Date(timeIntervalSince1970: 1_780_362_000)

private func djVoiceExpectedGreeting(for date: Date) -> String {
    switch Calendar.current.component(.hour, from: date) {
    case 5..<12: return "Good morning"
    case 12..<17: return "Good afternoon"
    default: return "Good evening"
    }
}

private func djVoiceSong(_ id: String, title: String, artist: String) -> Song {
    Song(videoId: id, title: title, artist: artist, durationText: "3:30", genre: "Indie", releaseYear: 1994)
}

private func djVoicePick() -> DJPick {
    DJPick(
        song: djVoiceSong("song-1", title: "Midnight Static", artist: "The Analogues"),
        reason: DJReason(kind: .similarToSeed, text: "Similar to Title seed by Seed Artist"),
        isNew: true, confidence: 0.8
    )
}

private func djVoiceScript(
    for pick: DJPick? = nil, context: DJVoiceContext = .sessionIntro,
    profile: DJVoiceProfile = .default, memory: MusicMemorySnapshot = .empty,
    mode: DJListeningMode = .forYou, now: Date = djVoiceMidday
) -> String? {
    DJVoiceScriptGenerator.script(for: pick, context: context, profile: profile, memory: memory, mode: mode, now: now)
}

private func djVoiceSession(_ song: Song, at date: Date) -> ListeningSession {
    ListeningSession(song: song, startedAt: date, endedAt: date.addingTimeInterval(210), listenedMs: 210_000, trackDurationMs: 210_000, endReason: .finished)
}

@Test func djVoiceScriptMentionsTheRealSongArtistAndReason() throws {
    let pick = djVoicePick()
    let script = try #require(djVoiceScript(for: pick, context: .songIntro))
    #expect(script.contains("Midnight Static"))
    #expect(script.contains("The Analogues"))
    #expect(script.contains("Similar to Title seed by Seed Artist"))
    #expect(script.contains("1994"), "The song line honestly carries the real release year")
}

@Test func djVoiceScriptNeverInventsListeningStats() throws {
    let script = try #require(djVoiceScript(for: djVoicePick(), context: .songIntro, memory: .empty))
    let lowered = script.lowercased()
    #expect(!lowered.contains("most-played"))
    #expect(!lowered.contains("most played"))
    #expect(!lowered.contains("times this week"))
    #expect(!lowered.contains("times this month"))
    #expect(!lowered.contains("your favourite"))
    #expect(!lowered.contains("your favorite artist"))
    #expect(!lowered.contains("streak"))
    #expect(!lowered.contains("you keep coming back"))
}

@Test func djVoiceScriptReportsRealPlayCountsAndNothingElse() throws {
    var memory = MusicMemorySnapshot()
    let song = djVoiceSong("song-1", title: "Midnight Static", artist: "The Analogues")
    for day in 1...3 {
        memory.record(djVoiceSession(song, at: djVoiceMidday.addingTimeInterval(-Double(day) * 86_400)))
    }
    let script = try #require(djVoiceScript(
        for: djVoicePick(), context: .songIntro,
        profile: DJVoiceProfile(name: "Detailed", commentaryLength: .detailed), memory: memory))
    #expect(script.contains("3 times"), "Three real completions may be reported as three")
    #expect(!script.contains("4 times"))
    #expect(!script.contains("most played"))
}

@Test func djVoiceScriptSessionIntroNamesRealTopArtists() throws {
    var memory = MusicMemorySnapshot()
    let first = djVoiceSong("a-1", title: "First Song", artist: "The Analogues")
    let second = djVoiceSong("b-1", title: "Second Song", artist: "Night Drive")
    memory.record(djVoiceSession(first, at: djVoiceMidday.addingTimeInterval(-86_400)))
    memory.record(djVoiceSession(first, at: djVoiceMidday.addingTimeInterval(-2 * 86_400)))
    memory.record(djVoiceSession(second, at: djVoiceMidday.addingTimeInterval(-3 * 86_400)))
    #expect(memory.topArtists(limit: 2) == ["The Analogues", "Night Drive"])
    let script = try #require(djVoiceScript(
        context: .sessionIntro,
        profile: DJVoiceProfile(name: "Detailed", commentaryLength: .detailed), memory: memory))
    #expect(script.contains("The Analogues"))
    #expect(script.contains("Night Drive"))
}

@Test func djVoiceScriptFrequencyOffReturnsNil() throws {
    let off = DJVoiceProfile(name: "Off", commentaryFrequency: .off)
    #expect(djVoiceScript(for: djVoicePick(), context: .songIntro, profile: off) == nil)
    #expect(djVoiceScript(context: .sessionIntro, profile: off) == nil)
    #expect(djVoiceScript(for: djVoicePick(), context: .lateNight, profile: off, now: djVoiceLateNight) == nil)
}

@Test func djVoiceScriptMinimalFrequencySkipsSongIntrosButKeepsGreetings() throws {
    let minimal = DJVoiceProfile(name: "Minimal", commentaryFrequency: .minimal)
    #expect(djVoiceScript(for: djVoicePick(), context: .songIntro, profile: minimal) == nil)
    #expect(djVoiceScript(for: djVoicePick(), context: .lateNight, profile: minimal) == nil)
    #expect(djVoiceScript(context: .sessionIntro, profile: minimal) != nil)
    #expect(djVoiceScript(context: .sessionSummary, profile: minimal) != nil)
}

@Test func djVoiceScriptDisabledCategoryReturnsNilButOthersStillSpeak() throws {
    let noneEnabled = DJVoiceProfile(name: "Silent", enabledCategories: [])
    #expect(djVoiceScript(for: djVoicePick(), context: .songIntro, profile: noneEnabled) == nil)
    #expect(djVoiceScript(context: .sessionIntro, profile: noneEnabled) == nil)
    let songOnly = DJVoiceProfile(name: "Songs Only", enabledCategories: [.songIntro])
    #expect(djVoiceScript(for: djVoicePick(), context: .songIntro, profile: songOnly) != nil)
    #expect(djVoiceScript(context: .sessionIntro, profile: songOnly) == nil, "Session intro needs .sessionGreeting")
    let noGreeting = DJVoiceProfile(name: "No Greeting", sessionGreeting: false)
    #expect(djVoiceScript(context: .sessionIntro, profile: noGreeting) == nil)
    let noSummary = DJVoiceProfile(name: "No Summary", sessionSummary: false)
    #expect(djVoiceScript(context: .sessionSummary, profile: noSummary) == nil)
    #expect(djVoiceScript(context: .sessionSummary) != nil)
}

@Test func djVoiceScriptBriefIsShorterThanDetailed() throws {
    let brief = try #require(djVoiceScript(
        for: djVoicePick(), context: .songIntro,
        profile: DJVoiceProfile(name: "Brief", commentaryLength: .brief)))
    let detailed = try #require(djVoiceScript(
        for: djVoicePick(), context: .songIntro,
        profile: DJVoiceProfile(name: "Detailed", commentaryLength: .detailed)))
    #expect(brief.count < detailed.count)
    #expect(brief.filter { $0 == "." }.count == 1, "Brief is one short sentence")
    #expect(detailed.filter { $0 == "." }.count == 2, "Detailed carries the lead plus the reason")
    #expect(brief.contains("Midnight Static"))
    #expect(detailed.contains("Midnight Static"))
}

@Test func djVoiceScriptCustomInstructionsCapLengthWithoutInventedFacts() throws {
    let capped = try #require(djVoiceScript(
        for: djVoicePick(), context: .songIntro,
        profile: DJVoiceProfile(name: "Capped", customInstructions: "Keep it brief and short.", commentaryLength: .detailed)))
    #expect(capped.filter { $0 == "." }.count == 1)
    #expect(capped.contains("Midnight Static"))
    #expect(!capped.lowercased().contains("most played"))
    let plain = DJVoiceProfile(name: "Plain", customInstructions: "Address me as Captain.", commentaryLength: .detailed)
    let script = try #require(djVoiceScript(for: djVoicePick(), context: .songIntro, profile: plain))
    #expect(!script.contains("Captain"), "The generator never speaks text the inputs do not contain")
    #expect(script.contains("Midnight Static"))
}

@Test func djVoiceDefaultPreviewScriptHasTheExactText() throws {
    #expect(DJVoiceScriptGenerator.defaultPreviewScript() == "Hey, welcome back to Listenify. I've put together some music I think you're going to enjoy. Let's get into it.")
}

@Test func djVoicePreviewScriptFallsBackToGenericCopyWithoutFakeFacts() throws {
    #expect(DJVoiceScriptGenerator.previewScript(for: .songIntro, profile: .default, pick: nil) == "Up next is a song picked for you.")
    let session = DJVoiceScriptGenerator.previewScript(for: .sessionIntro, profile: .default, now: djVoiceMidday)
    #expect(!session.isEmpty)
    #expect(!session.lowercased().contains("most played"))
    let hour = Calendar.current.component(.hour, from: djVoiceLateNight)
    let latePreview = DJVoiceScriptGenerator.previewScript(for: .lateNight, profile: .default, pick: nil, now: djVoiceLateNight)
    if hour >= 22 || hour < 5 {
        #expect(latePreview.contains("late"))
    } else {
        #expect(latePreview.contains("Winding down"))
    }
}

@Test func djVoiceSessionIntroReferencesTimeOfDay() throws {
    let morning = try #require(djVoiceScript(context: .sessionIntro, now: djVoiceMorning))
    #expect(morning.contains(djVoiceExpectedGreeting(for: djVoiceMorning)))
    let evening = try #require(djVoiceScript(context: .sessionIntro, now: djVoiceEvening))
    #expect(evening.contains(djVoiceExpectedGreeting(for: djVoiceEvening)))
    #expect(morning != evening, "Twelve hours apart, the greeting must change")
}

@Test func djVoiceLateNightScriptFollowsTheActualHourNotTheContextName() throws {
    let pick = djVoicePick()
    let hour = Calendar.current.component(.hour, from: djVoiceLateNight)
    let script = try #require(djVoiceScript(for: pick, context: .lateNight, now: djVoiceLateNight))
    if hour >= 22 || hour < 5 {
        #expect(script.lowercased().contains("late"))
    } else {
        #expect(script.lowercased().contains("winding down"), "A late-night context during the day must not pretend it is night")
    }
    #expect(script.contains("Midnight Static"))
    #expect(!script.lowercased().contains("most played"))
    #expect(!script.lowercased().contains("streak"))
    #expect(djVoiceScript(for: nil, context: .lateNight, now: djVoiceLateNight) == nil, "Late-night commentary needs a pick")
}

@Test func djVoiceNonEnglishProfilesGetLocalizedCommentary() throws {
    for language in DJVoiceCatalog.languages {
        #expect(DJVoiceScriptGenerator.supportsCommentaryLanguage(language))
    }
    #expect(!DJVoiceScriptGenerator.supportsCommentaryLanguage("de-DE"))
    #expect(!DJVoiceScriptGenerator.supportsCommentaryLanguage("en"))
    let japanese = DJVoiceProfile(name: "Japanese", voiceId: "jf_nezumi")
    #expect(japanese.language == "ja-JP")
    let sessionScript = try #require(djVoiceScript(context: .sessionIntro, profile: japanese))
    #expect(!sessionScript.contains("Good morning"))
    #expect(!sessionScript.contains("Good afternoon"))
    #expect(!sessionScript.contains("Good evening"))
    #expect(!sessionScript.contains("welcome back to Listenify"))
    let songScript = try #require(djVoiceScript(for: djVoicePick(), context: .songIntro, profile: japanese))
    #expect(songScript.contains("Midnight Static"))
    #expect(!songScript.contains("Up next is"))
}

@Test func djVoiceEmptyMemoryStillProducesASafeScriptOrNil() throws {
    for context in [DJVoiceContext.sessionIntro, .songIntro, .lateNight] {
        let script = djVoiceScript(for: djVoicePick(), context: context, memory: .empty, now: djVoiceLateNight)
        if let script {
            #expect(!script.isEmpty)
            #expect(!script.lowercased().contains("most played"))
        }
    }
    #expect(djVoiceScript(for: nil, context: .songIntro, memory: .empty) == nil, "A song intro with no pick is nil, not invented")
    let noPick = djVoiceScript(for: nil, context: .sessionIntro, memory: .empty)
    #expect(noPick == nil || !(noPick ?? "").isEmpty)
}

@Test func djVoiceScriptIsDeterministicForTheSameInputs() throws {
    let first = djVoiceScript(for: djVoicePick(), context: .songIntro)
    let second = djVoiceScript(for: djVoicePick(), context: .songIntro)
    #expect(first == second)
    #expect(first != nil)
}

@Test func djVoiceMandatoryHandoffIgnoresCommentaryFrequencyAndCategories() throws {
    let from = djVoiceSong("from", title: "First Track", artist: "First Artist")
    let to = djVoiceSong("to", title: "Next Track", artist: "Next Artist")
    let profile = DJVoiceProfile(name: "Silent", commentaryFrequency: .off, enabledCategories: [])
    let script = try #require(DJVoiceScriptGenerator.script(
        for: nil,
        context: .transition(from: from, to: to),
        profile: profile,
        memory: .empty,
        mode: .forYou,
        now: djVoiceMidday,
        mandatoryHandoff: true
    ))
    #expect(script.contains("First Track"))
    #expect(script.contains("Next Track"))
}
