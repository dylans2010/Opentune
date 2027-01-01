import Foundation
import WatchFaceKitCore
import Combine
import OpenTuneCore
import UIKit

/// Connects WatchFaceKit to the existing Listenify app on iPhone:
/// playback, library, search, listening statistics, feature flags, cache
/// manager, account backup and deep links. Everything here delegates to the
/// existing services; WatchFaceKit adds no second library, player or cache.
@MainActor
public final class WFKAppIntegration {
    public static let shared = WFKAppIntegration()

    /// Server-controlled feature flag, read live from the existing registry.
    public static let availability = WFKFeatureAvailability(provider: {
        FeatureFlags.isEnabled(FeatureFlags.createWatchFace)
    })

    private weak var library: Library?
    private weak var player: Player?
    private var started = false
    private var cancellables = Set<AnyCancellable>()
    private(set) var statisticsSnapshot: WFKStatisticsSnapshotData?
    private let lastStatisticsPushKey = "wfk.lastStatisticsPushAt"

    private init() {}

    /// Called once from `OpenTuneApp.init`. Cheap and idempotent.
    public static func bootstrap(library: Library, player: Player) {
        shared.start(library: library, player: player)
    }

    private func start(library: Library, player: Player) {
        self.library = library
        self.player = player
        guard !started else { return }
        started = true

        WFKWatchConnectivityAdapter.shared.start()
        GlobalCacheManager.shared.register(WFKFeatureCacheParticipant())

        let manager = WFKManager.shared
        manager.onDesignsChanged = { [weak self] in
            Task { @MainActor in await self?.stateDidChange(includeDesigns: false) }
        }
        manager.onConfigurationChanged = { [weak self] in
            Task { @MainActor in await self?.stateDidChange(includeDesigns: false) }
        }
        manager.onFeatureStateChanged = { [weak self] in
            Task { @MainActor in await self?.featureStateDidChange() }
        }
        WFKWatchConnectivityAdapter.shared.snapshotProvider = { [weak self] in
            self?.makeSnapshot() ?? WFKSharedSnapshot()
        }

        NotificationCenter.default.publisher(for: .featureFlagsDidChange)
            .sink { [weak self] _ in
                Task { @MainActor in
                    WFKManager.shared.refreshFeatureState()
                    await self?.featureStateDidChange()
                }
            }
            .store(in: &cancellables)

        ListeningStatisticsManager.shared.$revision
            .debounce(for: .seconds(8), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    await self.refreshStatisticsCache()
                    let last = UserDefaults.standard.object(forKey: self.lastStatisticsPushKey) as? Date ?? .distantPast
                    guard Date().timeIntervalSince(last) >= 300 else { return }
                    UserDefaults.standard.set(Date(), forKey: self.lastStatisticsPushKey)
                    await WFKWatchConnectivityAdapter.shared.pushStateToWatch(includeDesigns: false)
                }
            }
            .store(in: &cancellables)

