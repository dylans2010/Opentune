import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct CreateListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Creates a new playlist in Listenify with the given name. It can start empty or with specific songs the person named. To fill a playlist from a description such as a mood, genre or activity, generate a playlist instead.",
        categoryName: "Playlists",
        searchKeywords: ["new playlist", "make a playlist", "empty playlist"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name", description: "The name of the new playlist.")
    var name: String

    @Parameter(title: "Songs", description: "Songs to put in the playlist. Leave empty for an empty playlist.", default: [])
    var songs: [ListenifySong]

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Listenify playlist called \(\.$name)") {
            \.$songs
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id) { manager in
            manager.entity(try manager.createPlaylist(named: name, songs: try songs.map(manager.song(for:))))
        }
        if playlist.songCount == 0 {
            return .result(value: playlist, dialog: "Created the empty playlist \(playlist.title).")
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyPlaylistIntent.self, .playlists, "plus.rectangle.on.rectangle",
        examples: [
            "Create a playlist called Midnight Drive in Listenify",
            "Make a new playlist in Listenify",
            "Create a playlist called Favourites with Blinding Lights and Starboy in Listenify",
        ],
        parameters: [.required("Name", "The playlist's name."), .optional("Songs", "Songs to start the playlist with.")],
        content: ["Songs"], features: [.playlists],
        keywords: ["create", "new", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct CreateListenifyPlaylistFromSourceIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Playlist from Listening"
    static let description: IntentDescription? = IntentDescription(
        "Creates a new playlist from something the person already has in Listenify: liked songs, recently played songs, listening history, downloads, personal recommendations, all-time top songs, the current queue, or songs similar to the one playing now.",
        categoryName: "Playlists",
        searchKeywords: ["playlist from favorites", "playlist from history", "playlist from downloads", "similar to what I'm listening to", "recommended playlist"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Source", description: "Where the songs come from.")
    var source: ListenifyPlaylistSource

    @Parameter(title: "Name", description: "Name for the new playlist. Named after the source when empty.")
    var name: String?

    @Parameter(title: "Song Limit", description: "The most songs to include.", default: 50, inclusiveRange: (1, 500))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Listenify playlist from \(\.$source)") {
            \.$name
            \.$limit
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            let songs = try await manager.songs(from: source, limit: limit)
            let fallback = String(localized: ListenifyPlaylistSource.caseDisplayRepresentations[source]?.title ?? "Playlist")
            return manager.entity(try manager.createPlaylist(named: name ?? fallback, songs: songs))
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyPlaylistFromSourceIntent.self, .playlists, "rectangle.stack.badge.plus",
        examples: [
            "Create a playlist from my favorites in Listenify",
            "Make a playlist from what I played recently in Listenify",
            "Create a playlist with music similar to what I'm listening to in Listenify",
            "Make a playlist of my downloads in Listenify",
        ],
        parameters: [
            .required("Source", "Liked Songs, Recently Played, Listening History, Downloads, Recommendations, Top Songs, Current Queue or Similar To Current Song."),
            .optional("Name", "Name for the playlist."),
            .optional("Song Limit", "Up to 500 songs. Defaults to 50."),
        ],
        content: ["Library collections", "Recommendations"], features: [.playlists],
        keywords: ["playlist", "favorites", "history", "recent", "downloads", "recommendations", "similar"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GenerateListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Generate Listenify Playlist from Description"
    static let description: IntentDescription? = IntentDescription(
        "Builds a new playlist of real songs in Listenify from a plain-language description, such as a mood, genre, artist, era or activity, and saves it. Uses Listenify's own search and recommendation services; if not enough matching songs exist, nothing is created.",
        categoryName: "Playlists",
        searchKeywords: ["make me a playlist", "playlist for", "relaxing music", "workout playlist", "playlist based on an artist", "genre playlist", "mood playlist"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Description", description: "What the playlist should sound like, in the person's own words. For example: relaxing music for tonight, 90s hip hop, or songs like The Weeknd.")
    var prompt: String

    @Parameter(title: "Name", description: "Name for the playlist. Listenify names it from the description when empty.")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Generate a Listenify playlist of \(\.$prompt)") {
            \.$name
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            let result = try await manager.generatePlaylist(describing: prompt, name: name, save: true)
            guard let playlist = result.playlist else { throw SiriError.generationFailed }
            return manager.entity(playlist)
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        GenerateListenifyPlaylistIntent.self, .playlists, "wand.and.stars",
        examples: [
            "Make me a playlist with relaxing music for tonight in Listenify",
            "Create a playlist of 90s rock in Listenify",
            "Make a workout playlist in Listenify",
            "Create a playlist based on The Weeknd in Listenify",
        ],
        parameters: [.required("Description", "A mood, genre, artist, era or activity."), .optional("Name", "Name for the playlist.")],
        content: ["Catalogue songs", "Library songs"], features: [.playlists, .generatePlaylist],
        keywords: ["generate", "playlist", "mood", "genre", "artist", "activity", "description"]
    )
}

@available(iOS 27.3, *)
struct AddSongsToListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Add Songs to Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Adds several songs to one of the person's Listenify playlists. Songs already in the playlist are not added twice.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Songs")
    var songs: [ListenifySong]

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$songs) to \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let (added, updated) = try await siri.run(Self.catalog.id) { manager in
            let result = try manager.add(try songs.map(manager.song(for:)), to: playlist)
            return (result.added, manager.entity(result.playlist))
        }
        if added == 0 {
            return .result(value: updated, dialog: "Those songs are already in \(updated.title).")
        }
        return .result(value: updated, dialog: "Added \(added) songs to \(updated.title).")
    }

    static let catalog = SiriActionDescriptor(
        AddSongsToListenifyPlaylistIntent.self, .playlists, "text.badge.plus",
        examples: ["Add Blinding Lights and Starboy to my Gym playlist in Listenify"],
        parameters: [.required("Songs", "One or more songs."), .required("Playlist", "One of your playlists.")],
        content: ["Songs", "Playlists"], features: [.playlists],
        keywords: ["add", "songs", "playlist"]
    )
}

@available(iOS 27.3, *)
struct AddCurrentSongToListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Add Current Song to Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Adds the song that is playing in Listenify right now to one of the person's playlists. Needs a loaded song.",
        categoryName: "Playlists",
        searchKeywords: ["add this song", "save this to", "put this in"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist", description: "The playlist to add the current song to.")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Add the current song to \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let (title, added, updated) = try await siri.run(Self.catalog.id) { manager in
            let song = try manager.currentSong()
            let result = try manager.add([song], to: playlist)
            return (song.title, result.added, manager.entity(result.playlist))
        }
        if added == 0 {
            return .result(value: updated, dialog: "\(title) is already in \(updated.title).")
        }
        return .result(value: updated, dialog: "Added \(title) to \(updated.title).")
    }

    static let catalog = SiriActionDescriptor(
        AddCurrentSongToListenifyPlaylistIntent.self, .playlists, "plus.circle",
        examples: ["Add this song to my Gym playlist in Listenify", "Add the current song to a playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["The song playing now", "Playlists"], features: [.playlists],
        keywords: ["add", "this song", "current", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct RemoveSongFromListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Remove Song from Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Removes one song from one of the person's Listenify playlists. The song stays in the library and in other playlists.",
        categoryName: "Playlists",
        searchKeywords: ["take out", "remove from playlist"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Song", description: "The song to remove. It must be in the playlist.")
    var song: ListenifySong

    @Parameter(title: "Playlist", description: "The playlist to remove the song from.")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Remove \(\.$song) from \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { $0.entity(try $0.remove(song, from: playlist)) }
        return .result(value: updated, dialog: "Removed \(song.title) from \(updated.title).")
    }

    static let catalog = SiriActionDescriptor(
        RemoveSongFromListenifyPlaylistIntent.self, .playlists, "text.badge.minus",
        examples: ["Remove Starboy from my Gym playlist in Listenify"],
        parameters: [.required("Song", "A song in the playlist."), .required("Playlist", "One of your playlists.")],
        content: ["Songs", "Playlists"], features: [.playlists],
        keywords: ["remove", "song", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct RenameListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Rename Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Changes the name of one of the person's Listenify playlists. Its songs are unchanged.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist", description: "The playlist to rename.")
    var playlist: ListenifyPlaylist

    @Parameter(title: "New Name", description: "The new name for the playlist, as the person said it.")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("Rename \(\.$playlist) to \(\.$name)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { $0.entity(try $0.rename(playlist, to: name)) }
        return .result(value: updated, dialog: "Renamed \(playlist.title) to \(updated.title).")
    }

    static let catalog = SiriActionDescriptor(
        RenameListenifyPlaylistIntent.self, .playlists, "pencil",
        examples: ["Rename my Gym playlist to Workout in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .required("New Name", "The new name.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["rename", "playlist"]
    )
}

@available(iOS 27.3, *)
struct DuplicateListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Duplicate Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Makes a copy of one of the person's Listenify playlists with the same songs.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Name", description: "Name for the copy. Listenify names it after the original when empty.")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Duplicate \(\.$playlist)") {
            \.$name
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let copy = try await siri.run(Self.catalog.id) { $0.entity(try $0.duplicate(playlist, name: name)) }
        return .result(value: copy, dialog: "Created \(copy.title) with \(copy.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        DuplicateListenifyPlaylistIntent.self, .playlists, "plus.square.on.square",
        examples: ["Duplicate my Late Night playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .optional("Name", "Name for the copy.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["duplicate", "copy", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct MergeListenifyPlaylistsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Merge Listenify Playlists"
    static let description: IntentDescription? = IntentDescription(
        "Combines two or more of the person's Listenify playlists into one new playlist, keeping each song once. The original playlists are not changed.",
        categoryName: "Playlists",
        searchKeywords: ["combine playlists", "join playlists"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlists", description: "Two or more playlists to combine, in order.")
    var playlists: [ListenifyPlaylist]

    @Parameter(title: "Name", description: "Name for the merged playlist.")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("Merge \(\.$playlists) into a Listenify playlist called \(\.$name)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let merged = try await siri.run(Self.catalog.id) { $0.entity(try $0.merge(playlists, named: name)) }
        return .result(value: merged, dialog: "Merged \(playlists.count) playlists into \(merged.title) with \(merged.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        MergeListenifyPlaylistsIntent.self, .playlists, "arrow.triangle.merge",
        examples: ["Merge my Gym and Running playlists into Workout in Listenify"],
        parameters: [.required("Playlists", "Two or more playlists."), .required("Name", "Name for the merged playlist.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["merge", "combine", "playlist"]
    )
}

@available(iOS 27.3, *)
struct RemoveListenifyPlaylistDuplicatesIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Remove Duplicate Songs from Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Removes repeated songs from one of the person's Listenify playlists, keeping the first copy of each.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Remove duplicate songs from \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let removed = try await siri.run(Self.catalog.id) { try $0.removeDuplicates(in: playlist) }
        if removed == 0 {
            return .result(value: removed, dialog: "\(playlist.title) has no duplicate songs.")
        }
        return .result(value: removed, dialog: "Removed \(removed) duplicate songs from \(playlist.title).")
    }

    static let catalog = SiriActionDescriptor(
        RemoveListenifyPlaylistDuplicatesIntent.self, .playlists, "square.on.square.dashed",
        examples: ["Remove duplicates from my Gym playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["duplicates", "clean", "playlist"]
    )
}

@available(iOS 27.3, *)
struct SortListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Sort Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Permanently reorders the songs of one of the person's Listenify playlists: by title, artist, album, date added, play count or duration, reversed, or into a random order.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Order")
    var order: ListenifyPlaylistSort

    static var parameterSummary: some ParameterSummary {
        Summary("Sort \(\.$playlist) \(\.$order)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { $0.entity(try $0.sort(playlist, by: order)) }
        return .result(value: updated, dialog: "Reordered \(updated.title).")
    }

    static let catalog = SiriActionDescriptor(
        SortListenifyPlaylistIntent.self, .playlists, "arrow.up.arrow.down",
        examples: ["Sort my Gym playlist by artist in Listenify", "Shuffle the order of my Late Night playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .required("Order", "Title, Artist, Album, Date Added, Play Count, Duration, Reversed or Shuffled.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["sort", "order", "reorder", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyPlaylistSongsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Playlist Contents"
    static let description: IntentDescription? = IntentDescription(
        "Returns the songs in one of the person's Listenify playlists in order, with the playlist's song count and total duration. Optionally narrows the result to songs whose title, artist or album contains some text. Read-only.",
        categoryName: "Playlists",
        searchKeywords: ["what's in my playlist", "how many songs", "how long is my playlist", "search my playlist"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist", description: "The playlist whose songs to return.")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Containing", description: "Only return songs whose title, artist or album contains this text. Leave empty for every song.")
    var filter: String?

    @Parameter(title: "Limit", description: "The most songs to return.", default: 50, inclusiveRange: (1, 200))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Get the songs in \(\.$playlist)") {
            \.$filter
            \.$limit
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifySong]> & ProvidesDialog {
        let (songs, total, minutes) = try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.playlist(for: playlist)
            var songs = resolved.songs
            if let filter, !filter.trimmingCharacters(in: .whitespaces).isEmpty {
                songs = songs.filter {
                    SiriEntityResolver.matches($0.title, filter) || SiriEntityResolver.matches($0.artist, filter)
                        || SiriEntityResolver.matches($0.albumName ?? "", filter)
                }
            }
            let ms = resolved.songs.reduce(Int64(0)) { $0 + max($1.durationMs, 0) }
            return (manager.entities(Array(songs.prefix(limit))), resolved.songs.count, Int(ms / 60_000))
        }
        if let filter, !filter.isEmpty {
            return .result(value: songs, dialog: "\(songs.count) songs in \(playlist.title) match \(filter).")
        }
        return .result(value: songs, dialog: "\(playlist.title) has \(total) songs and runs about \(minutes) minutes.")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyPlaylistSongsIntent.self, .playlists, "list.bullet.rectangle",
        examples: [
            "What's in my Late Night playlist in Listenify?",
            "How long is my Gym playlist in Listenify?",
            "Search my Late Night playlist for Blinding Lights in Listenify",
        ],
        parameters: [
            .required("Playlist", "One of your playlists."),
            .optional("Containing", "Text to match in title, artist or album."),
            .optional("Limit", "Up to 200 songs. Defaults to 50."),
        ],
        content: ["Playlists", "Songs"], features: [.playlists],
        keywords: ["contents", "songs", "count", "duration", "search playlist"]
    )
}

@available(iOS 27.3, *)
struct FindListenifyPlaylistsWithSongIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Find Listenify Playlists Containing Song"
    static let description: IntentDescription? = IntentDescription(
        "Returns each of the person's Listenify playlists that contains a given song.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Song")
    var song: ListenifySong

    static var parameterSummary: some ParameterSummary {
        Summary("Find Listenify playlists containing \(\.$song)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifyPlaylist]> & ProvidesDialog {
        let playlists = try await siri.run(Self.catalog.id) { $0.playlists(containing: song).map($0.entity) }
        guard !playlists.isEmpty else {
            return .result(value: playlists, dialog: "\(song.title) isn't in any of your playlists.")
        }
        return .result(value: playlists, dialog: "\(song.title) is in \(playlists.map(\.title).formatted(.list(type: .and))).")
    }

    static let catalog = SiriActionDescriptor(
        FindListenifyPlaylistsWithSongIntent.self, .playlists, "magnifyingglass.circle",
        examples: ["Which Listenify playlists have Blinding Lights?"],
        parameters: [.required("Song", "The song to look for.")],
        content: ["Songs", "Playlists"], features: [.playlists],
        keywords: ["which playlist", "contains", "find"]
    )
}

@available(iOS 27.3, *)
struct ShareListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Share Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Produces a text copy of one of the person's Listenify playlists, with its name and numbered song list, ready to pass to a share or message action. Nothing is sent by this action itself.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Get shareable text for \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> {
        .result(value: try await siri.run(Self.catalog.id) { $0.shareText(for: try $0.playlist(for: playlist)) })
    }

    static let catalog = SiriActionDescriptor(
        ShareListenifyPlaylistIntent.self, .social, "square.and.arrow.up",
        examples: ["Share my Late Night playlist from Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["share", "send", "export", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct DeleteListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Delete Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Permanently deletes one of the person's Listenify playlists after asking for confirmation. The songs stay in the library.",
        categoryName: "Playlists",
        searchKeywords: ["delete playlist", "remove playlist"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist", description: "The playlist to delete.")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Delete \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Check first so a stale playlist fails before the person is asked to confirm; delete last.
        let current = try await siri.run(Self.catalog.id + ".resolve") { $0.entity(try $0.playlist(for: playlist)) }
        try await requestConfirmation(
            actionName: .continue,
            dialog: "Delete \(current.title) with its \(current.songCount) songs? The songs stay in your library."
        )
        let name = try await siri.run(Self.catalog.id) { try $0.delete(playlist) }
        return .result(dialog: "Deleted \(name).")
    }

    static let catalog = SiriActionDescriptor(
        DeleteListenifyPlaylistIntent.self, .playlists, "trash",
        examples: ["Delete my Old Mix playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["Playlists"], features: [.playlists],
        confirmation: true,
        keywords: ["delete", "remove", "playlist"]
    )
}

@available(iOS 27.3, *)
struct CreateListenifyPlaylistFolderIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Playlist Folder"
    static let description: IntentDescription? = IntentDescription("Creates a new, empty folder for organising playlists in Listenify.", categoryName: "Playlists")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Listenify playlist folder called \(\.$name)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylistFolder> & ProvidesDialog {
        let folder = try await siri.run(Self.catalog.id) { ListenifyPlaylistFolder(try $0.createFolder(named: name), playlistCount: 0) }
        return .result(value: folder, dialog: "Created the folder \(folder.name).")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyPlaylistFolderIntent.self, .playlists, "folder.badge.plus",
        examples: ["Create a playlist folder called Moods in Listenify"],
        parameters: [.required("Name", "The folder's name.")],
        content: ["Playlist folders"], features: [.playlists],
        keywords: ["folder", "organise", "organize"]
    )
}

@available(iOS 27.3, *)
struct MoveListenifyPlaylistToFolderIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Move Listenify Playlist to Folder"
    static let description: IntentDescription? = IntentDescription(
        "Moves a playlist into a playlist folder in Listenify, or out of its folder when no folder is given.",
        categoryName: "Playlists"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Folder", description: "The destination folder. Leave empty to take the playlist out of its folder.")
    var folder: ListenifyPlaylistFolder?

    static var parameterSummary: some ParameterSummary {
        Summary("Move \(\.$playlist) to \(\.$folder)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { $0.entity(try $0.move(playlist, to: folder)) }
        if let folder {
            return .result(value: updated, dialog: "Moved \(updated.title) into \(folder.name).")
        }
        return .result(value: updated, dialog: "Moved \(updated.title) out of its folder.")
    }

    static let catalog = SiriActionDescriptor(
        MoveListenifyPlaylistToFolderIntent.self, .playlists, "folder",
        examples: ["Move my Gym playlist to the Workouts folder in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .optional("Folder", "A playlist folder.")],
        content: ["Playlists", "Playlist folders"], features: [.playlists],
        keywords: ["folder", "move", "organise"]
    )
}

@available(iOS 27.3, *)
struct PinListenifyPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Pin Listenify Playlist"
    static let description: IntentDescription? = IntentDescription("Pins a playlist to the top of the Listenify library, or unpins it.", categoryName: "Playlists")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    @Parameter(title: "Pinned", default: true)
    var pinned: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$playlist) pinned to \(\.$pinned)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let updated = try await siri.run(Self.catalog.id) { $0.entity(try $0.setPinned(pinned, playlist)) }
        return .result(value: updated, dialog: pinned ? "Pinned \(updated.title)." : "Unpinned \(updated.title).")
    }

    static let catalog = SiriActionDescriptor(
        PinListenifyPlaylistIntent.self, .playlists, "pin",
        examples: ["Pin my Late Night playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists."), .optional("Pinned", "On to pin, off to unpin.")],
        content: ["Playlists"], features: [.playlists],
        keywords: ["pin", "unpin", "top"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let playlistIntents: [any SiriCataloguedIntent.Type] = [
        CreateListenifyPlaylistIntent.self, CreateListenifyPlaylistFromSourceIntent.self, GenerateListenifyPlaylistIntent.self,
        AddListenifyAudioToPlaylistIntent.self, AddSongsToListenifyPlaylistIntent.self, AddCurrentSongToListenifyPlaylistIntent.self,
        RemoveSongFromListenifyPlaylistIntent.self, RenameListenifyPlaylistIntent.self, DuplicateListenifyPlaylistIntent.self,
        MergeListenifyPlaylistsIntent.self, RemoveListenifyPlaylistDuplicatesIntent.self, SortListenifyPlaylistIntent.self,
        GetListenifyPlaylistSongsIntent.self, FindListenifyPlaylistsWithSongIntent.self, DeleteListenifyPlaylistIntent.self,
        CreateListenifyPlaylistFolderIntent.self, MoveListenifyPlaylistToFolderIntent.self, PinListenifyPlaylistIntent.self,
    ]
}
