import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
struct OpenListenifySongLyricsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Open Lyrics for Song in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Plays a song in Listenify, if it isn't already playing, and opens its lyrics. Lyrics are shown inside Listenify only.",
        categoryName: "Lyrics"
    )
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Song")
    var song: ListenifySong

    static var parameterSummary: some ParameterSummary {
        Summary("Open lyrics for \(\.$song) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try $0.openLyrics(for: song) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifySongLyricsIntent.self, .lyrics, "quote.bubble.fill",
        examples: ["Show the lyrics for Blinding Lights in Listenify"],
        parameters: [.required("Song", "The song whose lyrics to open.")],
        content: ["Songs"], features: [.lyrics], foreground: true,
        keywords: ["lyrics", "words", "song"]
    )
}

@available(iOS 27.0, *)
struct GetListenifyLyricsAvailabilityIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Check Lyrics Availability in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Reports whether Listenify has lyrics for the song playing now. It reports availability only and never returns lyric text.",
        categoryName: "Lyrics"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let text = try await siri.run(Self.catalog.id) { try $0.lyricsAvailability() }
        return .result(value: text, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyLyricsAvailabilityIntent.self, .lyrics, "text.magnifyingglass",
        examples: ["Does Listenify have lyrics for this song?"],
        content: ["The song playing now"], features: [.lyrics],
        keywords: ["lyrics", "available"],
        preview: .lyricsAvailability
    )
}

@available(iOS 27.0, *)
struct SetListenifyLyricsTranslationIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Listenify Lyrics Translation"
    static let description: IntentDescription? = IntentDescription(
        "Changes Listenify's lyrics translation preferences: whether lyrics translate automatically, and the language to translate into.",
        categoryName: "Lyrics"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Translate Automatically", description: "On to translate lyrics automatically when they are shown.")
    var automatic: Bool?

    @Parameter(title: "Language", description: "Language code to translate into, such as en, es, fr or ja.")
    var language: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Set Listenify lyrics translation") {
            \.$automatic
            \.$language
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let text = try await siri.run(Self.catalog.id) { try $0.setLyricsTranslation(automatic: automatic, languageCode: language) }
        return .result(value: text, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyLyricsTranslationIntent.self, .lyrics, "translate",
        examples: ["Translate lyrics into Spanish in Listenify", "Turn on automatic lyrics translation in Listenify"],
        parameters: [.optional("Translate Automatically", "On or off."), .optional("Language", "A language code such as es or ja.")],
        features: [.lyrics],
        keywords: ["translate", "translation", "language", "lyrics"]
    )
}

@available(iOS 27.0, *)
struct OpenListenifySingIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Open Sing in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Opens Sing, Listenify's vocal-level control for singing along, for the song playing now. Listenify prepares streamed songs temporarily without turning them into downloads.",
        categoryName: "Lyrics"
    )
    static let supportedModes: IntentModes = .foreground

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try $0.openSing() }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifySingIntent.self, .lyrics, "music.mic",
        examples: ["Open Sing in Listenify", "I want to sing along in Listenify"],
        content: ["The song playing now"], features: [.sing], foreground: true,
        keywords: ["sing", "karaoke", "vocals"]
    )
}

@available(iOS 27.0, *)
struct ExitListenifySingIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Exit Sing in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Turns Sing off for the current song in Listenify and restores the original vocals.",
        categoryName: "Lyrics"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.exitSing() }
        return .result(dialog: "Sing is off.")
    }

    static let catalog = SiriActionDescriptor(
        ExitListenifySingIntent.self, .lyrics, "mic.slash",
        examples: ["Exit Sing in Listenify", "Bring the vocals back in Listenify"],
        features: [.sing],
        keywords: ["sing", "exit", "vocals"]
    )
}

@available(iOS 27.0, *)
extension SiriActionRegistry {
    static let lyricsIntents: [any SiriCataloguedIntent.Type] = [
        OpenListenifySongLyricsIntent.self, GetListenifyLyricsAvailabilityIntent.self, SetListenifyLyricsTranslationIntent.self,
        OpenListenifySingIntent.self, ExitListenifySingIntent.self,
    ]
}
