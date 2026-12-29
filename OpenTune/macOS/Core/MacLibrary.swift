import Foundation
import OpenTuneCore

@MainActor
final class MacLibrary: ObservableObject {
    @Published private(set) var liked: [Song] = []
    @Published private(set) var recent: [Song] = []
    @Published private(set) var playlists: [LocalPlaylist] = []
    @Published private(set) var downloads: [DownloadedSong] = []
    @Published private(set) var allLibrarySongs: [Song] = []
    @Published private(set) var searches: [String] = []
    @Published private(set) var recommendedSongs: [Song] = []
    @Published private(set) var intelligentMixes: [IntelligentMix] = []
    @Published private(set) var downloading: [String: Double] = [:]

    private(set) var likedIds: Set<String> = []
    private(set) var downloadedIds: Set<String> = []
    private(set) var playCounts: [String: Int] = [:]
    private(set) var addedDates: [String: Date] = [:]
    private(set) var lastPlayedDates: [String: Date] = [:]
    private(set) var savedCollections: [SavedCollection] = []
    private(set) var savedArtists: [SavedArtist] = []
    private(set) var revision = 0
    private var playlistsById: [String: LocalPlaylist] = [:]
    private var offlineFilesById: [String: (url: URL, loudnessDb: Double?)] = [:]

    let store: LibraryStore
    let downloadManager: DownloadManager
    private let importedDirectory: URL
    private var derivedRefreshTask: Task<Void, Never>?
    private var downloadEventsTask: Task<Void, Never>?

    init(directory: URL? = nil) {
        let dir = directory ?? OpenTuneCacheLocations.authoritativeRoot
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = LibraryStore(directory: dir)
        self.store = store
        DownloadManager.registerPrimaryStore(store)

        self.importedDirectory = dir.appendingPathComponent("Imported", isDirectory: true)
        try? FileManager.default.createDirectory(at: importedDirectory, withIntermediateDirectories: true)

        self.downloadManager = DownloadManager.instance(for: store)
        refresh(derivedDelay: .milliseconds(50))

        Task(priority: .utility) { [weak self] in
            if let cached = await DiscoveryCache.shared.loadSnapshot(allowStale: true) {
                guard let self else { return }
                if self.recommendedSongs.isEmpty {
                    self.recommendedSongs = cached.snapshot.recommendedSongs
                }
                if self.intelligentMixes.isEmpty {
                    self.intelligentMixes = cached.snapshot.mergedMixes
                }
            }
        }

        downloadEventsTask = Task { [weak self, downloadManager] in
            await downloadManager.start()
            for await job in downloadManager.eventStream() {
                guard !Task.isCancelled, let self else { return }
                switch job.state {
                case .downloading:
                    self.downloading[job.videoId] = job.progress
                case .queued, .resolving, .verifying:
                    if self.downloading[job.videoId] == nil {
                        self.downloading[job.videoId] = 0
                    }
                case .completed:
                    self.downloading.removeValue(forKey: job.videoId)
                    self.refresh()
                case .failed, .cancelled, .paused:
                    self.downloading.removeValue(forKey: job.videoId)
                }
            }
        }
    }

    deinit {
        derivedRefreshTask?.cancel()
        downloadEventsTask?.cancel()
    }

    func refresh() {
        refresh(derivedDelay: .milliseconds(120))
    }

    /// Resolves missing artwork for non-local library songs on app start and
    /// caches it in the shared Songwork element store. Local imports are skipped.
    func songworkFetchElement() async {
        let missing = allLibrarySongs.filter { !$0.isLocalTrack && ($0.thumbnailUrl ?? "").isEmpty }
        guard !missing.isEmpty else { return }
        let tracks = missing.map { song in
            LSSongworkTrack(
                id: song.videoId,
                title: song.title,
                artist: song.artist,
                album: song.albumName ?? "",
                durationSeconds: 0,
                isLocal: song.isLocalTrack,
                hasArtwork: !(song.thumbnailUrl ?? "").isEmpty
            )
        }
        let resolved = await LSSongworkElement.shared.songworkFetchElement(for: tracks)
        guard !resolved.isEmpty else { return }
        let changed = store.updateArtworkURLs(resolved)
        if changed > 0 { refresh() }
    }

