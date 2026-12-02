import AVFoundation
import AppKit
import Combine
import MediaPlayer
import OpenTuneCore

private struct SendableImageBox: @unchecked Sendable {
    let image: NSImage
}

@MainActor
final class MacPlayer: ObservableObject {
    @Published private(set) var current: Song?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []
    @Published private(set) var queueIndex: Int = 0
    @Published private(set) var shuffleMode: ShuffleMode = .standard
    @Published private(set) var isShuffled: Bool = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var volume: Float = 1.0
    @Published private(set) var playbackRate: Float = 1.0
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var error: String?

    private let library: MacLibrary
    private let settings: MacSettingsStore
    private let avPlayer = AVPlayer()
    private var queueState = QueueState()
    nonisolated(unsafe) private var timeObserver: Any?
    nonisolated(unsafe) private var endObserver: NSObjectProtocol?
    nonisolated(unsafe) private var failObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var loadTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var artworkForVideoId: String?

    // Listening session tracking
    private var activeSessionSong: Song?
    private var sessionStartedAt: Date?
    private var sessionStartPositionMs: Int64 = 0
    private var sessionAccumulatedMs: Int64 = 0
    private var playSegmentStartedAt: Date?
    private var sessionIsOffline: Bool = false

    init(library: MacLibrary, settings: MacSettingsStore) {
        self.library = library
        self.settings = settings
        self.playbackRate = Float(min(max(settings.playbackSpeed, 0.5), 2.0))
        self.avPlayer.volume = volume
        setupTimeObserver()
        setupRemoteCommands()
    }

    deinit {
        if let timeObserver {
            avPlayer.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
        }
        itemStatusObservation?.invalidate()
        loadTask?.cancel()
        lyricsTask?.cancel()
    }

    // MARK: - Playback Controls

    func play(_ song: Song, in queue: [Song]? = nil) {
        finishListening(reason: .replaced)

        if let queue, !queue.isEmpty {
            let startIdx = queue.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
            queueState.replace(queue, start: startIdx)
            if isShuffled {
                applyShufflePreservingCurrent()
            }
        } else if let existingIndex = queueState.entries.firstIndex(where: { $0.song.videoId == song.videoId }) {
            _ = queueState.jump(to: existingIndex)
        } else {
            queueState.replace([song], start: 0)
        }

        syncQueuePublished()
        loadCurrentSong(autoPlay: true)
    }

    func toggle() {
        guard let song = current else {
            if let first = queue.first {
                play(first, in: queue)
            }
            return
        }
        if isPlaying {
            pause()
        } else {
            if avPlayer.currentItem == nil {
                loadCurrentSong(autoPlay: true, initialSong: song)
            } else {
                resumePlayback()
            }
        }
    }

    func pause() {
        avPlayer.pause()
        pauseSessionTimer()
        isPlaying = false
        updateNowPlaying()
    }

    func next() {
        guard !queueState.isEmpty else { return }
        finishListening(reason: .skippedNext)

        if let nextIdx = queueState.nextIndex(repeatMode: repeatMode) {
            _ = queueState.jump(to: nextIdx)
            syncQueuePublished()
            loadCurrentSong(autoPlay: true)
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        guard !queueState.isEmpty else { return }
        if position > 3.0 {
            seek(to: 0)
            return
        }
        finishListening(reason: .skippedPrevious)

        if queueState.index > 0 {
            _ = queueState.jump(to: queueState.index - 1)
        } else if repeatMode == .all, queueState.count > 0 {
            _ = queueState.jump(to: queueState.count - 1)
        } else {
            seek(to: 0)
            return
        }
        syncQueuePublished()
        loadCurrentSong(autoPlay: true)
    }

    func seek(to seconds: Double) {
        let clamped = max(0, duration > 0 ? min(seconds, duration) : seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.position = clamped
                self.updateNowPlaying()
            }
        }
    }

