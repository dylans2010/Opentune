import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
struct AddToListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Add Songs to Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Adds one or more songs to the Listenify queue, either right after the current song or at the end. Starts playing them if nothing is loaded.",
        categoryName: "Queue",
        searchKeywords: ["queue", "play next", "play later", "up next"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Songs", description: "The songs to queue, in order.")
    var songs: [ListenifySong]

    @Parameter(title: "Position", description: "Play Next puts the songs right after the current song; Play Last adds them to the end.", default: .tail)
    var position: ListenifyQueueLocation

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$songs) to the Listenify queue") {
            \.$position
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { manager in
            let resolved = try songs.map(manager.song(for:))
            try manager.enqueue(resolved, next: position == .next)
            return resolved.count
        }
        return .result(value: count, dialog: position == .next ? "Playing \(count) songs next." : "Added \(count) songs to the end of the queue.")
    }

    static let catalog = SiriActionDescriptor(
        AddToListenifyQueueIntent.self, .queue, "text.line.last.and.arrowtriangle.forward",
        examples: ["Add Blinding Lights to the queue in Listenify", "Play Starboy next in Listenify"],
        parameters: [
            .required("Songs", "One or more songs."),
            .optional("Position", "Play Next or Play Last. Defaults to Play Last."),
        ],
        content: ["Songs"], features: [.queue],
        keywords: ["queue", "play next", "up next", "later"]
    )
}

@available(iOS 27.3, *)
struct AddListenifyPlaylistToQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Add Playlist to Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Adds every song of a playlist to the Listenify queue without interrupting the current song.",
        categoryName: "Queue"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Position", default: .tail)
    var position: ListenifyQueueLocation

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$playlist) to the Listenify queue") {
            \.$position
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { manager in
            let songs = try manager.playlist(for: playlist).songs
            guard !songs.isEmpty else { throw SiriError.emptyPlaylist }
            try manager.enqueue(songs, next: position == .next)
            return songs.count
        }
        return .result(value: count, dialog: "Queued \(count) songs from \(playlist.title).")
    }

    static let catalog = SiriActionDescriptor(
        AddListenifyPlaylistToQueueIntent.self, .queue, "text.badge.plus",
        examples: ["Add my Gym playlist to the queue in Listenify", "Play my Late Night playlist next in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .optional("Position", "Play Next or Play Last.")],
        content: ["Playlists"], features: [.queue, .playlists],
        keywords: ["queue", "playlist"]
    )
}

@available(iOS 27.3, *)
struct AddListenifyAlbumToQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Add Album to Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Adds the songs of an album in the library to the Listenify queue, in track order, without interrupting the current song.",
        categoryName: "Queue"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Album")
    var album: ListenifyAlbum

    @Parameter(title: "Position", default: .tail)
    var position: ListenifyQueueLocation

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$album) to the Listenify queue") {
            \.$position
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { manager in
            let songs = try manager.album(for: album).songs
            try manager.enqueue(songs, next: position == .next)
            return songs.count
        }
        return .result(value: count, dialog: "Queued \(count) songs from \(album.title).")
    }

    static let catalog = SiriActionDescriptor(
        AddListenifyAlbumToQueueIntent.self, .queue, "square.stack.3d.up",
        examples: ["Add the album After Hours to the queue in Listenify"],
        parameters: [.required("Album", "An album in your library."), .optional("Position", "Play Next or Play Last.")],
        content: ["Albums"], features: [.queue],
        keywords: ["queue", "album"]
    )
}

@available(iOS 27.3, *)
struct RemoveFromListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Remove Song from Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Removes an upcoming song from the Listenify queue. The song stays in the library.",
        categoryName: "Queue"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "A song that is waiting in Up Next.")
    var song: ListenifySong

    static var parameterSummary: some ParameterSummary {
        Summary("Remove \(\.$song) from the Listenify queue")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let removed = try await siri.run(Self.catalog.id) { try $0.removeFromQueue(song).title }
        return .result(dialog: "Removed \(removed) from the queue.")
    }

    static let catalog = SiriActionDescriptor(
        RemoveFromListenifyQueueIntent.self, .queue, "text.badge.minus",
        examples: ["Remove Starboy from the queue in Listenify"],
        parameters: [.required("Song", "An upcoming song.")],
        content: ["Queued songs"], features: [.queue],
        keywords: ["queue", "remove"]
    )
}

