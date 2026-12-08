import AVFoundation
import MediaPlayer
import OpenTuneCore
import SwiftUI

private struct RadioArtworkBox: @unchecked Sendable {
    let image: UIImage
}

private nonisolated func makeRadioNowPlayingArtwork(_ box: RadioArtworkBox) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: box.image.size) { @Sendable _ in box.image }
}

@MainActor
final class RadioPlaybackManager: ObservableObject {
    static let shared = RadioPlaybackManager()

    @Published private(set) var station: RadioStation?
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var favorites: [RadioStation] = []
    @Published private(set) var favoritesLoaded = false
    @Published private(set) var recentlyPlayed: [RadioRecentStation] = []

    private let favoritesStore = RadioFavoritesStore.shared
    private var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var artworkTask: Task<Void, Never>?
    private var interruptionTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?
    private var itemNotificationTokens: [NSObjectProtocol] = []

    var isActive: Bool { station != nil }

    var favoriteIds: Set<String> { Set(favorites.map(\.id)) }

    private init() {
        observeAudioSession()
    }

    func play(_ station: RadioStation) {
        let url = station.streamURL
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            errorMessage = "This station does not have a playable stream."
            return
        }
        teardownPlayer()

        self.station = station
        errorMessage = nil
        isBuffering = true
        isPlaying = false

        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 8
        let av = AVPlayer(playerItem: item)
        av.automaticallyWaitsToMinimizeStalling = true
        player = av

        observe(item: item, player: av)
        guard activateAudioSession() else {
            isBuffering = false
            errorMessage = "Audio output is unavailable right now. Try again."
            teardownPlayer()
            publishNowPlaying()
            return
        }
        av.play()
        publishNowPlaying()

        Task {
            await favoritesStore.recordPlayed(station)
            await refreshUserData()
        }
    }

    func resume() {
        guard let station, let player else { return }
        if player.currentItem?.status == .failed {
            play(station)
            return
        }
        guard activateAudioSession() else {
            errorMessage = "Audio output is unavailable right now. Try again."
            isBuffering = false
            publishNowPlaying()
            return
        }
        errorMessage = nil
        isBuffering = player.timeControlStatus != .playing
        player.play()
        publishNowPlaying()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        publishNowPlaying()
    }

    func toggle() {
        if isPlaying || isBuffering || player?.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            pause()
        } else {
            resume()
        }
    }

    func stop() {
        guard isActive || player != nil else { return }
        teardownPlayer()
        station = nil
        errorMessage = nil
        isPlaying = false
        isBuffering = false
        artworkTask?.cancel()
        artworkTask = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func refreshUserData() async {
        favorites = await favoritesStore.favorites()
        favoritesLoaded = true
        recentlyPlayed = await favoritesStore.recentlyPlayed()
    }

    func isFavorite(_ station: RadioStation) -> Bool {
        favorites.contains { $0.id == station.id }
    }

    func toggleFavorite(_ station: RadioStation) async {
        _ = await favoritesStore.toggleFavorite(station)
        await refreshUserData()
    }

    private func teardownPlayer() {
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        for token in itemNotificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        itemNotificationTokens.removeAll()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func observe(item: AVPlayerItem, player av: AVPlayer) {
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player === av, av.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.isBuffering = av.timeControlStatus != .playing
                    self.errorMessage = nil
                case .failed:
                    self.isBuffering = false
                    self.isPlaying = false
                    self.errorMessage = "That station is not responding right now."
                    self.publishNowPlaying()
                default:
                    break
                }
            }
        }
        timeControlObservation = av.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] av, _ in
            Task { @MainActor in
                guard let self, self.player === av else { return }
                self.isPlaying = av.timeControlStatus == .playing
                self.isBuffering = av.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.publishNowPlaying()
            }
        }

        let failed = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let detail = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor in
                guard let self, self.player === av, av.currentItem === item else { return }
                self.isBuffering = false
                self.isPlaying = false
                self.errorMessage = detail?.isEmpty == false ? "This station stopped responding." : "This station is unavailable right now."
                self.publishNowPlaying()
            }
        }
        let stalled = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player === av, av.currentItem === item else { return }
                self.isBuffering = true
                self.isPlaying = false
                self.publishNowPlaying()
            }
        }
        let ended = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player === av, av.currentItem === item else { return }
                self.isBuffering = true
                self.isPlaying = false
                av.seek(to: .zero)
                av.play()
            }
        }
        itemNotificationTokens.append(contentsOf: [failed, stalled, ended])
    }

    @discardableResult
    private func activateAudioSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            if session.category != .playback || session.mode != .default || session.routeSharingPolicy != .longFormAudio {
                try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            }
            try session.setActive(true)
            return true
        } catch {
            return false
        }
    }

    private func publishNowPlaying() {
        guard let station else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: station.name,
            MPMediaItemPropertyArtist: station.country.isEmpty ? "Radio" : station.country,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        let detail = [station.codec, station.bitrate > 0 ? String(station.bitrate) + " kbps" : ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        if !detail.isEmpty { info[MPMediaItemPropertyAlbumTitle] = detail }
        if let current = MPNowPlayingInfoCenter.default().nowPlayingInfo,
           current[MPMediaItemPropertyTitle] as? String == station.name,
           let artwork = current[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused

        guard let favicon = station.faviconURL else { return }
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let image = await ArtworkCache.shared.image(for: favicon, maxPixelSize: Art.header, priority: .activePlayback) else {
                return
            }
            await MainActor.run {
                guard let self, self.station?.id == station.id else { return }
                var now = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
                now[MPMediaItemPropertyArtwork] = makeRadioNowPlayingArtwork(RadioArtworkBox(image: image))
                now[MPNowPlayingInfoPropertyPlaybackRate] = self.isPlaying ? 1.0 : 0.0
                MPNowPlayingInfoCenter.default().nowPlayingInfo = now
            }
        }
    }

    private func observeAudioSession() {
        interruptionTask = Task { [weak self] in
            for await note in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                guard let self else { return }
                self.handleInterruption(note)
            }
        }
        routeTask = Task { [weak self] in
            for await note in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                guard let self else { return }
                self.handleRouteChange(note)
            }
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard isActive,
              let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if isPlaying { pause() }
        case .ended:
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume), station != nil {
                resume()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard isActive,
              let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        pause()
    }
}
