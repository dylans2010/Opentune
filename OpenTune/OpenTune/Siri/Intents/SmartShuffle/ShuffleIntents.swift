import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SetListenifyShuffleModeIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Listenify Shuffle Mode"
    static let description: IntentDescription? = IntentDescription(
        "Changes how the current Listenify queue is ordered: off plays in order, Shuffle is random, and Smart Shuffle orders songs by the person's taste and mixes in recommendations. Choosing the mode that is already on reshuffles and refreshes its recommendations. Needs a loaded song.",
        categoryName: "Smart Shuffle",
        searchKeywords: ["shuffle", "smart shuffle", "regular shuffle", "turn off shuffle", "stop shuffling", "refresh recommendations"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Shuffle Mode", description: "Off to play in order, Shuffle for random order, or Smart Shuffle for a taste-based order with recommendations.")
    var mode: ListenifyShuffleSetting

    static var parameterSummary: some ParameterSummary {
        Summary("Set Listenify shuffle to \(\.$mode)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyShuffleSetting> & ProvidesDialog {
        let applied = try await siri.run(Self.catalog.id) { manager in
            try manager.applyShuffle(mode)
            return manager.shuffleSetting
        }
        switch applied {
        case .off: return .result(value: applied, dialog: "Shuffle is off.")
        case .standard: return .result(value: applied, dialog: "Shuffle is on.")
        case .smart: return .result(value: applied, dialog: "Smart Shuffle is on.")
        }
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyShuffleModeIntent.self, .smartShuffle, "shuffle",
        examples: [
            "Turn on Smart Shuffle in Listenify",
            "Switch to regular shuffle in Listenify",
            "Turn off shuffle in Listenify",
            "Refresh Smart Shuffle in Listenify",
        ],
        parameters: [.required("Shuffle Mode", "Off, Shuffle or Smart Shuffle.")],
        content: ["The current queue"], features: [.smartShuffle],
        keywords: ["shuffle", "smart shuffle", "standard", "off", "refresh"]
    )
}

@available(iOS 27.3, *)
struct GetListenifyShuffleModeIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Shuffle Mode"
    static let description: IntentDescription? = IntentDescription(
        "Returns whether Listenify is playing in order, with Shuffle, or with Smart Shuffle.",
        categoryName: "Smart Shuffle"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyShuffleSetting> & ProvidesDialog {
        let mode = try await siri.run(Self.catalog.id) { $0.shuffleSetting }
        switch mode {
        case .off: return .result(value: mode, dialog: "Shuffle is off in Listenify.")
        case .standard: return .result(value: mode, dialog: "Listenify is shuffling.")
        case .smart: return .result(value: mode, dialog: "Listenify is using Smart Shuffle.")
        }
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyShuffleModeIntent.self, .smartShuffle, "questionmark.circle",
        examples: ["Is shuffle on in Listenify?", "Which shuffle mode is Listenify using?"],
        keywords: ["shuffle", "status"],
        preview: .shuffleStatus
    )
}

@available(iOS 27.3, *)
struct ShuffleListenifyPlaylistIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Plays one of the person's Listenify playlists shuffled, with either standard Shuffle or Smart Shuffle.",
        categoryName: "Smart Shuffle"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Shuffle Mode", default: .standard)
    var mode: ListenifyShuffleSetting

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$playlist) with \(\.$mode)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.playlist(for: playlist)
            guard !resolved.songs.isEmpty else { throw SiriError.emptyPlaylist }
            try manager.start(resolved.songs, source: manager.source(for: resolved), shuffle: mode == .off ? .standard : mode)
            return resolved.name
        }
        return .result(dialog: mode == .smart ? "Smart Shuffling \(name)." : "Shuffling \(name).")
    }

    static let catalog = SiriActionDescriptor(
        ShuffleListenifyPlaylistIntent.self, .smartShuffle, "shuffle.circle",
        examples: ["Smart Shuffle my Late Night playlist in Listenify", "Shuffle my Gym playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .optional("Shuffle Mode", "Shuffle or Smart Shuffle.")],
        content: ["Playlists"], features: [.playlists, .smartShuffle],
        keywords: ["shuffle", "smart shuffle", "playlist"]
    )
}

@available(iOS 27.3, *)
struct ShuffleListenifyArtistIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle Listenify Artist"
    static let description: IntentDescription? = IntentDescription(
        "Plays the library songs of one artist shuffled in Listenify, with either standard Shuffle or Smart Shuffle.",
        categoryName: "Smart Shuffle"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Artist")
    var artist: ListenifyArtist

    @Parameter(title: "Shuffle Mode", default: .standard)
    var mode: ListenifyShuffleSetting

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$artist) with \(\.$mode)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.artist(for: artist)
            guard !resolved.songs.isEmpty else { throw SiriError.artistMissing }
            try manager.start(resolved.songs, source: manager.source(for: resolved), shuffle: mode == .off ? .standard : mode)
            return resolved.name
        }
        return .result(dialog: "Shuffling \(name).")
    }

    static let catalog = SiriActionDescriptor(
        ShuffleListenifyArtistIntent.self, .smartShuffle, "music.microphone",
        examples: ["Shuffle The Weeknd in Listenify"],
        parameters: [.required("Artist", "An artist in your library."), .optional("Shuffle Mode", "Shuffle or Smart Shuffle.")],
        content: ["Artists"], features: [.smartShuffle],
        keywords: ["shuffle", "artist"]
    )
}

@available(iOS 27.3, *)
struct ShuffleListenifyAlbumIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle Listenify Album"
    static let description: IntentDescription? = IntentDescription(
        "Plays the songs of an album in the Listenify library in shuffled order.",
        categoryName: "Smart Shuffle"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Album")
    var album: ListenifyAlbum

    static var parameterSummary: some ParameterSummary {
        Summary("Shuffle \(\.$album) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.album(for: album)
            try manager.start(resolved.songs, source: .named(resolved.title, icon: "square.stack"), shuffle: .standard)
            return resolved.title
        }
        return .result(dialog: "Shuffling \(name).")
    }

    static let catalog = SiriActionDescriptor(
        ShuffleListenifyAlbumIntent.self, .smartShuffle, "square.stack",
        examples: ["Shuffle the album After Hours in Listenify"],
        parameters: [.required("Album", "An album in your library.")],
        content: ["Albums"],
        keywords: ["shuffle", "album"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let shuffleIntents: [any SiriCataloguedIntent.Type] = [
        SetListenifyShuffleModeIntent.self, GetListenifyShuffleModeIntent.self, ShuffleListenifyPlaylistIntent.self,
        ShuffleListenifyArtistIntent.self, ShuffleListenifyAlbumIntent.self,
    ]
}
