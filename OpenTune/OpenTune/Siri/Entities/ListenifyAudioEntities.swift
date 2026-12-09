import AppIntents
import CoreSpotlight
import Foundation
import OpenTuneCore

// Apple-defined audio schema entities. Identifiers are the app's persisted identifiers
// (video id, playlist id) or keys derived from persisted metadata (normalised album / artist name).

@available(iOS 27.0, *)
@AppEntity(schema: .audio.artist)
struct ListenifyArtist: IndexedEntity {
    static let defaultQuery = ListenifyArtistQuery()

    let id: String
    var name: String

    @Property(title: "Song Count")
    var songCount: Int

    @Property(title: "Followed")
    var isFollowed: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(songCount) songs in library",
            image: .init(systemName: "music.microphone")
        )
    }

    init(id: String, name: String, songCount: Int = 0, isFollowed: Bool = false) {
        self.id = id
        self.name = name
        self.songCount = songCount
        self.isFollowed = isFollowed
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.album)
struct ListenifyAlbum: IndexedEntity {
    static let defaultQuery = ListenifyAlbumQuery()

    let id: String
    var title: String
    var artistName: String
    var artists: [ListenifyArtist]
    var universalProductCode: String?

    @Property(title: "Song Count")
    var songCount: Int

    var artworkURL: URL?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(artistName)",
            image: artworkURL.map { .init(url: $0) } ?? .init(systemName: "square.stack")
        )
    }

    init(id: String, title: String, artistName: String, songCount: Int, artworkURL: URL? = nil) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.artists = [ListenifyArtist(id: SiriEntityResolver.artistKey(artistName), name: artistName)]
        self.universalProductCode = nil
        self.songCount = songCount
        self.artworkURL = artworkURL
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.song)
struct ListenifySong: IndexedEntity {
    static let defaultQuery = ListenifySongQuery()

    let id: String
    var title: String
    var artistName: String
    var composerName: String?
    var albumTitle: String?
    var artists: [ListenifyArtist]
    var album: ListenifyAlbum?
    var composers: [ListenifyArtist]
    var internationalStandardRecordingCode: String?

    @Property(title: "Duration")
    var durationSeconds: Double?

    @Property(title: "Genre")
    var genre: String?

    @Property(title: "Release Year")
    var releaseYear: Int?

    @Property(title: "Liked")
    var isLiked: Bool

    @Property(title: "Downloaded")
    var isDownloaded: Bool

    @Property(title: "In Library")
    var isInLibrary: Bool

    @Property(title: "Play Count")
    var playCount: Int

    var artworkURL: URL?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: albumTitle.map { "\(artistName) — \($0)" } ?? "\(artistName)",
            image: artworkURL.map { .init(url: $0) } ?? .init(systemName: "music.note")
        )
    }

    init(song: Song, isLiked: Bool, isDownloaded: Bool, isInLibrary: Bool, playCount: Int) {
        id = song.videoId
        title = song.title
        artistName = song.artistLine
        composerName = nil
        albumTitle = song.albumName.flatMap { $0.isEmpty ? nil : $0 }
        let primary = MusicMemorySnapshot.primaryArtist(song.artist)
        artists = primary.isEmpty ? [] : [ListenifyArtist(id: SiriEntityResolver.artistKey(song.artist), name: primary)]
        let art = song.thumbnailUrl.flatMap(URL.init(string:))
        album = albumTitle.map {
            ListenifyAlbum(id: SiriEntityResolver.albumKey($0), title: $0, artistName: primary, songCount: 1, artworkURL: art)
        }
        composers = []
        internationalStandardRecordingCode = nil
        let ms = song.durationMs
        durationSeconds = ms > 0 ? Double(ms) / 1_000 : nil
        genre = song.genre
        releaseYear = song.releaseYear
        self.isLiked = isLiked
        self.isDownloaded = isDownloaded
        self.isInLibrary = isInLibrary
        self.playCount = playCount
        artworkURL = art
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.playlist)
struct ListenifyPlaylist: IndexedEntity {
    static let defaultQuery = ListenifyPlaylistQuery()

    let id: String
    var title: String
    var owner: ListenifyPlaylistOwner?
    var createdByMe: Bool?
    var curatedForMe: Bool?

    @Property(title: "Song Count")
    var songCount: Int

    @Property(title: "Duration")
    var durationSeconds: Double

    @Property(title: "Description")
    var playlistDescription: String?