@available(iOS 27.3, *)
struct MoveInListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Move Song in Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Moves an upcoming song to a new place in the Listenify queue. Position 1 is the song that plays next.",
        categoryName: "Queue"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "A song that is waiting in Up Next.")
    var song: ListenifySong

    @Parameter(title: "Position", description: "The new place in Up Next, where 1 plays next.", default: 1, inclusiveRange: (1, 5_000))
    var position: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Move \(\.$song) to position \(\.$position) in the Listenify queue")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let moved = try await siri.run(Self.catalog.id) { try $0.moveInQueue(song, to: position).title }
        return .result(dialog: "Moved \(moved) to position \(position).")
    }

    static let catalog = SiriActionDescriptor(
        MoveInListenifyQueueIntent.self, .queue, "arrow.up.arrow.down",
        examples: ["Move Starboy to the top of the queue in Listenify"],
        parameters: [.required("Song", "An upcoming song."), .optional("Position", "1 plays next. Defaults to 1.")],
        content: ["Queued songs"], features: [.queue],
        keywords: ["queue", "move", "reorder"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct ClearListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Clear Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Removes every upcoming song from the Listenify queue. The current song keeps playing, and the previous queue can be restored.",
        categoryName: "Queue",
        searchKeywords: ["empty the queue", "clear up next"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { try $0.clearQueue() }
        return .result(value: count, dialog: "Removed \(count) upcoming songs.")
    }

    static let catalog = SiriActionDescriptor(
        ClearListenifyQueueIntent.self, .queue, "xmark.bin",
        examples: ["Clear the queue in Listenify", "Empty Up Next in Listenify"],
        features: [.queue],
        keywords: ["queue", "clear", "empty"]
    )
}

@available(iOS 27.3, *)
struct ShuffleListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Shuffle Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Rearranges the upcoming songs in the Listenify queue using the current shuffle mode. Running it again produces a new order.",
        categoryName: "Queue"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.shuffleQueue() }
        return .result(dialog: "Shuffled the queue.")
    }

    static let catalog = SiriActionDescriptor(
        ShuffleListenifyQueueIntent.self, .queue, "shuffle",
        examples: ["Shuffle the queue in Listenify", "Reshuffle Up Next in Listenify"],
        features: [.queue],
        keywords: ["queue", "shuffle", "reshuffle"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Returns the songs waiting in the Listenify queue, in the order they will play. The first song returned is the one that plays next. Read-only.",
        categoryName: "Queue",
        searchKeywords: ["what's next", "up next", "next song", "coming up"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Limit", description: "The most songs to return.", default: 10, inclusiveRange: (1, 50))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Get the next \(\.$limit) songs in the Listenify queue")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifySong]> & ProvidesDialog {
        let songs = try await siri.run(Self.catalog.id) { $0.entities($0.upcoming(limit: limit)) }
        guard let next = songs.first else {
            return .result(value: songs, dialog: "Nothing is queued after the current song.")
        }
        return .result(value: songs, dialog: "Next is \(next.title) by \(next.artistName). \(songs.count) songs are coming up.")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyQueueIntent.self, .queue, "list.bullet.indent",
        examples: ["What's next in Listenify?", "What songs are coming up in Listenify?"],
        parameters: [.optional("Limit", "How many upcoming songs to return. Defaults to 10.")],
        content: ["Queued songs"], features: [.queue],
        keywords: ["queue", "next", "upcoming"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SaveListenifyQueueAsPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Save Listenify Queue as Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Creates a new playlist containing the song playing now and every song up next in the Listenify queue.",
        categoryName: "Queue",
        searchKeywords: ["save queue", "keep this queue"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name", description: "Name for the new playlist. A dated name is used when empty.")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Save the Listenify queue as a playlist") {
            \.$name
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id) { $0.entity(try $0.saveQueueAsPlaylist(named: name)) }
        return .result(value: playlist, dialog: "Saved \(playlist.songCount) songs as \(playlist.title).")
    }

    static let catalog = SiriActionDescriptor(
        SaveListenifyQueueAsPlaylistIntent.self, .queue, "square.and.arrow.down.on.square",
        examples: ["Save the queue as a playlist in Listenify", "Save this queue as Road Trip in Listenify"],
        parameters: [.optional("Name", "Name for the new playlist.")],
        features: [.queue, .playlists],
        keywords: ["queue", "save", "playlist"]
    )
}

@available(iOS 27.3, *)
struct RestoreListenifyQueueIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Restore Previous Listenify Queue"
    static let description: IntentDescription? = IntentDescription(
        "Undoes the last change to the Listenify queue, such as clearing it or removing songs. Works once, for the most recent change in this session.",
        categoryName: "Queue"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.restorePreviousQueue() }
        return .result(dialog: "Restored the previous queue.")
    }

    static let catalog = SiriActionDescriptor(
        RestoreListenifyQueueIntent.self, .queue, "arrow.uturn.backward",
        examples: ["Restore the queue in Listenify", "Undo the last queue change in Listenify"],
        features: [.queue],
        keywords: ["queue", "undo", "restore"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let queueIntents: [any SiriCataloguedIntent.Type] = [
        AddToListenifyQueueIntent.self, AddListenifyPlaylistToQueueIntent.self, AddListenifyAlbumToQueueIntent.self,
        RemoveFromListenifyQueueIntent.self, MoveInListenifyQueueIntent.self, ClearListenifyQueueIntent.self,
        ShuffleListenifyQueueIntent.self, GetListenifyQueueIntent.self, SaveListenifyQueueAsPlaylistIntent.self,
        RestoreListenifyQueueIntent.self,
    ]
}
