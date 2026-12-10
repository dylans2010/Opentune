import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 16.0, *)
struct PlaylistEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist"
    static let defaultQuery = PlaylistEntityQuery()

    let id: String
    let name: String
    let trackCount: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(trackCount) \(trackCount == 1 ? "song" : "songs")"
        )
    }

    init(_ playlist: LocalPlaylist) {
        id = playlist.id
        name = playlist.name
        trackCount = playlist.songs.count
    }
}

@available(iOS 16.0, *)
struct PlaylistEntityQuery: EntityStringQuery {
    @MainActor
    private var playlists: [LocalPlaylist] { AppPlaybackBridge.shared.library?.playlists ?? [] }

    @MainActor
    func entities(for identifiers: [String]) async throws -> [PlaylistEntity] {
        let wanted = Set(identifiers)
        return playlists.filter { wanted.contains($0.id) }.map(PlaylistEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [PlaylistEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return playlists.map(PlaylistEntity.init) }
        return playlists
            .filter { $0.name.localizedCaseInsensitiveContains(needle) }
            .map(PlaylistEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [PlaylistEntity] {
        playlists.map(PlaylistEntity.init)
    }
}

@available(iOS 16.0, *)
struct SongEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Song"
    static let defaultQuery = SongEntityQuery()

    let id: String
    let title: String
    let artist: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(artist)")
    }

    init(_ song: Song) {
        id = song.videoId
        title = song.title
        artist = song.artist
    }
}

@available(iOS 16.0, *)
struct SongEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SongEntity] {
        let wanted = Set(identifiers)
        return AppPlaybackBridge.shared.knownSongs.filter { wanted.contains($0.videoId) }.map(SongEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [SongEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let songs = AppPlaybackBridge.shared.library?.allLibrarySongs ?? []
        guard !needle.isEmpty else { return Array(songs.prefix(50)).map(SongEntity.init) }
        return songs
            .filter {
                $0.title.localizedCaseInsensitiveContains(needle)
                    || $0.artist.localizedCaseInsensitiveContains(needle)
                    || ($0.albumName?.localizedCaseInsensitiveContains(needle) ?? false)
            }
            .prefix(50)
            .map(SongEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [SongEntity] {
        guard let library = AppPlaybackBridge.shared.library else { return [] }
        var seen = Set<String>()
        return (library.recent + library.liked)
            .filter { seen.insert($0.videoId).inserted }
            .prefix(30)
            .map(SongEntity.init)
    }
}

@available(iOS 16.0, *)
struct PlayFavoritesIntent: AppIntent, AudioPlaybackIntent {
    @Dependency private var siriManager: SiriManager

    static let title: LocalizedStringResource = "Play Favorites"
    static let description: IntentDescription? = IntentDescription("Plays your liked songs in Listenify.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siriManager.run("PlayFavoritesIntent") { try $0.playFavorites() }
        return .result(dialog: "Starting your liked songs in Listenify.")
    }
}

@available(iOS 16.0, *)
struct StartShuffleIntent: AppIntent, AudioPlaybackIntent {
    @Dependency private var siriManager: SiriManager

    static let title: LocalizedStringResource = "Shuffle Library"
    static let description: IntentDescription? = IntentDescription("Shuffles your queue or library in Listenify.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siriManager.run("StartShuffleIntent") { try $0.shuffleLibrary() }
        return .result(dialog: "Shuffling music in Listenify.")
    }
}

@available(iOS 16.0, *)
struct PlayPlaylistIntent: AppIntent, AudioPlaybackIntent {
    @Dependency private var siriManager: SiriManager

    static let title: LocalizedStringResource = "Play Playlist"
    static let description: IntentDescription? = IntentDescription("Plays one of your Listenify playlists.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: PlaylistEntity

    @Parameter(title: "Shuffle", default: false)
    var shuffle: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$playlist)") {
            \.$shuffle
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siriManager.run("PlayPlaylistIntent") { try $0.playPlaylist(id: playlist.id, shuffle: shuffle) }
        return .result(dialog: "Starting \(playlist.name).")
    }
}

@available(iOS 16.0, *)
struct PlaySongIntent: AppIntent, AudioPlaybackIntent {
    @Dependency private var siriManager: SiriManager

    static let title: LocalizedStringResource = "Play Song"
    static let description: IntentDescription? = IntentDescription("Plays a song from your Listenify library, followed by its radio.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song")
    var song: SongEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$song)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siriManager.run("PlaySongIntent") { try $0.playSong(id: song.id) }
        return .result(dialog: "Starting \(song.title) by \(song.artist).")
    }
}

@available(iOS 16.0, *)
struct StartRadioIntent: AppIntent, AudioPlaybackIntent {
    @Dependency private var siriManager: SiriManager

    static let title: LocalizedStringResource = "Start Radio"
    static let description: IntentDescription? = IntentDescription(
        "Starts a radio station from a song, or from the song playing now when none is chosen."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song")
    var song: SongEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Start radio from \(\.$song)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = try await siriManager.run("StartRadioIntent") { try await $0.startRadio(songID: song?.id) }
        return .result(dialog: "Radio from \(title) is up next.")
    }
}

@available(iOS 16.0, *)
struct SearchLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Search in Listenify"
    static let description: IntentDescription? = IntentDescription("Opens Listenify's search with your query.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Query", requestValueDialog: "What do you want to search for?")
    var query: String

    static var parameterSummary: some ParameterSummary {
        Summary("Search Listenify for \(\.$query)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppPlaybackBridge.shared.openSearch(query: query)
        return .result()
    }
}

@available(iOS 16.0, *)
struct SetSleepTimerIntent: AppIntent {
    @Dependency private var siriManager: SiriManager

    static let title: LocalizedStringResource = "Set Listenify Sleep Timer"
    static let description: IntentDescription? = IntentDescription("Schedules Listenify music playback to stop after the specified number of minutes. Zero cancels the scheduled stop. A song must be loaded to schedule a stop. Controls only Listenify playback; does not create, pause, or cancel Clock app timers.")

    @Parameter(title: "Minutes", description: "Minutes until Listenify pauses playback. Use zero to cancel the timer.")
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Pause Listenify after \(\.$minutes) minutes")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siriManager.run("SetSleepTimerIntent") { try $0.setSleepTimer(minutes: minutes) }
        if minutes == 0 {
            return .result(dialog: "Sleep timer turned off.")
        }
        return .result(dialog: "Sleep timer set for \(minutes) minutes.")
    }
}

@available(iOS 16.0, *)
struct OpenNowPlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Now Playing"
    static let description: IntentDescription? = IntentDescription("Opens the Now Playing screen in Listenify.")
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        AppPlaybackBridge.shared.openNowPlaying()
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenLyricsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Lyrics"
    static let description: IntentDescription? = IntentDescription("Opens lyrics for the current track in Listenify.")
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        AppPlaybackBridge.shared.openLyrics()
        return .result()
    }
}
