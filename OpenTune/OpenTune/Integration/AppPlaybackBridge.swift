import AppIntents
import Combine
import Foundation
import OpenTuneCore
import SwiftUI
import UIKit
import WidgetKit

extension Notification.Name {
    static let openTuneShowNowPlaying = Notification.Name("com.opentune.ios.showNowPlaying")
    static let openTuneShowLyrics = Notification.Name("com.opentune.ios.showLyrics")
    static let openTuneShowQueue = Notification.Name("com.opentune.ios.showQueue")
    static let openTuneFocusSearch = Notification.Name("com.opentune.ios.focusSearch")
    static let openTuneResetSearch = Notification.Name("com.opentune.ios.resetSearch")
    static let openTuneResetTabNavigation = Notification.Name("com.opentune.ios.resetTabNavigation")
    static let openTuneOpenPlaylist = Notification.Name("com.opentune.ios.openPlaylist")
    static let openTuneOpenTransfer = Notification.Name("com.opentune.ios.openTransfer")
    static let openTuneOpenOnboarding = Notification.Name("com.opentune.ios.openOnboarding")
    static let openTuneShowRecommendationPicker = Notification.Name("com.opentune.ios.showRecommendationPicker")
}

@MainActor
final class AppPlaybackBridge: PlaybackControlling {
    static let shared = AppPlaybackBridge()

    private(set) weak var player: Player?
    private(set) weak var library: Library?
    private var cancellables: Set<AnyCancellable> = []
    private var queuePresentationPending = false
    private var queueRequestSequence = 0

    private init() {}

    func register(player: Player, library: Library) {
        self.player = player
        self.library = library
        WSEEngineCoordinator.shared.attachPlayback(player: player, library: library)
        PlaybackControlRegistry.controller = self
        ListenifyWidgetActionRegistry.handler = self

        cancellables.removeAll()
        library.$playlists
            .map { $0.map { "\($0.id)|\($0.name)" } }
            .removeDuplicates()
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { _ in
                OpenTuneShortcuts.updateAppShortcutParameters()
            }
            .store(in: &cancellables)
    }

    private var lastWidgetSignature = ""
    private var widgetArtworkInFlight = Set<String>()
    private var widgetAccentInFlight = Set<String>()