    private func refresh(derivedDelay: Duration) {
        let snap = store.snapshot(recentLimit: 20)
        let downloadsFolder = store.downloadsFolder

        likedIds = Set(snap.liked.map(\.videoId))
        downloadedIds = Set(snap.downloads.map(\.song.videoId))
        playlistsById = Dictionary(snap.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        addedDates = snap.songAddedDates
        savedCollections = snap.saved
        savedArtists = snap.savedArtists
        revision &+= 1

        var offlineMap: [String: (url: URL, loudnessDb: Double?)] = [:]
        offlineMap.reserveCapacity(snap.downloads.count + snap.importedTracks.count)
        for item in snap.downloads {
            offlineMap[item.song.videoId] = (downloadsFolder.appendingPathComponent(item.fileName), item.loudnessDb)
        }
        for track in snap.importedTracks {
            if let fileName = track.localFileName {
                offlineMap[track.videoId] = (importedDirectory.appendingPathComponent(fileName), nil)
            }
        }
        offlineFilesById = offlineMap

        var counts: [String: Int] = [:]
        var lastPlayed: [String: Date] = [:]
        counts.reserveCapacity(snap.history.count)
        lastPlayed.reserveCapacity(snap.history.count)
        for record in snap.history {
            let id = record.song.videoId
            counts[id, default: 0] += 1
            if let known = lastPlayed[id], known >= record.playedAt { continue }
            lastPlayed[id] = record.playedAt
        }
        playCounts = counts
        lastPlayedDates = lastPlayed

        if liked != snap.liked { liked = snap.liked }
        if recent != snap.recent { recent = snap.recent }
        if playlists != snap.playlists { playlists = snap.playlists }
        if downloads != snap.downloads { downloads = snap.downloads }
        if searches != snap.searches { searches = snap.searches }
        if allLibrarySongs != snap.allLibrarySongs { allLibrarySongs = snap.allLibrarySongs }

        scheduleDerivedRefresh(after: derivedDelay)
    }

    func isLiked(_ song: Song) -> Bool {
        likedIds.contains(song.videoId)
    }

    func toggleLike(_ song: Song) {
        let isNowLiked = store.toggleLike(song)
        ListeningEventBus.shared.publish(.likeChanged(song: song, liked: isNowLiked, at: Date()))
        refresh()
    }

    @discardableResult
    func createPlaylist(_ name: String, description: String? = nil, songs: [Song] = []) -> String {
        var seen = Set<String>()
        let unique = songs.filter { seen.insert($0.videoId).inserted }
        let id = store.createPlaylist(
            name,
            description: description,
            songs: unique,
            folderId: nil,
            transferID: nil
        )
        refresh()
        return id
    }

    func add(_ song: Song, to playlistId: String) {
        _ = store.addToPlaylist(playlistId, song)
        refresh()
    }

    func add(_ songs: [Song], to playlistId: String) {
        guard !songs.isEmpty else { return }
        _ = store.addToPlaylist(playlistId, songs: songs)
        refresh()
    }

    func remove(_ song: Song, from playlistId: String) {
        store.removeFromPlaylist(playlistId, videoId: song.videoId)
        refresh()
    }

    func remove(_ videoIds: Set<String>, from playlistId: String) {
        guard !videoIds.isEmpty else { return }
        store.removeFromPlaylist(playlistId, videoIds: videoIds)
        refresh()
    }

    var allSongs: [Song] { allLibrarySongs }

    @discardableResult
    func createPlaylist(name: String, description: String? = nil, songs: [Song] = []) -> String {
        createPlaylist(name, description: description, songs: songs)
    }

    func renamePlaylist(_ id: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.renamePlaylist(id, to: trimmed)
        refresh()
    }

    func renamePlaylist(_ playlist: LocalPlaylist, to newName: String) {
        renamePlaylist(playlist.id, to: newName)
    }

    func deletePlaylist(_ playlist: LocalPlaylist) {
        deletePlaylist(playlist.id)
    }

    func clearSearches() {
        store.clearSearches()
        refresh()
    }

    func removeDownloads(forPlaylist playlistId: String, excluding currentVideoId: String? = nil) {
        guard let playlist = playlists.first(where: { $0.id == playlistId }) else { return }
        let otherIds = Set(
            playlists
                .filter { $0.id != playlistId }
                .flatMap { $0.songs.map(\.videoId) }
        )
        let removable = playlist.songs
            .map(\.videoId)
            .filter { downloadedIds.contains($0) && !otherIds.contains($0) && $0 != currentVideoId }
        for id in removable { removeDownload(id) }
    }

    func downloadAll(_ songs: [Song]) {
        for song in songs where !song.isLocalTrack && !isDownloaded(song) {
            download(song)
        }
    }

    func add(_ songs: [Song], to playlist: LocalPlaylist) {
        add(songs, to: playlist.id)
    }

    func remove(_ videoIds: Set<String>, from playlist: LocalPlaylist) {
        remove(videoIds, from: playlist.id)
    }

    func deletePlaylist(_ id: String) {
        store.deletePlaylist(id)
        refresh()
    }

    func recordSearch(_ query: String) {
        store.recordSearch(query)
        refresh()
    }

    func download(_ song: Song) {
        guard !song.isLocalTrack, !isDownloaded(song) else { return }
        downloading[song.videoId] = 0
        Task { await downloadManager.enqueue(song) }
    }

    func removeDownload(_ videoId: String) {
        store.removeDownload(videoId)
        downloading.removeValue(forKey: videoId)
        refresh()
        Task { await downloadManager.cancelAndRemove([videoId]) }
    }

    func removeDownload(_ song: Song) {
        removeDownload(song.videoId)
    }

    func isDownloaded(_ song: Song) -> Bool {
        downloadedIds.contains(song.videoId)
    }

    func offlineURL(for videoId: String) -> URL? {
        guard let entry = offlineFilesById[videoId] else { return nil }
        guard FileManager.default.fileExists(atPath: entry.url.path) else { return nil }
        return entry.url
    }

    func offlineURL(for song: Song) -> URL? {
        offlineURL(for: song.videoId)
    }

    func recordPlay(_ song: Song, durationListenedMs: Int64? = nil, completed: Bool? = nil) {
        let shouldRecord = UserDefaults.standard.object(forKey: "privacy.recordHistory") as? Bool ?? true
        guard shouldRecord else { return }
        store.recordPlay(song, durationListenedMs: durationListenedMs, completed: completed)
        refresh()
    }

    func recordSkip(_ song: Song, at positionMs: Int64) {
        let shouldRecord = UserDefaults.standard.object(forKey: "privacy.recordHistory") as? Bool ?? true
        guard shouldRecord else { return }
        store.recordSkip(song, at: positionMs)
        refresh()
    }

    func lyricOffset(for videoId: String) -> Int64 {
        store.lyricOffset(for: videoId)
    }

    func setLyricOffset(_ offsetMs: Int64, for videoId: String) {
        store.setLyricOffset(offsetMs, for: videoId)
    }

    func currentSyncDocument() -> LibraryDocument {
        let snap = store.snapshot(recentLimit: 50)
        return LibraryDocument(snapshot: snap)
    }

    func applyCloudPlaylist(_ playlist: LocalPlaylist) {
        if store.upsertCloudPlaylist(playlist) {
            refresh()
        }
    }

    func applyCloudPlaylistDeletion(_ id: String) {
        guard store.snapshot().playlists.contains(where: { $0.id == id }) else { return }
        store.deletePlaylist(id)
        refresh()
    }

    func applyMergedLibraryDocument(_ merged: LibraryDocument) {
        let songsById = Dictionary(merged.songs.map { ($0.videoId, $0) }, uniquingKeysWith: { first, _ in first })
        let existingPlaylists = store.snapshot().playlists
        let existingById = Dictionary(existingPlaylists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for videoId in merged.likedIds {
            if let song = songsById[videoId], !store.isLiked(videoId) {
                store.setLiked(true, song: song)
            }
        }

        for remotePlaylist in merged.playlists {
            let resolvedSongs = remotePlaylist.songIds.compactMap { songsById[$0] }
            if let existing = existingById[remotePlaylist.id] {
                if existing.name != remotePlaylist.name && !remotePlaylist.name.isEmpty {
                    store.renamePlaylist(existing.id, to: remotePlaylist.name)
                }
                if existing.description != remotePlaylist.description {
                    store.setPlaylistDescription(existing.id, description: remotePlaylist.description)
                }
                if existing.songs.map(\.videoId) != resolvedSongs.map(\.videoId) {
                    store.setPlaylistSongs(existing.id, resolvedSongs, at: remotePlaylist.updatedAt)
                }
            } else {
                _ = store.createPlaylist(
                    remotePlaylist.name,
                    description: remotePlaylist.description,
                    songs: resolvedSongs,
                    folderId: remotePlaylist.folderId,
                    transferID: remotePlaylist.transferID,
                    at: remotePlaylist.createdAt
                )
            }
        }

        store.flushSync()
        refresh()
    }

    private func scheduleDerivedRefresh(after delay: Duration) {
        derivedRefreshTask?.cancel()
        derivedRefreshTask = Task { [weak self, store] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self else { return }
            let currentRecommended = self.recommendedSongs
            let derived = await Task.detached(priority: .userInitiated) {
                let mixes = RecommendationEngine.generateMixes(from: store)
                let filteredRecommended = RecommendationEngine.filterNewRecommendations(currentRecommended, excluding: store)
                return (mixes: mixes, recommended: filteredRecommended)
            }.value
            guard !Task.isCancelled else { return }
            if self.intelligentMixes != derived.mixes {
                self.intelligentMixes = derived.mixes
            }
            if self.recommendedSongs != derived.recommended {
                self.recommendedSongs = derived.recommended
            }
            self.derivedRefreshTask = nil
        }
    }
}
