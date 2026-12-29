import Foundation
import OpenTuneCore

/// Builds the WSE library snapshot from the real Listenify Library on the
/// iPhone. Nothing here invents songs, playlists or listening data.
@MainActor
enum WSELibraryBridge {
    /// Every song the snapshot may reference, de-duplicated by video id.
    static func allSongs(in library: Library) -> [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        func add(_ songs: [Song]) {
            for song in songs where seen.insert(song.videoId).inserted {
                result.append(song)
            }
        }
        add(library.allLibrarySongs)
        add(library.playlists.flatMap(\.songs))
        add(library.liked)
        add(library.savedSongs)
        add(library.recent)
        add(library.downloads.map(\.song))
        add(library.importedTracks)
        return result
    }

    static func snapshot(from library: Library, revision: Int64) -> WSESongLibrarySnapshot {
        let songs = allSongs(in: library)
        let songIDs = Set(songs.map(\.videoId))
        let songRecords = songs.map { song -> WSESongRecord in
            WSESongRecord(
                id: song.videoId,
                title: song.title,
                artist: song.artist,
                album: song.albumName ?? "",
                durationMs: Int(min(Int64.max, song.durationMs)),
                artworkID: song.thumbnailUrl,
                providerID: song.isLocalTrack ? "local" : "provider",
                isExplicit: song.isExplicit ?? false,
                isLocal: song.isLocalTrack,
                isAvailableOffline: library.offline(song.videoId) != nil,
                addedAt: library.dateAdded(for: song.videoId),
                playCount: library.playCount(for: song.videoId),
                lastPlayedAt: library.lastPlayed(for: song.videoId)
            )
        }

        // Same order as the iPhone Library: pinned first, then most recently
        // updated. The Watch keeps this order instead of sorting by id.
        let orderedPlaylists = library.playlists.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }
        let playlists = orderedPlaylists.map { playlist in
            WSEPlaylistRecord(
                id: playlist.id,
                name: playlist.name,
                descriptionText: playlist.description,
                songIDs: playlist.songs.map(\.videoId),
                artworkPath: playlist.customArtworkPath,
                folderID: playlist.folderId,
                createdAt: playlist.createdAt,
                updatedAt: playlist.updatedAt,
                isPinned: playlist.isPinned
            )
        }

        let folders = library.folders.map { folder in
            WSEPlaylistFolderRecord(
                id: folder.id,
                name: folder.name,
                playlistIDs: library.playlists.filter { $0.folderId == folder.id }.map(\.id)
            )
        }

        let favorites = library.likedIds.filter { songIDs.contains($0) }.sorted()
        let albums = Array(Set(library.saved.map(\.title))).sorted()
        let artists = Array(Set(library.savedArtists.map(\.name))).sorted()

        let recentRecords = historyRecords(in: library, songIDs: songIDs)

        return WSESongLibrarySnapshot(
            revision: revision,
            generatedAt: Date(),
            songs: songRecords,
            playlists: playlists,
            folders: folders,
            favoriteSongIDs: favorites,
            savedAlbums: albums,
            savedArtists: artists,
            recentlyPlayed: recentRecords,
            playbackPreferences: WSEPlaybackPreferences(),
            libraryPreferences: [:]
        ).normalized()
    }

    /// Recently-played records derived from the real play history, capped at
    /// the same 100 entries the watch replica keeps.
    static func historyRecords(in library: Library, songIDs: Set<String>? = nil) -> [WSEPlayHistoryRecord] {
        let ids = songIDs ?? Set(allSongs(in: library).map(\.videoId))
        var records: [WSEPlayHistoryRecord] = []
        var seen = Set<String>()
        for (index, song) in library.recent.enumerated() where ids.contains(song.videoId) && seen.insert(song.videoId).inserted {
            let playedAt = library.lastPlayed(for: song.videoId) ?? Date()
            records.append(WSEPlayHistoryRecord(id: "\(song.videoId)-\(index)", songID: song.videoId, playedAt: playedAt))
        }
        records.sort { $0.playedAt > $1.playedAt }
        return records.count > 100 ? Array(records.prefix(100)) : records
    }

    /// Offline audio files Listenify owns on disk and may copy to the watch.
    /// Provider-resolved audio and Apple Music are never included.
    static func offlineAudio(in library: Library) -> [(song: Song, url: URL, bytes: Int64)] {
        var result: [(Song, URL, Int64)] = []
        var seen = Set<String>()
        for song in allSongs(in: library) where seen.insert(song.videoId).inserted {
            guard let offline = library.offline(song.videoId) else { continue }
            let url = offline.url
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard bytes > 0 else { continue }
            result.append((song, url, bytes))
        }
        return result
    }

    /// Finds a song anywhere in the library (library list, playlists, likes,
    /// saved songs) so favorite mutations from the watch can be applied.
    static func findSong(id: String, in library: Library) -> Song? {
        if let song = library.allLibrarySongs.first(where: { $0.videoId == id }) { return song }
        if let song = library.liked.first(where: { $0.videoId == id }) { return song }
        if let song = library.savedSongs.first(where: { $0.videoId == id }) { return song }
        if let song = library.recent.first(where: { $0.videoId == id }) { return song }
        for playlist in library.playlists {
            if let song = playlist.songs.first(where: { $0.videoId == id }) { return song }
        }
        return nil
    }
}
