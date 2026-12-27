import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct PlayListenifyLibraryCollectionIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Listenify Library Collection"
    static let description: IntentDescription? = IntentDescription(
        "Starts playing one of the person's own Listenify collections: Liked Songs, Downloads, Recently Added, Recently Played, Most Played, All Songs, Imported files, or library songs not played lately. Replaces the current queue. Use this for collections; to play a named song, album, artist or playlist, play that item instead.",
        categoryName: "Playback",
        searchKeywords: ["favorites", "liked songs", "downloaded music", "offline", "recently added", "recently played", "most played", "library"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Collection", description: "Which library collection to play.")
    var collection: ListenifyLibraryCollection

    @Parameter(title: "Shuffle", description: "Leave empty to keep the collection's order. Standard shuffles randomly; Smart Shuffle orders by taste and mixes in recommendations.")
    var shuffle: ListenifyShuffleSetting?

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$collection) in Listenify") {
            \.$shuffle
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { try $0.playCollection(collection, shuffle: shuffle) }
        return .result(value: count, dialog: "Playing \(count) songs from \(collection.title) in Listenify.")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyLibraryCollectionIntent.self, .playback, "music.note.house.fill",
        examples: [
            "Play my favorites in Listenify",
            "Play my downloaded music in Listenify",
            "Play recently added music in Listenify",
            "Shuffle my entire library in Listenify",
            "Play what I listened to recently in Listenify",
        ],
        parameters: [
            .required("Collection", "Liked Songs, Downloads, Recently Added, Recently Played, Most Played, All Songs, Imported or Not Played Lately."),
            .optional("Shuffle", "Off, Shuffle or Smart Shuffle."),
        ],
        content: ["Library collections"],
        keywords: ["favorites", "downloads", "offline", "recent", "most played", "library", "shuffle"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct PlayListenifySongInPlaylistIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Song in Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Plays one specific song from inside one of the person's Listenify playlists, then continues with the rest of that playlist. Fails with an explanation if the song is not in that playlist; it never plays a different song instead.",
        categoryName: "Playback",
        searchKeywords: ["from my playlist", "song in playlist"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "The song to start with. It must be in the playlist.")
    var song: ListenifySong

    @Parameter(title: "Playlist", description: "The playlist that contains the song.")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$song) from \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifySong> & ProvidesDialog {
        let played = try await siri.run(Self.catalog.id) { manager in
            manager.entity(try manager.playSong(song, in: playlist))
        }
        return .result(value: played, dialog: "Playing \(played.title) from \(playlist.title).")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifySongInPlaylistIntent.self, .playback, "music.note.list",
        examples: [
            "Play Blinding Lights from my Favorites playlist in Listenify",
            "Play Starboy in my Late Night playlist in Listenify",
        ],
        parameters: [
            .required("Song", "A song that is in the playlist."),
            .required("Playlist", "One of your playlists."),
        ],
        content: ["Songs", "Playlists"],
        features: [.playlists],
        keywords: ["playlist", "song", "from"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SeekListenifyPlaybackIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Seek in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Moves the playback position of the song loaded in Listenify: jump to a position, skip forward or backward by a number of seconds, or restart the song. Needs a loaded song.",
        categoryName: "Playback",
        searchKeywords: ["skip ahead", "rewind", "go back", "fast forward", "restart", "start over", "jump to"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Mode", description: "How to move: go to a position, skip forward, skip backward, or restart the song.")
    var mode: ListenifySeekMode

    @Parameter(title: "Seconds", description: "Seconds from the start of the song for Go To Position, or the number of seconds to skip. Ignored for Restart Song.", default: 15)
    var seconds: Double

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$mode) \(\.$seconds) seconds in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog {
        let position = try await siri.run(Self.catalog.id) { try $0.seek(mode, seconds: seconds) }
        return .result(value: position, dialog: "Now at \(formatTime(position)).")
    }

    static let catalog = SiriActionDescriptor(
        SeekListenifyPlaybackIntent.self, .playback, "goforward",
        examples: [
            "Skip forward 30 seconds in Listenify",
            "Go back 15 seconds in Listenify",
            "Restart this song in Listenify",
            "Jump to one minute thirty in Listenify",
        ],
        parameters: [
            .required("Mode", "Go To Position, Skip Forward, Skip Backward or Restart Song."),
            .optional("Seconds", "Position or amount in seconds. Defaults to 15."),
        ],
        content: ["The song playing now"],
        keywords: ["seek", "scrub", "skip", "rewind", "restart", "position"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SetListenifyRepeatModeIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Listenify Repeat Mode"
    static let description: IntentDescription? = IntentDescription(
        "Sets how Listenify repeats: off, repeat the whole queue, or repeat the current song.",
        categoryName: "Playback",
        searchKeywords: ["repeat", "loop", "repeat this song", "stop repeating"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Repeat Mode", description: "Off, repeat the whole queue, or repeat only the current song.")
    var mode: ListenifyRepeatMode

    static var parameterSummary: some ParameterSummary {
        Summary("Set Listenify repeat to \(\.$mode)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyRepeatMode> & ProvidesDialog {
        try await siri.run(Self.catalog.id) { $0.setRepeat(mode) }
        switch mode {
        case .off: return .result(value: mode, dialog: "Repeat is off.")
        case .all: return .result(value: mode, dialog: "Repeating the queue.")
        case .one: return .result(value: mode, dialog: "Repeating the current song.")
        }
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyRepeatModeIntent.self, .playback, "repeat",
        examples: [
            "Repeat this song in Listenify",
            "Turn on repeat in Listenify",
            "Turn off repeat in Listenify",
        ],
        parameters: [.required("Repeat Mode", "Off, Repeat All or Repeat Song.")],
        keywords: ["repeat", "loop"]
    )
}

@available(iOS 27.3, *)
struct StopListenifyPlaybackIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Stop Listenify Playback"
    static let description: IntentDescription? = IntentDescription(
        "Stops music or radio in Listenify and cancels any sleep timer. The queue is kept, so playback can be resumed.",
        categoryName: "Playback",
        searchKeywords: ["stop", "stop the music"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.stop() }
        return .result(dialog: "Stopped.")
    }

    static let catalog = SiriActionDescriptor(
        StopListenifyPlaybackIntent.self, .playback, "stop.fill",
        examples: ["Stop Listenify", "Stop the music in Listenify"],
        content: ["Music", "Radio"],
        keywords: ["stop", "halt"]
    )
}

@available(iOS 27.3, *)
struct SetListenifyPlaybackSpeedIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Set Listenify Playback Speed"
    static let description: IntentDescription? = IntentDescription(
        "Changes how fast Listenify plays, from half speed to double speed. 1 is normal speed.",
        categoryName: "Playback",
        searchKeywords: ["speed", "faster", "slower", "tempo", "normal speed"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Speed", description: "Playback rate from 0.5 to 2, where 1 is normal speed.", controlStyle: .field, inclusiveRange: (0.5, 2))
    var speed: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Set Listenify playback speed to \(\.$speed)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog {
        let applied = try await siri.run(Self.catalog.id) { try $0.setSpeed(speed) }
        return .result(value: applied, dialog: "Playback speed is \(applied.formatted(.number.precision(.fractionLength(0...2))))×.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyPlaybackSpeedIntent.self, .settings, "gauge.with.needle",
        examples: ["Set Listenify playback speed to 1.25", "Play at normal speed in Listenify"],
        parameters: [.required("Speed", "A rate from 0.5 to 2.")],
        features: [.playbackSpeed],
        keywords: ["speed", "rate", "tempo"]
    )
}

@available(iOS 27.3, *)
struct SleepListenifyAtEndOfSongIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Stop Listenify After This Song"
    static let description: IntentDescription? = IntentDescription(
        "Lets the current song finish, then pauses Listenify. To stop after a number of minutes, set the Listenify sleep timer instead.",
        categoryName: "Playback",
        searchKeywords: ["after this song", "end of song", "sleep"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.sleepAtEndOfSong() }
        return .result(dialog: "Listenify will stop when this song ends.")
    }

    static let catalog = SiriActionDescriptor(
        SleepListenifyAtEndOfSongIntent.self, .playback, "moon.zzz",
        examples: ["Stop Listenify after this song", "Stop playing when this song ends in Listenify"],
        content: ["The song playing now"],
        features: [.sleepTimer],
        keywords: ["sleep", "stop after", "end of song"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let playbackIntents: [any SiriCataloguedIntent.Type] = [
        PlayListenifyAudioIntent.self, PlayListenifyLibraryCollectionIntent.self, PlayListenifySongInPlaylistIntent.self,
        StopListenifyPlaybackIntent.self, SeekListenifyPlaybackIntent.self, SetListenifyRepeatModeIntent.self,
        SleepListenifyAtEndOfSongIntent.self, GetListenifyPlaybackIntent.self, GetListenifySleepTimerIntent.self,
    ]
}
