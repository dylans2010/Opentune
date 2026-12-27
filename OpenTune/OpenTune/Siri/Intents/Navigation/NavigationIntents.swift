import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct OpenListenifyScreenIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Open Listenify Screen"
    static let description: IntentDescription? = IntentDescription(
        "Brings Listenify to the foreground on one of its own screens: Home, Search, a Library section, Now Playing, Lyrics, Rewind, the DJ, Radio, a browse page, a Social page, Transfer, or a Settings page such as Playback, Audio Experience, Clean Music, or Siri & Apple Intelligence. It navigates only; to open a specific song, album, artist or playlist, open that item instead.",
        categoryName: "Navigation",
        searchKeywords: ["open", "show", "go to", "settings", "library", "downloads", "home", "discover", "siri tools"]
    )
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Screen", description: "The Listenify screen to open.")
    var screen: ListenifyScreen

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$screen) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try $0.open(screen) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifyScreenIntent.self, .navigation, "arrow.up.forward.app",
        examples: [
            "Open Downloads in Listenify",
            "Open the Listenify library",
            "Open playback settings in Listenify",
            "Open Clean Music settings in Listenify",
            "Open Audio Experience settings in Listenify",
            "Open the Siri tools directory in Listenify",
            "Open the DJ in Listenify",
        ],
        parameters: [.required("Screen", "Any Listenify screen or settings page.")],
        foreground: true,
        keywords: ["open", "home", "discover", "library", "search", "downloads", "rewind", "dj", "settings", "playback settings", "clean music settings", "siri settings", "blend", "music rooms", "shared playlists"]
    )
}

@available(iOS 27.3, *)
struct OpenListenifyPlaylistIntent: SiriCataloguedIntent, OpenIntent {
    static let title: LocalizedStringResource = "Open Playlist in Listenify"
    static let description: IntentDescription? = IntentDescription("Opens one of the person's playlists in Listenify.", categoryName: "Navigation")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Playlist")
    var target: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try await $0.open(.playlist(target)) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifyPlaylistIntent.self, .navigation, "music.note.list",
        examples: ["Open my Late Night playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["Playlists"], features: [.playlists], foreground: true,
        keywords: ["open", "show", "playlist"]
    )
}

@available(iOS 27.3, *)
struct OpenListenifyArtistIntent: SiriCataloguedIntent, OpenIntent {
    static let title: LocalizedStringResource = "Open Artist in Listenify"
    static let description: IntentDescription? = IntentDescription("Opens an artist's page in Listenify.", categoryName: "Navigation")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Artist")
    var target: ListenifyArtist

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try await $0.open(.artist(target)) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifyArtistIntent.self, .navigation, "music.microphone",
        examples: ["Open The Weeknd in Listenify"],
        parameters: [.required("Artist", "An artist in your library.")],
        content: ["Artists"], foreground: true,
        keywords: ["open", "show", "artist"]
    )
}

@available(iOS 27.3, *)
struct OpenListenifyAlbumIntent: SiriCataloguedIntent, OpenIntent {
    static let title: LocalizedStringResource = "Open Album in Listenify"
    static let description: IntentDescription? = IntentDescription("Opens an album from the library in Listenify.", categoryName: "Navigation")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Album")
    var target: ListenifyAlbum

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try await $0.open(.album(target)) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifyAlbumIntent.self, .navigation, "square.stack",
        examples: ["Open the album After Hours in Listenify"],
        parameters: [.required("Album", "An album in your library.")],
        content: ["Albums"], foreground: true,
        keywords: ["open", "show", "album"]
    )
}

@available(iOS 27.3, *)
struct OpenListenifySongIntent: SiriCataloguedIntent, OpenIntent {
    static let title: LocalizedStringResource = "Open Song in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Plays a song in Listenify, if it isn't already playing, and opens Now Playing. Use it to open a search result.",
        categoryName: "Navigation"
    )
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Song")
    var target: ListenifySong

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try await $0.open(.song(target)) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifySongIntent.self, .search, "music.note",
        examples: ["Open Blinding Lights in Listenify"],
        parameters: [.required("Song", "A song from your library or a search result.")],
        content: ["Songs"], foreground: true,
        keywords: ["open", "result", "song"]
    )
}

@available(iOS 27.3, *)
struct GetListenifyFeatureStatusIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Feature Status"
    static let description: IntentDescription? = IntentDescription(
        "Returns which Listenify features are on right now: shuffle, Smart Shuffle, the DJ, DJ Voice, autoplay, AutoMix, the equalizer, volume normalization, listening history, Sing and Audio Experience.",
        categoryName: "Settings"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> {
        .result(value: try await siri.run(Self.catalog.id) { $0.featureStatus() })
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyFeatureStatusIntent.self, .settings, "checklist",
        examples: ["Which features are on in Listenify?"],
        keywords: ["status", "features", "settings"],
        preview: .featureStatus
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let navigationIntents: [any SiriCataloguedIntent.Type] = [
        SearchListenifyIntent.self, OpenListenifySongIntent.self, OpenListenifyScreenIntent.self,
        OpenListenifyPlaylistIntent.self, OpenListenifyArtistIntent.self, OpenListenifyAlbumIntent.self,
        SetListenifyPlaybackSpeedIntent.self, SetListenifyListeningHistoryIntent.self, GetListenifyFeatureStatusIntent.self,
    ]
}