    @Property(title: "Folder")
    var folderName: String?

    @Property(title: "Pinned")
    var isPinned: Bool

    @Property(title: "Last Updated")
    var updatedAt: Date

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: folderName.map { "\(songCount) songs · \($0)" } ?? "\(songCount) songs",
            image: .init(systemName: "music.note.list")
        )
    }

    init(_ playlist: LocalPlaylist, folderName: String?) {
        id = playlist.id
        title = playlist.name
        // Local playlists belong to the person; no account name is exposed through the entity.
        owner = nil
        createdByMe = true
        curatedForMe = false
        songCount = playlist.songs.count
        durationSeconds = Double(playlist.songs.reduce(Int64(0)) { $0 + max($1.durationMs, 0) }) / 1_000
        playlistDescription = playlist.description
        self.folderName = folderName
        isPinned = playlist.isPinned
        updatedAt = playlist.updatedAt
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.liveRadioStation)
struct ListenifyRadioStation: AppEntity {
    static let defaultQuery = ListenifyRadioStationQuery()

    let id: String
    var title: String
    var providerName: String?

    @Property(title: "Country")
    var country: String

    @Property(title: "Tags")
    var tags: [String]

    @Property(title: "Favorite")
    var isFavorite: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\([country, tags.prefix(2).joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · "))",
            image: .init(systemName: "dot.radiowaves.left.and.right")
        )
    }

    init(_ station: RadioStation, isFavorite: Bool) {
        id = station.id
        title = station.name
        providerName = nil
        country = station.country
        tags = station.tags
        self.isFavorite = isFavorite
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .audio.algorithmicRadioStation)
struct ListenifyMoodStation: AppEntity {
    static let defaultQuery = ListenifyMoodStationQuery()

    let id: String
    var title: String
    var curatedForMe: Bool?

    @Property(title: "Description")
    var prompt: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "Mood Station", image: .init(systemName: "waveform"))
    }

    init(_ station: MoodStation) {
        id = station.id
        title = station.name
        curatedForMe = true
        prompt = station.prompt
    }
}

/// A generated set of songs: Made For You mixes, Smart Collections, Rediscover and Offline Mixes.
@available(iOS 27.0, *)
@AppEntity(schema: .audio.songCollection)
struct ListenifyMix: AppEntity {
    static let defaultQuery = ListenifyMixQuery()

    let id: String
    var title: String?

    @Property(title: "Summary")
    var summary: String

    @Property(title: "Song Count")
    var songCount: Int

    @Property(title: "Kind")
    var kind: ListenifyMixKind

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title ?? "")", subtitle: "\(summary)", image: .init(systemName: "sparkles.rectangle.stack"))
    }

    init(id: String, title: String, summary: String, songCount: Int, kind: ListenifyMixKind) {
        self.id = id
        self.title = title
        self.summary = summary
        self.songCount = songCount
        self.kind = kind
    }
}

@available(iOS 27.0, *)
enum ListenifyMixKind: String, AppEnum {
    case madeForYou, smartCollection, rediscover, offlineMix

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mix Kind"
    static let caseDisplayRepresentations: [ListenifyMixKind: DisplayRepresentation] = [
        .madeForYou: "Made For You",
        .smartCollection: "Smart Collection",
        .rediscover: "Rediscover",
        .offlineMix: "Offline Mix",
    ]
}

/// The audio item union the Apple audio schemas pass to play, add and like actions.
@available(iOS 27.0, *)
@UnionValue
enum ListenifyAudioItem {
    case song(ListenifySong)
    case album(ListenifyAlbum)
    case artist(ListenifyArtist)
    case playlist(ListenifyPlaylist)
    case songCollection(ListenifyMix)
    case liveRadioStation(ListenifyRadioStation)
    case algorithmicRadioStation(ListenifyMoodStation)
}

/// Who owns a playlist, as the Apple audio schema defines it.
@available(iOS 27.0, *)
@UnionValue
enum ListenifyPlaylistOwner {
    case person(IntentPerson)
    case name(String)
}

/// The Apple audio schema's pre-warmed queue token. Listenify's player starts a queue when it loads
/// it, so the app never produces one; the type exists because the play schema declares the parameter.
@available(iOS 27.0, *)
@AppEntity(schema: .audio.warmupAudioQueueResult)
struct ListenifyWarmupAudioQueueResult: TransientAppEntity {
    init() {}

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Prepared Queue")
    }
}