    func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        avPlayer.volume = clamped
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = min(max(rate, 0.5), 2.0)
        playbackRate = clamped
        settings.playbackSpeed = Double(clamped)
        if isPlaying {
            avPlayer.rate = clamped
        }
        updateNowPlaying()
    }

    // MARK: - Queue Management

    func enqueueNext(_ song: Song) {
        let wasEmpty = queueState.isEmpty
        queueState.playNext(song)
        syncQueuePublished()
        if wasEmpty {
            loadCurrentSong(autoPlay: true)
        }
    }

    func enqueueLater(_ song: Song) {
        let wasEmpty = queueState.isEmpty
        queueState.append(song)
        syncQueuePublished()
        if wasEmpty {
            loadCurrentSong(autoPlay: true)
        }
    }

    var currentSong: Song? { current }
    var lyricsLines: [LyricLine] {
        if case .synced(let lines, _) = lyrics {
            return lines
        }
        return []
    }

    func playAll(_ songs: [Song], startingAt index: Int = 0) {
        guard songs.indices.contains(index) else {
            if let first = songs.first { play(first, in: songs) }
            return
        }
        play(songs[index], in: songs)
    }

    func togglePlayPause() { toggle() }
    func playNext() { next() }
    func playNext(_ song: Song) { enqueueNext(song) }
    func enqueue(_ song: Song) { enqueueLater(song) }
    func toggleShuffle() { cycleShuffle() }
    func cycleRepeatMode() { cycleRepeat() }

    func jumpToQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        if index != queueIndex {
            finishListening(reason: .skippedNext)
        }
        if queueState.jump(to: index) {
            syncQueuePublished()
            loadCurrentSong(autoPlay: true)
        }
    }

    func moveQueueItem(from source: IndexSet, to destination: Int) {
        let upcomingStart = queueIndex + 1
        let mappedSource = IndexSet(source.compactMap { $0 >= upcomingStart ? $0 - upcomingStart : nil })
        let mappedDest = max(0, destination - upcomingStart)
        guard !mappedSource.isEmpty else { return }
        queueState.moveUpcoming(from: mappedSource, to: mappedDest)
        syncQueuePublished()
    }

    func removeQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if index == queueIndex {
            next()
            return
        }
        let upcomingStart = queueIndex + 1
        if index >= upcomingStart {
            queueState.removeUpcoming(at: IndexSet(integer: index - upcomingStart))
            syncQueuePublished()
        }
    }

    func cycleShuffle() {
        queueState.toggleShuffle()
        isShuffled = queueState.isShuffled
        shuffleMode = isShuffled ? .standard : .standard
        syncQueuePublished()
    }

    func cycleRepeat() {
        repeatMode = repeatMode.next
    }

    // MARK: - Lyrics

    func fetchLyrics(for song: Song) {
        lyricsTask?.cancel()
        lyrics = nil
        guard !song.isLocalTrack else { return }
        let offsetMs = library.lyricOffset(for: song.videoId)

        lyricsTask = Task { [weak self] in
            if let cached = await LyricsCache.shared.get(videoId: song.videoId) {
                guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
                self.lyrics = cached.applyingOffset(offsetMs)
                return
            }
            let found = try? await LyricsCache.shared.fetch(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: song.durationMs
            )
            guard !Task.isCancelled, let self, self.current?.videoId == song.videoId else { return }
            self.lyrics = found?.applyingOffset(offsetMs)
        }
    }

    // MARK: - Private Playback Engine

    private func syncQueuePublished() {
        let songs = queueState.songs
        if queue != songs { queue = songs }
        if queueIndex != queueState.index { queueIndex = queueState.index }
        let nextCurrent = queueState.current
        if current?.videoId != nextCurrent?.videoId {
            current = nextCurrent
        }
    }

    private func applyShufflePreservingCurrent() {
        queueState.toggleShuffle()
    }

    private func loadCurrentSong(autoPlay: Bool, initialSong: Song? = nil) {
        guard let song = initialSong ?? queueState.current else {
            stopPlayback()
            return
        }

        loadTask?.cancel()
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
            self.failObserver = nil
        }

        current = song
        error = nil
        position = 0
        duration = Double(song.durationMs) / 1000.0
        isLoading = true
        isPlaying = false
        fetchLyrics(for: song)
        updateNowPlaying()

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let offlineURL = self.library.offlineURL(for: song.videoId)
                let playbackURL: URL
                let isOffline: Bool

                if let offlineURL {
                    playbackURL = offlineURL
                    isOffline = true
                } else {
                    let stream = try await Innertube.shared.stream(song.videoId)
                    try Task.checkCancellation()
                    playbackURL = stream.url
                    isOffline = false
                    if let ms = stream.durationMs, ms > 0 {
                        self.duration = Double(ms) / 1000.0
                    }
                }

                guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }

                let asset = AVURLAsset(url: playbackURL)
                let item = AVPlayerItem(asset: asset)
                self.observePlayerItem(item, song: song)
                self.avPlayer.replaceCurrentItem(with: item)

                self.trackListening(song, startPositionSeconds: 0, isOffline: isOffline)

                if autoPlay {
                    self.resumePlayback()
                } else {
                    self.isLoading = false
                    self.updateNowPlaying()
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                self.isLoading = false
                self.isPlaying = false
                self.error = error.localizedDescription
                self.updateNowPlaying()
            }
        }
    }

    private func resumePlayback() {
        avPlayer.play()
        avPlayer.rate = playbackRate
        isPlaying = true
        isLoading = false
        resumeSessionTimer()
        updateNowPlaying()
    }

    private func stopPlayback() {
        finishListening(reason: .stopped)
        loadTask?.cancel()
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        current = nil
        isPlaying = false
        isLoading = false
        position = 0
        duration = 0
        lyrics = nil
        artworkForVideoId = nil
        updateNowPlaying()
    }

    private func observePlayerItem(_ item: AVPlayerItem, song: Song) {
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, self.current?.videoId == song.videoId else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isLoading = false
                    let itemDuration = observedItem.duration.seconds
                    if itemDuration.isFinite, itemDuration > 0 {
                        self.duration = itemDuration
                    }
                    self.updateNowPlaying()
                case .failed:
                    self.isLoading = false
                    self.isPlaying = false
                    self.pauseSessionTimer()
                    self.error = observedItem.error?.localizedDescription ?? "Failed to load track."
                    self.updateNowPlaying()
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleTrackEnded()
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let err = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.isLoading = false
                self.pauseSessionTimer()
                self.error = err?.localizedDescription ?? "Playback failed."
                self.updateNowPlaying()
            }
        }
    }

    private func handleTrackEnded() {
        if repeatMode == .one {
            finishListening(reason: .finished)
            if let current {
                trackListening(current, startPositionSeconds: 0, isOffline: sessionIsOffline)
            }
            seek(to: 0)
            resumePlayback()
            return
        }

        finishListening(reason: .finished)
        if let nextIdx = queueState.nextIndex(repeatMode: repeatMode) {
            _ = queueState.jump(to: nextIdx)
            syncQueuePublished()
            loadCurrentSong(autoPlay: settings.autoplay)
        } else {
            isPlaying = false
            pauseSessionTimer()
            position = duration
            updateNowPlaying()
        }
    }

    private func setupTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let secs = time.seconds
                if secs.isFinite, secs >= 0 {
                    self.position = secs
                }
                if let itemDur = self.avPlayer.currentItem?.duration.seconds,
                   itemDur.isFinite, itemDur > 0, self.duration != itemDur {
                    self.duration = itemDur
                }
            }
        }
    }

    // MARK: - ListeningEventBus

    private func trackListening(_ song: Song, startPositionSeconds: Double, isOffline: Bool) {
        activeSessionSong = song
        sessionStartedAt = Date()
        sessionStartPositionMs = Int64(max(0, startPositionSeconds * 1000))
        sessionAccumulatedMs = 0
        playSegmentStartedAt = isPlaying ? Date() : nil
        sessionIsOffline = isOffline
    }

    private func resumeSessionTimer() {
        guard activeSessionSong != nil, playSegmentStartedAt == nil else { return }
        playSegmentStartedAt = Date()
    }

    private func pauseSessionTimer() {
        guard let start = playSegmentStartedAt else { return }
        sessionAccumulatedMs += Int64(max(0, Date().timeIntervalSince(start) * 1000))
        playSegmentStartedAt = nil
    }

    private func finishListening(reason: ListeningSession.EndReason) {
        pauseSessionTimer()
        guard let song = activeSessionSong, let startedAt = sessionStartedAt else {
            activeSessionSong = nil
            sessionStartedAt = nil
            sessionAccumulatedMs = 0
            return
        }

        let trackDurationMs = Int64(max(0, (duration > 0 ? duration * 1000 : Double(song.durationMs))))
        let session = ListeningSession(
            song: song,
            startedAt: startedAt,
            endedAt: Date(),
            listenedMs: sessionAccumulatedMs,
            trackDurationMs: trackDurationMs,
            startPositionMs: sessionStartPositionMs,
            endReason: reason,
            wasShuffled: isShuffled,
            isOffline: sessionIsOffline
        )

        ListeningEventBus.shared.publish(.session(session))
        if session.countsAsPlay {
            library.recordPlay(song, durationListenedMs: session.listenedMs, completed: session.isCompleted)
        } else if session.isSkip {
            library.recordSkip(song, at: Int64(max(0, position * 1000)))
        }

        activeSessionSong = nil
        sessionStartedAt = nil
        sessionAccumulatedMs = 0
        playSegmentStartedAt = nil
    }

    // MARK: - macOS Media Keys & Now Playing

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.isPlaying == false { self?.toggle() }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pause()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.toggle()
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.next()
            }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.previous()
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            MainActor.assumeIsolated {
                self?.seek(to: positionEvent.positionTime)
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let song = current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackRate),
        ]
        if let album = song.albumName {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if artworkForVideoId == song.videoId, let existingArt = center.nowPlayingInfo?[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = existingArt
        }

        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused

        if artworkForVideoId != song.videoId, let url = song.thumbnailUrl.artworkAt(Art.header) {
            artworkForVideoId = song.videoId
            Task { [weak self] in
                guard let image = await MacArtworkCache.shared.image(for: url, maxPixelSize: Art.header) else {
                    return
                }
                let box = SendableImageBox(image: image)
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in box.image }
                await MainActor.run {
                    guard let self, self.current?.videoId == song.videoId else { return }
                    var updated = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
                    updated[MPMediaItemPropertyArtwork] = artwork
                    updated[MPNowPlayingInfoPropertyPlaybackRate] = self.isPlaying ? Double(self.playbackRate) : 0.0
                    updated[MPNowPlayingInfoPropertyElapsedPlaybackTime] = self.position
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = updated
                    MPNowPlayingInfoCenter.default().playbackState = self.isPlaying ? .playing : .paused
                }
            }
        }
    }
}
