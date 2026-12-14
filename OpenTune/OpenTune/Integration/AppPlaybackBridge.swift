import AppIntents
import Combine
import Foundation
import OpenTuneCore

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
        PlaybackControlRegistry.controller = self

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

    func syncWidgetSnapshot() {}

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
        case .transfer(let destination):
            NotificationCenter.default.post(
                name: .openTuneOpenTransfer, object: nil, userInfo: ["destination": destination.rawValue]
            )
        }
        return true
    }
}
