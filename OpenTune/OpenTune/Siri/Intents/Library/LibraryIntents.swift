import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
struct SetListenifySongLikedIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Like or Unlike Song in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Adds a song to Liked Songs in Listenify or removes it. Uses the song playing now when no song is given.",
        categoryName: "Library",
        searchKeywords: ["favorite", "like", "unlike", "heart"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "The song to like or unlike. The current song is used when empty.")
    var song: ListenifySong?

    @Parameter(title: "Liked", default: true)
    var liked: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$song) liked to \(\.$liked) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifySong> & ProvidesDialog {
        let (entity, changed) = try await siri.run(Self.catalog.id) { manager in
            let target = try song.map(manager.song(for:)) ?? manager.currentSong()
            let changed = try manager.setLiked(liked, target)
            return (manager.entity(target), changed)
        }
        if liked {
            return .result(value: entity, dialog: changed ? "Added \(entity.title) to Liked Songs." : "\(entity.title) is already in Liked Songs.")
        }
        return .result(value: entity, dialog: changed ? "Removed \(entity.title) from Liked Songs." : "\(entity.title) wasn't in Liked Songs.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifySongLikedIntent.self, .library, "heart.fill",
        examples: ["Favorite the current song in Listenify", "Unfavorite this song in Listenify"],
        parameters: [.optional("Song", "Defaults to the song playing now."), .optional("Liked", "On to like, off to unlike.")],
        content: ["Songs"], features: [.likedSongs],
        keywords: ["like", "favorite", "unlike", "heart"]
    )
}

@available(iOS 27.3, *)
struct SetListenifySongSavedIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Save or Remove Song in Listenify Library"
    static let description: IntentDescription? = IntentDescription(
        "Saves a song to the Listenify library or removes a saved song from it. Uses the song playing now when no song is given. Removing does not delete downloads or playlist entries.",
        categoryName: "Library"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "The song to save or remove. The current song is used when empty.")
    var song: ListenifySong?

    @Parameter(title: "Saved", default: true)
    var saved: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$song) saved to \(\.$saved) in the Listenify library")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifySong> & ProvidesDialog {
        let (entity, changed) = try await siri.run(Self.catalog.id) { manager in
            let target = try song.map(manager.song(for:)) ?? manager.currentSong()
            let changed = manager.setSaved(saved, target)
            return (manager.entity(target), changed)
        }
        if saved {
            return .result(value: entity, dialog: changed ? "Saved \(entity.title) to your library." : "\(entity.title) is already saved.")
        }
        return .result(value: entity, dialog: changed ? "Removed \(entity.title) from your saved songs." : "\(entity.title) wasn't saved.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifySongSavedIntent.self, .library, "bookmark",
        examples: ["Save this song to my Listenify library", "Remove this song from my Listenify library"],
        parameters: [.optional("Song", "Defaults to the song playing now."), .optional("Saved", "On to save, off to remove.")],
        content: ["Songs"],
        keywords: ["save", "remove", "library"]
    )
}

@available(iOS 27.3, *)
struct FollowListenifyArtistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Follow or Unfollow Artist in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Follows an artist in Listenify so they appear under followed artists, or stops following them.",
        categoryName: "Library"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Artist")
    var artist: ListenifyArtist

    @Parameter(title: "Follow", default: true)
    var follow: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set following \(\.$artist) to \(\.$follow) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { try $0.setFollowed(follow, artist) }
        return .result(dialog: follow ? "Following \(name)." : "No longer following \(name).")
    }

    static let catalog = SiriActionDescriptor(
        FollowListenifyArtistIntent.self, .library, "person.crop.circle.badge.plus",
        examples: ["Follow The Weeknd in Listenify", "Unfollow The Weeknd in Listenify"],
        parameters: [.required("Artist", "An artist in your library."), .optional("Follow", "On to follow, off to unfollow.")],
        content: ["Artists"],
        keywords: ["follow", "unfollow", "artist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyLibrarySongsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Library Collection"
    static let description: IntentDescription? = IntentDescription(
        "Returns songs from one of the person's Listenify collections without playing them: Liked Songs, Downloads, Recently Added, Recently Played, Most Played, All Songs, Imported files, or songs not played lately. Read-only.",
        categoryName: "Library",
        searchKeywords: ["what are my favorite songs", "what did I listen to", "recently added", "most played", "what have I downloaded"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Collection", description: "Which library collection to read, such as Liked Songs or Recently Played.")
    var collection: ListenifyLibraryCollection

    @Parameter(title: "Limit", description: "The most songs to return.", default: 20, inclusiveRange: (1, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Get up to \(\.$limit) songs from \(\.$collection) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifySong]> & ProvidesDialog {
        let (songs, total) = try await siri.run(Self.catalog.id) { manager in
            let all = manager.songs(in: collection)
            return (manager.entities(Array(all.prefix(limit))), all.count)
        }
        guard let first = songs.first else {
            return .result(value: songs, dialog: "\(collection.title) is empty.")
        }
        return .result(value: songs, dialog: "\(collection.title) has \(total) songs, starting with \(first.title) by \(first.artistName).")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyLibrarySongsIntent.self, .library, "music.note.list",
        examples: [
            "What are my favorite songs in Listenify?",
            "What did I add recently in Listenify?",
            "What do I play the most in Listenify?",
            "What music have I downloaded in Listenify?",
        ],
        parameters: [.required("Collection", "A library collection."), .optional("Limit", "Up to 100 songs. Defaults to 20.")],
        content: ["Library collections", "Listening history"],
        keywords: ["favorites", "recent", "most played", "downloads", "history"]
    )
}

@available(iOS 27.3, *)
struct GetListenifyLibraryStatisticsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Library Statistics"
    static let description: IntentDescription? = IntentDescription(
        "Returns how many songs, liked songs, playlists, albums, artists, downloads and imported files are in the Listenify library, and how much storage downloads use.",
        categoryName: "Library"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let stats = try await siri.run(Self.catalog.id) { $0.libraryStatistics() }
        let text = String(localized: "Your Listenify library has \(stats.songs) songs, \(stats.liked) liked songs, \(stats.playlists) playlists, \(stats.albums) albums and \(stats.artists) artists. \(stats.downloads) songs are downloaded, using \(stats.storageMB) megabytes.")
        return .result(value: text, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyLibraryStatisticsIntent.self, .library, "chart.bar.doc.horizontal",
        examples: ["How many songs are in my Listenify library?", "How many playlists do I have in Listenify?"],
        content: ["The library"],
        keywords: ["count", "how many", "library size"],
        preview: .libraryStatistics
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let libraryIntents: [any SiriCataloguedIntent.Type] = [
        AddListenifyAudioToLibraryIntent.self, UpdateListenifyAudioAffinityIntent.self, SetListenifySongLikedIntent.self,
        SetListenifySongSavedIntent.self, FollowListenifyArtistIntent.self, GetListenifyLibrarySongsIntent.self,
        GetListenifyLibraryStatisticsIntent.self,
    ]
}