        Task { @MainActor in
            await manager.start(availability: Self.availability)
            await WFKNativeTemplateManager.shared.start()
            await WFKNativeTemplateManager.shared.featureStateChanged()
            await self.refreshStatisticsCache()
            WFKWatchConnectivityAdapter.shared.refreshDeviceProfile()
            // If the watch is already reachable, deliver saved faces without
            // waiting for a hello message.
            await WFKWatchConnectivityAdapter.shared.pushStateToWatch(includeDesigns: true)
        }
    }

    // MARK: State propagation

    private func stateDidChange(includeDesigns: Bool) async {
        await refreshStatisticsCache()
        await WFKWatchConnectivityAdapter.shared.pushStateToWatch(includeDesigns: includeDesigns)
    }

    private func featureStateDidChange() async {
        await refreshStatisticsCache()
        await WFKNativeTemplateManager.shared.featureStateChanged()
        // Sends an explicit disabled state when the flag turns off, and the
        // full state when it turns on.
        await WFKWatchConnectivityAdapter.shared.pushStateToWatch(includeDesigns: true)
    }

    // MARK: Snapshots

    /// Snapshot for the Full Preview screen's real-data mode.
    public func previewSnapshot() -> WFKSharedSnapshot {
        makeSnapshot()
    }

    private func makeSnapshot() -> WFKSharedSnapshot {
        let manager = WFKManager.shared
        let active = manager.designs.first(where: { $0.isFavorite }) ?? manager.designs.first
        return WFKSharedSnapshot(
            featureEnabled: manager.featureEnabled,
            privacy: manager.configuration.preferences.complicationPrivacy,
            playback: playbackSnapshot(),
            library: librarySnapshot(),
            statistics: statisticsSnapshot,
            device: nil,
            activeFaceID: active?.id,
            activeFaceName: active?.name,
            favoriteTemplateIDs: manager.configuration.favoriteTemplateIDs
        )
    }

    private func playbackSnapshot() -> WFKPlaybackSnapshotData? {
        guard let player, let song = player.current else { return nil }
        return WFKPlaybackDataProvider.snapshot(
            title: song.title,
            artist: song.artist,
            album: song.albumName,
            artworkID: song.thumbnailUrl,
            isPlaying: player.isPlaying,
            position: player.position,
            duration: player.duration,
            isAvailableOffline: library?.offline(song.videoId) != nil
        )
    }

    private func librarySnapshot() -> WFKLibrarySnapshotData {
        let library = self.library
        return WFKLibraryDataProvider.snapshot(
            songCount: library?.allLibrarySongs.count ?? 0,
            playlistCount: library?.playlists.count ?? 0,
            favoriteCount: library?.liked.count ?? 0,
            downloadedCount: library?.downloads.count ?? 0,
            recentlyPlayedTitle: library?.recent.first?.title,
            recentlyAddedTitle: library?.savedSongs.first?.title,
            favoritePlaylistName: library?.playlists.first?.name,
            lastSyncAt: nil
        )
    }

    /// Reads the existing Rewind statistics store. Only aggregate numbers and
    /// top names are copied; no listening history leaves the device.
    public func refreshStatisticsCache() async {
        let store = ListeningStatisticsStore.shared
        let headline = await store.headline()
        let allTime = try? await store.summary(for: .allTime, limit: 1)
        statisticsSnapshot = WFKStatisticsDataProvider.snapshot(
            listenedMinutes: Int(headline.totals.listenedMs / 60_000),
            songsPlayed: headline.totals.plays,
            currentStreakDays: headline.currentStreak,
            topArtist: allTime?.topArtists.first?.name,
            topSongTitle: allTime?.topSongs.first?.name,
            topSongArtist: allTime?.topSongs.first?.subtitle,
            listenedTodayMinutes: Int(headline.today.listenedMs / 60_000),
            playsToday: headline.today.plays,
            dailyMinutes: [],
            updatedAt: Date()
        )
    }

    // MARK: Recommendations

    /// Builds recommendation input from existing library, play counts, saved
    /// faces and statistics. Nothing is fetched from the network.
    public func recommendationInput(personalized: Bool = true) -> WFKRecommendationInput {
        let manager = WFKManager.shared
        let device = WFKDeviceManager.shared.connectedWatch
        guard personalized, manager.configuration.preferences.personalizedRecommendations else {
            return WFKRecommendationInput(device: device)
        }
        let library = self.library
        let liked = library?.liked ?? []
        let recent = library?.recent ?? []
        let playCounts = library?.playCounts ?? [:]
        let all = library?.allLibrarySongs ?? []
        var songsByID: [String: Song] = [:]
        for song in all + liked + recent + (library?.downloads.map(\.song) ?? []) {
            songsByID[song.videoId] = song
        }
        var artistScore: [String: Int] = [:]
        var artistArtwork: [String: String] = [:]
        func addArtist(_ song: Song, _ points: Int) {
            let name = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            artistScore[name, default: 0] += points
            if artistArtwork[name] == nil { artistArtwork[name] = song.thumbnailUrl }
        }
        for (id, count) in playCounts {
            if let song = songsByID[id] { addArtist(song, count) }
        }
        for song in liked { addArtist(song, 2) }
        for song in recent { addArtist(song, 1) }
        let artists = artistScore
            .map { WFKRecommendationArtist(name: $0.key, artworkID: artistArtwork[$0.key], score: $0.value) }
            .sorted { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.name < rhs.name }
            .prefix(8)

        var albumScore: [String: Int] = [:]
        var albumArtist: [String: String] = [:]
        var albumArtwork: [String: String] = [:]
        for song in liked + recent {
            guard let album = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty else { continue }
            albumScore[album, default: 0] += 1
            albumArtist[album] = song.artist
            if albumArtwork[album] == nil { albumArtwork[album] = song.thumbnailUrl }
        }
        let albums = albumScore
            .map { WFKRecommendationAlbum(name: $0.key, artist: albumArtist[$0.key] ?? "", artworkID: albumArtwork[$0.key], score: $0.value) }
            .sorted { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.name < rhs.name }
            .prefix(8)

        let playlists = (library?.playlists ?? []).prefix(8).map {
            WFKRecommendationPlaylist(id: $0.id, name: $0.name, score: $0.songs.count + 1)
        }
        let savedFaces = manager.designs.map { design in
            WFKSavedFaceSummary(
                templateID: design.templateID,
                artworkID: design.style.artwork.reference?.id,
                templateCategory: manager.template(id: design.templateID)?.category
            )
        }
        let preferred = (manager.designs.first(where: { $0.isFavorite }) ?? manager.designs.first)?.style
        return WFKRecommendationInput(
            favoriteArtists: Array(artists),
            frequentAlbums: Array(albums),
            favoritePlaylists: Array(playlists),
            preferredPalette: preferred?.palette,
            preferredTypography: preferred?.typography,
            savedFaces: savedFaces,
            listenedMinutes: statisticsSnapshot?.listenedMinutes ?? 0,
            listeningTopHour: nil,
            prefersReducedArtwork: manager.configuration.preferences.reducePreviewAnimations,
            musicPreferences: [],
            device: device
        )
    }

    // MARK: Artwork resolution

    public var librarySongs: [Song] {
        guard let library else { return [] }
        var seen = Set<String>()
        var result: [Song] = []
        for song in library.liked + library.recent + library.allLibrarySongs + library.downloads.map(\.song) {
            if seen.insert(song.videoId).inserted { result.append(song) }
        }
        return result
    }

    public var playlists: [LocalPlaylist] {
        library?.playlists ?? []
    }

    /// Uses the existing SearchKit for song search. No separate catalog.
    public func searchSongs(matching query: String, limit: Int = 20) async -> [Song] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return await SearchKit.shared.songs(matching: trimmed, limit: limit)
    }

    public func candidate(for song: Song, source: WFKArtworkSource, title: String? = nil, subtitle: String? = nil, referenceID: String? = nil) -> WFKArtworkCandidate {
        let url = song.thumbnailUrl.flatMap { URL(string: $0) }
        let reference = WFKArtworkReference(
            id: referenceID ?? song.videoId,
            title: title ?? song.title,
            subtitle: subtitle ?? song.artist,
            remoteURLString: song.thumbnailUrl,
            rights: .thirdPartyArtwork
        )
        return WFKArtworkCandidate(source: source, reference: reference, remoteURL: url, imageData: nil, palette: nil, displayTitle: title ?? song.title)
    }

    public func candidateForCustomImage(_ data: Data) -> WFKArtworkCandidate {
        let assetID = "custom-\(UUID().uuidString.prefix(8))"
        return WFKArtworkCandidate(
            source: .customImage(assetID: assetID),
            reference: WFKArtworkReference(id: assetID, title: "Custom Image", rights: .userProvided),
            remoteURL: nil,
            imageData: data,
            palette: nil,
            displayTitle: "Custom Image"
        )
    }

    public func generatedPaletteCandidate(seed: String) -> WFKArtworkCandidate {
        WFKArtworkCandidate(
            source: .generatedPalette(seed: seed),
            reference: nil,
            remoteURL: nil,
            imageData: nil,
            palette: WFKColorPalette.seeded(seed),
            displayTitle: "Generated Palette"
        )
    }

    /// Resolves an automatic source (now playing, favorites, most played…) to
    /// concrete artwork. Returns nil when the library has nothing to offer.
    public func resolveCandidate(for source: WFKArtworkSource) -> WFKArtworkCandidate? {
        let library = self.library
        switch source {
        case .none, .customImage:
            return nil
        case .nowPlaying:
            guard let song = player?.current else { return nil }
            return candidate(for: song, source: .nowPlaying, title: song.title)
        case .selectedSong(let id):
            guard let song = librarySongs.first(where: { $0.videoId == id }) else { return nil }
            return candidate(for: song, source: .selectedSong(id: id), title: song.title)
        case .album(let id, let name, let artist):
            let pool = librarySongs
            guard let song = pool.first(where: { !id.isEmpty && $0.albumId == id })
                ?? pool.first(where: { name != nil && $0.albumName == name }) else { return nil }
            return candidate(
                for: song,
                source: .album(id: id, name: name ?? song.albumName, artist: artist ?? song.artist),
                title: name ?? song.albumName ?? song.title,
                subtitle: artist ?? song.artist,
                referenceID: id.isEmpty ? (song.albumId ?? "album-\(song.albumName ?? song.videoId)") : id
            )
        case .artist(let id, let name):
            let pool = librarySongs
            guard let song = pool.first(where: { !id.isEmpty && $0.artistId == id })
                ?? pool.first(where: { name != nil && $0.artist == name }) else { return nil }
            return candidate(
                for: song,
                source: .artist(id: id, name: name ?? song.artist),
                title: name ?? song.artist,
                subtitle: "Artist",
                referenceID: id.isEmpty ? (song.artistId ?? "artist-\(song.artist)") : id
            )
        case .playlist(let id):
            guard let playlist = library?.playlists.first(where: { $0.id == id }), let song = playlist.songs.first else { return nil }
            return candidate(for: song, source: .playlist(id: id), title: playlist.name, subtitle: "Playlist", referenceID: "playlist-\(id)")
        case .favoriteSongs:
            guard let song = library?.liked.first else { return nil }
            return candidate(for: song, source: .favoriteSongs, title: "Favorite Songs", subtitle: song.title)
        case .recentlyPlayed:
            guard let song = library?.recent.first else { return nil }
            return candidate(for: song, source: .recentlyPlayed, title: "Recently Played", subtitle: song.title)
        case .mostPlayed:
            guard let song = topPlayedSong() else { return nil }
            return candidate(for: song, source: .mostPlayed, title: "Most Played", subtitle: song.title)
        case .downloadedMusic:
            guard let song = library?.downloads.first?.song else { return nil }
            return candidate(for: song, source: .downloadedMusic, title: "Downloaded Music", subtitle: song.title)
        case .rewind:
            guard let song = topPlayedSong() ?? library?.recent.first else { return nil }
            return candidate(for: song, source: .rewind, title: "Listening Rewind", subtitle: song.title)
        case .generatedPalette(let seed):
            return generatedPaletteCandidate(seed: seed.isEmpty ? "listenify" : seed)
        }
    }

    private func topPlayedSong() -> Song? {
        guard let library else { return nil }
        let counts = library.playCounts
        let pool = librarySongs
        return pool.max { lhs, rhs in
            let l = counts[lhs.videoId] ?? 0
            let r = counts[rhs.videoId] ?? 0
            return l < r
        }
    }

    // MARK: Entry and deep links

    /// Returns true when the URL targets Create Watch Face. The host app calls
    /// this before its own links so a feature flag off truly blocks entry.
    public static func handleDeepLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "listenify" || scheme == "opentune" else { return false }
        guard WFKFeatureAvailability.isWatchFaceDeepLink(url) else { return false }
        Task { @MainActor in
            let manager = WFKManager.shared
            await manager.start(availability: Self.availability)
            manager.refreshFeatureState()
            guard manager.featureEnabled else { return }
            SiriNavigator.shared.open(tab: .home, [.settings(.watchFace)])
        }
        return true
    }

    /// Handles a document opened in Listenify (for example from Files or Mail).
    public func handleIncomingFile(_ url: URL) {
        Task { @MainActor in
            let manager = WFKManager.shared
            await manager.start(availability: Self.availability)
            manager.refreshFeatureState()
            guard manager.featureEnabled else { return }
            if await WFKImportManager.shared.importFile(at: url) != nil {
                SiriNavigator.shared.open(tab: .home, [.settings(.watchFace)])
            }
        }
    }
}

/// Registers WatchFaceKit's bounded cache with the existing GlobalCacheManager
/// so Storage settings and memory warnings affect it too.
struct WFKFeatureCacheParticipant: FeatureCacheParticipant {
    let cacheID = "watchface"
    let cacheDisplayName = "Watch Faces"

    func cacheMetrics() async -> FeatureCacheMetrics {
        let storage = await WFKManager.shared.storage
        let cache = await WFKManager.shared.cache
        let disk = await storage.cacheUsage()
        let memory = await cache.metrics()
        return FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: disk,
            diskEntries: memory.entries,
            memoryEntries: memory.entries
        )
    }

    func purgeCacheMemory() async {
        let cache = await WFKManager.shared.cache
        await cache.purge()
    }

    func clearCache() async {
        _ = await WFKManager.shared.clearCaches()
    }

    func pruneCache() async {
        _ = await WFKManager.shared.clearCaches()
    }
}
