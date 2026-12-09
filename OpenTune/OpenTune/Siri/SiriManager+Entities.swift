import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
extension SiriManager {
    // MARK: Model → entity

    func entity(_ song: Song) -> ListenifySong {
        ListenifySong(
            song: song,
            isLiked: library.isLiked(song),
            isDownloaded: song.isLocalTrack || library.isDownloaded(song),
            isInLibrary: resolver.isInLibrary(song.videoId),
            playCount: library.playCount(for: song.videoId)
        )
    }

    func entities(_ songs: [Song]) -> [ListenifySong] { songs.map(entity) }

    func entity(_ playlist: LocalPlaylist) -> ListenifyPlaylist {
        let folder = playlist.folderId.flatMap { id in library.folders.first { $0.id == id }?.name }
        return ListenifyPlaylist(playlist, folderName: folder)
    }

    func entity(_ album: SiriEntityResolver.AlbumGroup) -> ListenifyAlbum {
        ListenifyAlbum(
            id: album.key, title: album.title, artistName: album.artist, songCount: album.songs.count,
            artworkURL: album.songs.lazy.compactMap(\.thumbnailUrl).first.flatMap(URL.init(string:))
        )
    }

    func entity(_ artist: SiriEntityResolver.ArtistGroup) -> ListenifyArtist {
        ListenifyArtist(
            id: artist.key, name: artist.name, songCount: artist.songs.count,
            isFollowed: artist.browseId.map(library.isSavedArtist) ?? false
        )
    }

    func entity(_ station: RadioStation) -> ListenifyRadioStation {
        ListenifyRadioStation(station, isFavorite: RadioPlaybackManager.shared.isFavorite(station))
    }

    // MARK: Entity → model (always re-resolved, so renamed and deleted content is handled)

    func song(for entity: ListenifySong) throws -> Song {
        guard let song = resolver.song(entity.id) else { throw SiriError.songMissing }
        return song
    }

    func playlist(for entity: ListenifyPlaylist) throws -> LocalPlaylist {
        guard let playlist = library.playlist(entity.id) else { throw SiriError.playlistMissing }
        return playlist
    }

    func album(for entity: ListenifyAlbum) throws -> SiriEntityResolver.AlbumGroup {
        guard let album = resolver.album(entity.id), !album.songs.isEmpty else { throw SiriError.albumMissing }
        return album
    }

    func artist(for entity: ListenifyArtist) throws -> SiriEntityResolver.ArtistGroup {
        guard let artist = resolver.artist(entity.id) else { throw SiriError.artistMissing }
        return artist
    }

    // MARK: Mixes

    struct MixContent {
        var id: String
        var title: String
        var summary: String
        var songs: [Song]
        var kind: ListenifyMixKind
    }

    func allMixes() -> [MixContent] {
        var result: [MixContent] = []
        if FeatureFlags.isEnabled(FeatureFlags.recommendations) {
            result += library.intelligentMixes.map {
                MixContent(id: "mix:\($0.id)", title: $0.title, summary: $0.subtitle, songs: $0.songs, kind: .madeForYou)
            }
            result += library.automaticCollections.map {
                MixContent(id: "auto:\($0.id)", title: $0.title, summary: $0.subtitle, songs: $0.songs, kind: .smartCollection)
            }
        }
        if FeatureFlags.isEnabled(FeatureFlags.rediscover) {
            result += RediscoverStore.shared.collections.map {
                MixContent(id: "rediscover:\($0.id)", title: $0.title, summary: $0.subtitle, songs: $0.songs, kind: .rediscover)
            }
        }
        if FeatureFlags.isEnabled(FeatureFlags.offlineMix) {
            result += OfflineMixStore.shared.mixes.map {
                MixContent(id: "offline:\($0.id)", title: $0.title, summary: $0.subtitle, songs: $0.songs, kind: .offlineMix)
            }
        }
        return result.filter { !$0.songs.isEmpty }
    }

    func mix(_ id: String) -> MixContent? { allMixes().first { $0.id == id } }

    func entity(_ mix: MixContent) -> ListenifyMix {
        ListenifyMix(id: mix.id, title: mix.title, summary: mix.summary, songCount: mix.songs.count, kind: mix.kind)
    }

    // MARK: Collections

    func songs(in collection: ListenifyLibraryCollection, limit: Int? = nil) -> [Song] {
        let songs: [Song]
        switch collection {
        case .favorites: songs = library.liked
        case .downloads: songs = library.downloads.sorted { $0.savedAt > $1.savedAt }.map(\.song)
        case .recentlyAdded:
            songs = library.allLibrarySongs
                .compactMap { song in library.dateAdded(for: song.videoId).map { (song, $0) } }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        case .recentlyPlayed: songs = library.recent
        case .mostPlayed:
            songs = library.allLibrarySongs
                .filter { library.playCount(for: $0.videoId) > 0 }
                .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
        case .allSongs: songs = library.allLibrarySongs
        case .imported: songs = library.importedTracks
        case .notPlayedLately:
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            songs = library.allLibrarySongs
                .filter { (library.lastPlayed(for: $0.videoId) ?? .distantPast) < cutoff }
                .sorted { (library.lastPlayed(for: $0.videoId) ?? .distantPast) < (library.lastPlayed(for: $1.videoId) ?? .distantPast) }
        }
        return limit.map { Array(songs.prefix($0)) } ?? songs
    }
}