    func syncWidgetSnapshot() {
        guard let player, let library else { return }
        let radio = RadioPlaybackManager.shared
        let stats = library.listeningStats

        func widgetSong(_ song: Song) -> ListenifyWidgetSong {
            let file = ListenifyWidgetArtwork.fileName(for: song.videoId)
            let hasArt = LiveActivityAppGroup.fileURL(named: file) != nil
            return ListenifyWidgetSong(
                videoId: song.videoId, title: song.title, artist: song.artist,
                albumName: song.albumName,
                artworkFile: hasArt ? file : nil, isExplicit: song.isExplicit ?? false,
                playCount: library.playCount(for: song.videoId),
                accentHex: widgetAccentHex(for: song)
            )
        }

        let nextIndex = player.index + 1
        let upNext = nextIndex < player.queue.count ? Array(player.queue[nextIndex...].prefix(4)) : []
        let mostPlayed = library.allLibrarySongs
            .filter { library.playCount(for: $0.videoId) > 0 }
            .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
            .prefix(6)

        let songsForArtwork = ([player.current].compactMap { $0 } + upNext + Array(library.recent.prefix(5))
            + mostPlayed + Array(library.liked.prefix(4)))
        fetchWidgetArtwork(for: songsForArtwork)

        let today = stats.dailyBuckets.last(where: { Calendar.current.isDateInToday($0.startDate) })
        let snapshot = ListenifyWidgetSnapshot(
            nowPlaying: radio.isActive ? nil : player.current.map(widgetSong),
            isPlaying: radio.isActive ? true : player.isPlaying,
            positionSeconds: player.position,
            durationSeconds: player.duration,
            positionUpdatedAt: Date(),
            radioName: radio.isActive ? radio.station?.name : nil,
            shuffled: player.shuffled,
            repeatMode: player.repeatMode.rawValue,
            likedCurrent: player.current.map { library.isLiked($0) } ?? false,
            djActive: DJSession.shared.isActive,
            sleepAt: player.sleepAt,
            upNext: upNext.map(widgetSong),
            recent: library.recent.prefix(6).map(widgetSong),
            topSongs: mostPlayed.map(widgetSong),
            favorites: library.liked.prefix(4).map(widgetSong),
            topArtistName: stats.topArtists.first?.name,
            topArtistPlays: stats.topArtists.first?.playCount ?? 0,
            todayMinutes: Int((today?.totalDurationMs ?? 0) / 60_000),
            todayPlays: today?.playCount ?? 0,
            streakDays: stats.currentStreakDays,
            longestStreakDays: stats.longestStreakDays,
            totalHours: Int(stats.totalListeningTimeMs / 3_600_000),
            likedCount: library.liked.count,
            downloadedCount: library.downloads.count,
            downloadedMB: Int(library.downloadedBytes / 1_000_000),
            songCount: library.allLibrarySongs.count,
            playlistCount: library.playlists.count,
            updatedAt: Date()
        )

        var signatureParts = [
            snapshot.nowPlaying?.videoId ?? "-", snapshot.isPlaying ? "1" : "0", snapshot.radioName ?? "-",
            snapshot.upNext.map(\.videoId).joined(separator: ","),
            snapshot.recent.map { "\($0.videoId)\($0.artworkFile != nil ? "+" : "-")" }.joined(separator: ","),
            snapshot.topSongs.map { "\($0.videoId)\($0.artworkFile != nil ? "+" : "-")" }.joined(separator: ","),
            snapshot.favorites.map { "\($0.videoId)\($0.artworkFile != nil ? "+" : "-")" }.joined(separator: ","),
            snapshot.nowPlaying?.artworkFile ?? "-",
            snapshot.nowPlaying?.accentHex ?? "-",
            "\(snapshot.todayMinutes)|\(snapshot.todayPlays)|\(snapshot.streakDays)|\(snapshot.totalHours)",
            "\(snapshot.likedCount)|\(snapshot.downloadedCount)|\(snapshot.downloadedMB)|\(snapshot.songCount)|\(snapshot.playlistCount)",
            snapshot.topArtistName ?? "-", "\(snapshot.topArtistPlays)", snapshot.djActive ? "1" : "0",
            "\(snapshot.shuffled ? 1 : 0)\(snapshot.likedCurrent ? 1 : 0)\(snapshot.repeatMode)\(snapshot.longestStreakDays)",
        ]
        signatureParts.append("\(Int(snapshot.durationSeconds))")
        let signature = signatureParts.joined(separator: "|")
        guard signature != lastWidgetSignature else { return }
        lastWidgetSignature = signature

        if let data = try? JSONEncoder().encode(snapshot) {
            SCControlStateManager.shared.groupDefaults?.set(data, forKey: ListenifyWidgetSnapshot.storageKey)
        }
        for kind in ListenifyWidgetKind.all {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    /// The Now Playing widget takes its tint from the cover. The colour comes
    /// from the same extractor the player backdrop uses, so the app accent is
    /// untouched: the person's chosen accent stays exactly as it is.
    private func widgetAccentHex(for song: Song) -> String? {
        guard let thumb = song.thumbnailUrl, let url = Optional(thumb).artworkAt(Art.row) else { return nil }
        if let color = ArtworkColorExtractor.shared.cachedColor(for: url.absoluteString + "|player-surface") {
            return Self.widgetHex(color)
        }
        resolveWidgetAccent(for: song)
        return nil
    }

    private func resolveWidgetAccent(for song: Song) {
        guard let thumb = song.thumbnailUrl, !widgetAccentInFlight.contains(song.videoId) else { return }
        widgetAccentInFlight.insert(song.videoId)
        Task { [weak self] in
            let color = await ArtworkColorExtractor.shared.surfaceColor(forArtwork: thumb)
            self?.widgetAccentInFlight.remove(song.videoId)
            guard color != nil else { return }
            self?.syncWidgetSnapshot()
        }
    }

    private nonisolated static func widgetHex(_ color: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    private func fetchWidgetArtwork(for songs: [Song]) {
        guard let dir = LiveActivityAppGroup.filesURL else { return }
        var seen = Set<String>()
        for song in songs where seen.insert(song.videoId).inserted {
            let fileName = ListenifyWidgetArtwork.fileName(for: song.videoId)
            guard LiveActivityAppGroup.fileURL(named: fileName) == nil,
                  !widgetArtworkInFlight.contains(song.videoId) else { continue }
            widgetArtworkInFlight.insert(song.videoId)
            let urlString = song.thumbnailUrl
            Task { [weak self] in
                defer { self?.widgetArtworkInFlight.remove(song.videoId) }
                guard let urlString,
                      let url = URL(string: urlString),
                      let image = await ArtworkCache.shared.image(for: url, maxPixelSize: 240, priority: .backgroundRefresh),
                      let png = image.pngData() else { return }
                try? png.write(to: dir.appendingPathComponent(fileName), options: .atomic)
                self?.syncWidgetSnapshot()
            }
        }
    }

    func togglePlayback() -> Bool {
        let radio = RadioPlaybackManager.shared
        if radio.isActive {
            radio.toggle()
            return true
        }
        guard let player, player.current != nil else { return false }
        player.toggle()
        return true
    }

    func pausePlayback() -> Bool {
        let radio = RadioPlaybackManager.shared
        if radio.isActive {
            radio.pause()
            return true
        }
        guard let player, player.current != nil else { return false }
        player.pause()
        return true
    }

    func resumePlayback() -> Bool {
        let radio = RadioPlaybackManager.shared
        if radio.isActive {
            radio.resume()
            return true
        }
        guard let player, player.current != nil else { return false }
        if !player.isPlaying {
            player.toggle()
        }
        return true
    }

    func nextTrack() -> Bool {
        guard let player, player.current != nil else { return false }
        player.next()
        return true
    }

    func previousTrack() -> Bool {
        guard let player, player.current != nil else { return false }
        player.previous()
        return true
    }

    func playFavorites() -> Bool {
        guard let player, let library, !library.liked.isEmpty else { return false }
        player.play(library.liked, source: .named(String(localized: "Liked Songs"), icon: "heart.fill"))
        return true
    }

    func startShuffle() -> Bool {
        guard let player, let library else { return false }
        if !player.queue.isEmpty {
            if !player.shuffled {
                player.toggleShuffle()
            }
            if !player.isPlaying {
                player.toggle()
            }
            return true
        }
        let pool = library.allLibrarySongs.isEmpty ? library.liked : library.allLibrarySongs
        guard !pool.isEmpty else { return false }
        player.play(pool, source: .named(String(localized: "Your Library"), icon: "books.vertical.fill"))
        player.selectShuffleMode(player.shuffleMode, enable: true)
        return true
    }

    func playPlaylist(id: String, shuffle: Bool = false) -> Bool {
        guard let player, let playlist = library?.playlist(id), !playlist.songs.isEmpty else { return false }
        if shuffle {
            player.play(playlist.songs, source: .route(title: playlist.name, icon: "music.note.list", route: .playlist(id: playlist.id)))
            player.selectShuffleMode(player.shuffleMode, enable: true)
        } else {
            player.play(playlist.songs, source: .route(title: playlist.name, icon: "music.note.list", route: .playlist(id: playlist.id)))
        }
        return true
    }

    func playMix(id: String) -> Bool {
        guard let player, let mix = library?.intelligentMixes.first(where: { $0.id == id }), !mix.songs.isEmpty else {
            return false
        }
        player.play(mix.songs, source: .named(mix.title))
        return true
    }

    func playSong(videoId: String, fallbackTitle: String? = nil, fallbackArtist: String? = nil) -> Bool {
        guard let player else { return false }
        if player.current?.videoId == videoId {
            if !player.isPlaying { player.toggle() }
            return true
        }
        if let song = findSong(videoId: videoId) {
            player.play([song], source: .named(String(localized: "Shortcuts"), icon: "square.2.layers.3d"))
            return true
        }
        if let fallbackTitle, let fallbackArtist, !videoId.isEmpty {
            player.play([Song(videoId: videoId, title: fallbackTitle, artist: fallbackArtist)], source: .named(String(localized: "Shortcuts"), icon: "square.2.layers.3d"))
            return true
        }
        return false
    }

    func startRadioFromCurrent() async -> Bool {
        guard let player, let seed = player.current else { return false }
        guard let more = try? await MusicRepository.radio(after: seed) else { return false }
        guard player.current?.videoId == seed.videoId else { return false }
        let fresh = more.filter { $0.videoId != seed.videoId }
        guard !fresh.isEmpty else { return false }
        guard player.replaceUpcomingWithRadio(fresh) > 0 else { return false }
        if !player.isPlaying { player.toggle() }
        return true
    }

    func setSleepTimer(minutes: Int) -> Bool {
        guard let player else { return false }
        player.sleep(inMinutes: minutes > 0 ? minutes : nil)
        return true
    }

    var knownSongs: [Song] {
        guard let library else { return [] }
        var seen = Set<String>()
        var result: [Song] = []
        let sources: [[Song]] = [library.allLibrarySongs, library.recent]
            + library.intelligentMixes.map(\.songs)
            + library.automaticCollections.map(\.songs)
        for songs in sources {
            for song in songs where seen.insert(song.videoId).inserted {
                result.append(song)
            }
        }
        return result
    }

    func findSong(videoId: String) -> Song? {
        knownSongs.first { $0.videoId == videoId }
    }

    func openNowPlaying() {
        NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
    }

    func openLyrics() {
        NotificationCenter.default.post(name: .openTuneShowLyrics, object: nil)
    }

    func openQueue() {
        queuePresentationPending = true
        queueRequestSequence += 1
        let sequence = queueRequestSequence
        openNowPlaying()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard sequence == queueRequestSequence, queuePresentationPending else { return }
            NotificationCenter.default.post(name: .openTuneShowQueue, object: nil)
        }
    }

    func consumeQueuePresentationRequest() -> Bool {
        guard queuePresentationPending else { return false }
        queuePresentationPending = false
        queueRequestSequence += 1
        return true
    }

    func openSearch(query: String?) {
        var info: [String: Any] = [:]
        if let query, !query.isEmpty { info["query"] = query }
        NotificationCenter.default.post(name: .openTuneFocusSearch, object: nil, userInfo: info.isEmpty ? nil : info)
    }

    func openPlaylist(id: String) {
        NotificationCenter.default.post(name: .openTuneOpenPlaylist, object: nil, userInfo: ["playlistId": id])
    }

    @discardableResult
    func handle(url: URL) -> Bool {
        guard let link = OpenTuneDeepLink(url: url) else { return false }
        switch link {
        case .nowPlaying:
            openNowPlaying()
        case .lyrics:
            openLyrics()
        case .library:
            break
        case .search(let query):
            openSearch(query: query)
        case .playlist(let id):
            if playPlaylist(id: id) {
                openNowPlaying()
            } else {
                openPlaylist(id: id)
            }
        case .mix(let id):
            if playMix(id: id) { openNowPlaying() }
        case .play(let videoId, let title, let artist):
            if playSong(videoId: videoId, fallbackTitle: title, fallbackArtist: artist) { openNowPlaying() }
        case .statistics:
            openLibraryTab("Statistics")
        case .dj:
            openDJ()
        case .downloads:
            openLibraryTab("Downloads")
        case .queue:
            openQueue()
        case .liked:
            openLikedSongs()
        case .recents:
            openLibraryTab("Recents")
        case .transfer(let destination):
            NotificationCenter.default.post(
                name: .openTuneOpenTransfer, object: nil, userInfo: ["destination": destination.rawValue]
            )
        }
        return true
    }

    private func openLibraryTab(_ tab: String) {
        UserDefaults.standard.set(tab, forKey: "library.tab")
        PlayerTransitionCoordinator.shared.close()
        SiriNavigator.shared.open(tab: .library, [])
    }

    private func openLikedSongs() {
        PlayerTransitionCoordinator.shared.close()
        SiriNavigator.shared.open(tab: .library, [.library(.likedSongs)])
    }

    private func openDJ() {
        PlayerTransitionCoordinator.shared.close()
        SiriNavigator.shared.present(.dj)
    }
}

extension AppPlaybackBridge: ListenifyWidgetActionHandling {
    func performWidgetAction(_ action: ListenifyWidgetAction, djMode: SCDJMode) async -> Bool {
        switch action {
        case .playPause:
            return togglePlayback()
        case .resumePlayback:
            return resumePlayback()
        case .nextSong:
            return nextTrack()
        case .previousSong:
            return previousTrack()
        case .seekForward15:
            guard let player, player.current != nil else { return false }
            player.seek(to: player.position + 15)
            return true
        case .seekBackward15:
            guard let player, player.current != nil else { return false }
            player.seek(to: max(0, player.position - 15))
            return true
        case .toggleShuffle:
            guard let player, player.current != nil else { return false }
            player.toggleShuffle()
            return true
        case .toggleRepeat:
            guard let player, player.current != nil else { return false }
            player.repeatMode = player.repeatMode.next
            return true
        case .shuffleLibrary:
            return startShuffle()
        case .playFavorites:
            return playFavorites()
        case .playRecentlyPlayed:
            guard let player, let library, !library.recent.isEmpty else { return false }
            player.play(library.recent, source: .named(String(localized: "Recently Played"), icon: "clock.arrow.circlepath"))
            return true
        case .playDownloads:
            guard let player, let library, !library.downloads.isEmpty else { return false }
            player.play(library.downloads.map(\.song), source: .named(String(localized: "Downloads"), icon: "arrow.down.circle.fill"))
            return true
        case .playMostPlayed:
            guard let player, let library else { return false }
            let songs = library.allLibrarySongs
                .filter { library.playCount(for: $0.videoId) > 0 }
                .sorted { library.playCount(for: $0.videoId) > library.playCount(for: $1.videoId) }
            guard !songs.isEmpty else { return false }
            player.play(Array(songs.prefix(200)), source: .named(String(localized: "Most Played"), icon: "chart.bar.fill"))
            return true
        case .playImported:
            guard let player, let library, !library.importedTracks.isEmpty else { return false }
            player.play(library.importedTracks, source: .named(String(localized: "Imported"), icon: "square.and.arrow.down.fill"))
            return true
        case .startDJ:
            DJSession.shared.start(mode: djMode.djListeningMode)
            return true
        case .stopDJ:
            DJSession.shared.stop()
            return true
        case .surpriseMe:
            DJSession.shared.start(mode: djMode == .forYou ? .surprise : djMode.djListeningMode)
            return true
        case .likeCurrentSong:
            guard let player, let library, let song = player.current else { return false }
            library.toggleLike(song)
            return true
        case .startRadioFromCurrent:
            return await startRadioFromCurrent()
        case .sleepTimer15:
            return setSleepTimer(minutes: 15)
        case .sleepTimer30:
            return setSleepTimer(minutes: 30)
        case .sleepTimer60:
            return setSleepTimer(minutes: 60)
        case .openNowPlaying:
            openNowPlaying()
            return true
        case .openSearch:
            openSearch(query: nil)
            return true
        case .openLibrary:
            PlayerTransitionCoordinator.shared.close()
            SiriNavigator.shared.open(tab: .library, [])
            return true
        case .openStatistics:
            openLibraryTab("Statistics")
            return true
        case .openQueue:
            openQueue()
            return true
        case .openLiked:
            openLikedSongs()
            return true
        }
    }
}

private extension SCDJMode {
    var djListeningMode: DJListeningMode {
        switch self {
        case .forYou: return .forYou
        case .discover: return .discover
        case .favorites: return .favorites
        case .rediscover: return .rediscover
        case .mix: return .mix
        case .mood: return .mood
        case .similar: return .similar
        case .energy: return .energy
        case .chill: return .chill
        case .focus: return .focus
        case .throwback: return .throwback
        case .surprise: return .surprise
        }
    }
}
