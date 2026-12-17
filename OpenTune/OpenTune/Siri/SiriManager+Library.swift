import AppIntents
import Foundation
import OpenTuneCore
import RecommendationKit

@available(iOS 27.0, *)
extension SiriManager {
    // MARK: Playlists

    func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { throw SiriError.invalidName }
        return trimmed
    }

    @discardableResult
    func createPlaylist(named name: String, songs: [Song], description: String? = nil) throws -> LocalPlaylist {
        try require(FeatureFlags.playlists, "Playlists")
        let name = try validatedName(name)
        var seen = Set<String>()
        let unique = songs.filter { seen.insert($0.videoId).inserted }
        let id = library.createPlaylist(name, description: description, songs: unique)
        library.flushPersistence()
        guard let playlist = library.playlist(id) else { throw SiriError.servicesUnavailable }
        return playlist
    }

    func songs(from source: ListenifyPlaylistSource, limit: Int) async throws -> [Song] {
        let limit = min(max(limit, 1), 500)
        let songs: [Song]
        switch source {
        case .favorites: songs = library.liked
        case .recentlyPlayed: songs = library.recent
        case .listeningHistory:
            guard library.isRecordingHistory || !library.history.isEmpty else { throw SiriError.historyOff }
            var seen = Set<String>()
            songs = library.history.sorted { $0.playedAt > $1.playedAt }.map(\.song).filter { seen.insert($0.videoId).inserted }
        case .downloads: songs = self.songs(in: .downloads)
        case .recommendations: songs = try await recommendations(.forYou, limit: limit)
        case .topSongs: songs = self.songs(in: .mostPlayed)
        case .queue: songs = (player.current.map { [$0] } ?? []) + Array(player.upNext)
        case .similarToCurrent: songs = try await similarSongs(to: try currentSong(), limit: limit)
        }
        guard !songs.isEmpty else {
            throw SiriError.emptyCollection(String(localized: ListenifyPlaylistSource.caseDisplayRepresentations[source]?.title ?? "That source"))
        }
        return Array(songs.prefix(limit))
    }

    /// Natural-language playlist generation through the app's own generator. Every song is a real
    /// catalogue or library result; if too few are found nothing is created.
    func generatePlaylist(describing prompt: String, name: String?, save: Bool) async throws -> (playlist: LocalPlaylist?, generated: GeneratedPlaylist) {
        try require(FeatureFlags.generatePlaylist, "Playlist generation")
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw SiriError.invalidName }
        let service = MusicIntelligenceService(store: library.intelligenceStore)
        let options = MIEGenerateOptions(scope: isOffline ? .libraryOnly : .catalogAndLibrary)
        let result = try await service.generate(prompt, options: options)
        let generated = result.generatedPlaylist
        try Task.checkCancellation()
        guard generated.songs.count >= PlaylistGenerator.minimumSongs else { throw SiriError.generationFailed }
        resolver.remember(generated.songs)
        guard save else { return (nil, generated) }
        let playlist = try createPlaylist(named: name ?? generated.title, songs: generated.songs, description: generated.summary)
        return (playlist, generated)
    }

    /// Returns how many songs were actually added (duplicates already in the playlist are not added twice).
    func add(_ songs: [Song], to entity: ListenifyPlaylist) throws -> (added: Int, playlist: LocalPlaylist) {
        try require(FeatureFlags.playlists, "Playlists")
        let playlist = try playlist(for: entity)
        guard !songs.isEmpty else { throw SiriError.songMissing }
        let existing = Set(playlist.songs.map(\.videoId))
        let fresh = songs.filter { !existing.contains($0.videoId) }
        let added = fresh.isEmpty ? 0 : library.add(fresh, to: playlist.id)
        library.flushPersistence()
        return (added, library.playlist(playlist.id) ?? playlist)
    }

    func remove(_ songEntity: ListenifySong, from entity: ListenifyPlaylist) throws -> LocalPlaylist {
        let playlist = try playlist(for: entity)
        guard playlist.songs.contains(where: { $0.videoId == songEntity.id }) else {
            throw SiriError.songNotInPlaylist(song: songEntity.title, playlist: playlist.name)
        }
        library.remove(songEntity.id, from: playlist.id)
        library.flushPersistence()
        return library.playlist(playlist.id) ?? playlist
    }

    func rename(_ entity: ListenifyPlaylist, to name: String) throws -> LocalPlaylist {
        let playlist = try playlist(for: entity)
        library.renamePlaylist(playlist.id, to: try validatedName(name))
        library.flushPersistence()
        return library.playlist(playlist.id) ?? playlist
    }

    func duplicate(_ entity: ListenifyPlaylist, name: String?) throws -> LocalPlaylist {
        let playlist = try playlist(for: entity)
        let newName = try name.map(validatedName)
        guard let id = library.duplicatePlaylist(playlist.id, newName: newName), let copy = library.playlist(id) else {
            throw SiriError.servicesUnavailable
        }
        library.flushPersistence()
        return copy
    }

    func merge(_ entities: [ListenifyPlaylist], named name: String) throws -> LocalPlaylist {
        let playlists = try entities.map(playlist(for:))
        guard playlists.count >= 2 else { throw SiriError.nothingMatched(String(localized: "two or more playlists to merge")) }
        return try createPlaylist(
            named: name,
            songs: playlists.flatMap(\.songs),
            description: String(localized: "Merged from \(playlists.map(\.name).formatted(.list(type: .and)))")
        )
    }

    func removeDuplicates(in entity: ListenifyPlaylist) throws -> Int {
        let playlist = try playlist(for: entity)
        let duplicates = library.duplicateTracks(in: playlist.id).count
        guard duplicates > 0 else { return 0 }
        library.removeDuplicateTracks(in: playlist.id)
        library.flushPersistence()
        return playlist.songs.count - (library.playlist(playlist.id)?.songs.count ?? playlist.songs.count)
    }

    func sort(_ entity: ListenifyPlaylist, by order: ListenifyPlaylistSort) throws -> LocalPlaylist {
        let playlist = try playlist(for: entity)
        guard playlist.songs.count > 1 else { return playlist }
        let key = MusicMemorySnapshot.key
        let sorted: [Song]
        switch order {
        case .title: sorted = playlist.songs.sorted { key($0.title) < key($1.title) }
        case .artist: sorted = playlist.songs.sorted { (key($0.artist), key($0.title)) < (key($1.artist), key($1.title)) }
        case .album:
            sorted = playlist.songs.sorted {
                (key($0.albumName ?? ""), $0.discNumber ?? 1, $0.trackNumber ?? 0) < (key($1.albumName ?? ""), $1.discNumber ?? 1, $1.trackNumber ?? 0)
            }
        case .dateAdded:
            sorted = playlist.songs.sorted {
                (library.dateAdded(for: $0.videoId) ?? .distantPast) > (library.dateAdded(for: $1.videoId) ?? .distantPast)
            }
        case .mostPlayed: sorted = playlist.songs.sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
        case .duration: sorted = playlist.songs.sorted { $0.durationMs < $1.durationMs }
        case .reversed: sorted = playlist.songs.reversed()
        case .shuffled: sorted = playlist.songs.shuffled()
        }
        library.reorder(playlist.id, sorted)
        library.flushPersistence()
        return library.playlist(playlist.id) ?? playlist
    }

    func playlists(containing songEntity: ListenifySong) -> [LocalPlaylist] {
        library.playlists.filter { $0.songs.contains { $0.videoId == songEntity.id } }
    }

    func delete(_ entity: ListenifyPlaylist) throws -> String {
        let playlist = try playlist(for: entity)
        library.deletePlaylist(playlist.id)
        library.flushPersistence()
        guard library.playlist(playlist.id) == nil else { throw SiriError.servicesUnavailable }
        return playlist.name
    }

    func shareText(for playlist: LocalPlaylist) -> String {
        var lines = [playlist.name]
        if let description = playlist.description, !description.isEmpty { lines.append(description) }
        lines.append("")
        for (index, song) in playlist.songs.enumerated() {
            lines.append("\(index + 1). \(song.title) — \(song.artistLine)")
        }
        return lines.joined(separator: "\n")
    }

    func createFolder(named name: String) throws -> PlaylistFolder {
        let id = library.createFolder(try validatedName(name))
        library.flushPersistence()
        guard let folder = library.folders.first(where: { $0.id == id }) else { throw SiriError.servicesUnavailable }
        return folder
    }

    func move(_ entity: ListenifyPlaylist, to folder: ListenifyPlaylistFolder?) throws -> LocalPlaylist {
        let playlist = try playlist(for: entity)
        if let folder, !library.folders.contains(where: { $0.id == folder.id }) { throw SiriError.folderMissing }
        library.movePlaylist(playlist.id, toFolder: folder?.id)
        library.flushPersistence()
        return library.playlist(playlist.id) ?? playlist
    }

    func setPinned(_ pinned: Bool, _ entity: ListenifyPlaylist) throws -> LocalPlaylist {
        let playlist = try playlist(for: entity)
        library.setPlaylistPinned(playlist.id, isPinned: pinned)
        library.flushPersistence()
        return library.playlist(playlist.id) ?? playlist
    }

    // MARK: Library

    /// Returns false when the song was already in the requested state.
    @discardableResult
    func setLiked(_ liked: Bool, _ song: Song) throws -> Bool {
        try require(FeatureFlags.likedSongs, "Liked Songs")
        guard library.isLiked(song) != liked else { return false }
        library.toggleLike(song)
        library.flushPersistence()
        return true
    }

    @discardableResult
    func setSaved(_ saved: Bool, _ song: Song) -> Bool {
        guard library.isSavedSong(song) != saved else { return false }
        library.toggleSavedSong(song)
        library.flushPersistence()
        return true
    }

    func setFollowed(_ followed: Bool, _ entity: ListenifyArtist) throws -> String {
        let artist = try artist(for: entity)
        guard let browseId = artist.browseId else {
            throw SiriError.nothingMatched(String(localized: "a catalogue page for \(artist.name), so it can't be followed"))
        }
        if library.isSavedArtist(browseId) != followed {
            library.toggleSavedArtist(SavedArtist(
                browseId: browseId, name: artist.name, thumbnailUrl: artist.songs.lazy.compactMap(\.thumbnailUrl).first
            ))
            library.flushPersistence()
        }
        return artist.name
    }

    /// Apple audio schema: like, dislike or clear the rating of an audio item.
    func setAffinity(_ state: ListenifyAffinity, for item: ListenifyAudioItem) async throws -> String {
        switch item {
        case let .artist(entity):
            switch state {
            case .like: return try setFollowed(true, entity)
            case .unset, .dislike: return try setFollowed(false, entity)
            }
        case .liveRadioStation(let entity):
            let name = try await setRadioFavorite(state == .like, stationID: entity.id)
            return name
        default:
            guard let content = try await content(of: item) else { throw SiriError.playbackUnavailable }
            for song in content.songs {
                switch state {
                case .like:
                    try setLiked(true, song)
                case .unset:
                    try setLiked(false, song)
                case .dislike:
                    try setLiked(false, song)
                    await UserMusicRecommendationManager.shared.recordDJFeedback(for: song, liked: false)
                }
            }
            return content.name
        }
    }

    /// Apple audio schema: add an audio item to the library.
    func addToLibrary(_ item: ListenifyAudioItem) async throws -> String {
        switch item {
        case let .artist(entity):
            return try setFollowed(true, entity)
        case let .liveRadioStation(entity):
            return try await setRadioFavorite(true, stationID: entity.id)
        case let .songCollection(entity):
            guard let mix = mix(entity.id) else { throw SiriError.mixMissing }
            return try createPlaylist(named: mix.title, songs: mix.songs, description: mix.summary).name
        case .algorithmicRadioStation:
            throw SiriError.nothingMatched(String(localized: "anything to add: mood stations are already part of Listenify"))
        default:
            guard let content = try await content(of: item) else { throw SiriError.playbackUnavailable }
            for song in content.songs { setSaved(true, song) }
            return content.name
        }
    }

    struct LibraryStatistics: Sendable {
        var songs: Int, liked: Int, playlists: Int, albums: Int, artists: Int, downloads: Int, imported: Int, storageMB: Int
    }

    func libraryStatistics() -> LibraryStatistics {
        LibraryStatistics(
            songs: library.allLibrarySongs.count,
            liked: library.liked.count,
            playlists: library.playlists.count,
            albums: resolver.albums(limit: .max).count,
            artists: resolver.artists(limit: .max).count,
            downloads: library.downloads.count,
            imported: library.importedTracks.count,
            storageMB: Int(library.downloadedBytes / 1_048_576)
        )
    }

    // MARK: Downloads

    /// Queues downloads. Returns the number newly queued: queued is never reported as finished.
    func download(_ songs: [Song], title: String?) throws -> Int {
        try require(FeatureFlags.downloads, "Downloads")
        let pending = songs.filter { !$0.isLocalTrack && !library.isDownloaded($0) && library.downloading[$0.videoId] == nil }
        guard !pending.isEmpty else {
            if songs.count == 1, let only = songs.first {
                throw only.isLocalTrack ? SiriError.videoNotDownloadable : SiriError.alreadyDownloaded(only.title)
            }
            return 0
        }
        if isOffline { throw SiriError.offline }
        if pending.count == 1 {
            library.download(pending[0])
        } else {
            library.downloadAll(pending, batchTitle: title)
        }
        return pending.count
    }

    func downloadStatus() async -> ListenifyDownloadStatus {
        let counts = await library.downloadCounts()
        let jobs = await library.downloadJobs()
        let status = ListenifyDownloadStatus()
        status.downloadedCount = library.downloads.count
        status.activeCount = counts.active
        status.queuedCount = counts.queued
        status.pausedCount = counts.paused
        status.failedCount = counts.failed
        let unfinished = jobs.filter { [.queued, .downloading, .paused].contains($0.state) }
        status.progressPercent = unfinished.isEmpty ? 0 : Int((unfinished.reduce(0) { $0 + $1.progress } / Double(unfinished.count)) * 100)
        status.storageMegabytes = Int(library.downloadedBytes / 1_048_576)
        return status
    }

    func controlDownloads(_ control: ListenifyDownloadControl) async throws -> Int {
        try require(FeatureFlags.downloads, "Downloads")
        let jobs = await library.downloadJobs()
        switch control {
        case .pauseAll:
            let targets = jobs.filter { $0.state == .queued || $0.state == .downloading }
            targets.forEach { library.pauseDownload($0.videoId) }
            return targets.count
        case .resumeAll:
            let targets = jobs.filter { $0.state == .paused }
            targets.forEach { library.resumeDownload($0.videoId) }
            return targets.count
        case .retryFailed:
            let failed = jobs.count { $0.state == .failed }
            if failed > 0 { library.retryFailedDownloads() }
            return failed
        case .cancelAll:
            let unfinished = jobs.count { [.queued, .downloading, .paused].contains($0.state) }
            if unfinished > 0 { library.cancelAllDownloads() }
            return unfinished
        }
    }

    func cancelDownload(_ entity: ListenifySong) throws {
        guard library.downloading[entity.id] != nil else { throw SiriError.downloadMissing }
        library.cancelDownload(entity.id)
    }

    func removeDownload(_ entity: ListenifySong) throws -> String {
        guard let download = library.downloads.first(where: { $0.song.videoId == entity.id }) else { throw SiriError.downloadMissing }
        library.removeDownload(entity.id)
        library.flushPersistence()
        return download.song.title
    }
}
