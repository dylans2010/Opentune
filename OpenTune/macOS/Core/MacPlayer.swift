import AVFoundation
import AppKit
import Combine
import MediaPlayer
import OpenTuneCore

private struct SendableImageBox: @unchecked Sendable {
    let image: NSImage
}

/// MediaPlayer invokes an artwork request handler on its own serial queue, never on
/// the main actor. Build the handler in a *nonisolated* context so Swift 6 does not
/// install a main-actor executor check on it; otherwise the first now-playing
/// artwork request traps with EXC_BREAKPOINT (dispatch_assert_queue_fail).
private nonisolated func makeNowPlayingArtwork(_ box: SendableImageBox) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: box.image.size) { @Sendable _ in box.image }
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
    private var currentStream: Innertube.Stream?
    private var didRetryStream = false
    private var pendingResumePosition: Double?
    /// Lossless/Atmos/Spatial/Audio Level state for the current item.
    @Published private(set) var audioLevelIsProcessing = false
    private var currentAudioAsset: AVAsset?
    private var currentAudioTrack: AVAssetTrack?
    private var audioLevelTap: MacAudioLevelTap?
    private var audioLevelTask: Task<Void, Never>?
    /// Progressive streams can contain trailing padding beyond the catalogue
    /// length. Stop at the real track boundary instead of running into silence.
    private var didHandleCurrentEnd = false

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
        audioLevelTask?.cancel()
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
        guard !isLoading else { return }
        guard let song = current else {
            if let first = queue.first {
                play(first, in: queue)
            }
            return
        }
        if isPlaying {
            pause()
        } else if error != nil || avPlayer.currentItem?.status == .failed {
            // A failed or expired stream must be resolved again; resuming the same
            // dead AVPlayerItem can never recover.
            retryCurrentStream()
        } else if avPlayer.currentItem == nil {
            loadCurrentSong(autoPlay: true, initialSong: song, resumeAt: position)
        } else {
            resumePlayback()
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

    // MARK: - High-Fidelity Playback

    func setLosslessAudio(_ enabled: Bool) {
        settings.losslessAudio = enabled
        avPlayer.currentItem?.preferredPeakBitRate = enabled ? 0 : 256_000
    }

    func setSpatialAudio(_ enabled: Bool) {
        settings.spatialAudio = enabled
        if let item = avPlayer.currentItem { applySpatialization(to: item) }
    }

    func setDolbyAtmos(_ enabled: Bool) {
        settings.dolbyAtmos = enabled
        if let item = avPlayer.currentItem { applySpatialization(to: item) }
    }

    func setAudioLevel(_ level: AudioLevel) {
        settings.audioLevel = level
        guard let item = avPlayer.currentItem else {
            audioLevelIsProcessing = false
            return
        }
        if level == .low {
            item.audioMix = nil
            audioLevelTap = nil
            audioLevelIsProcessing = false
            return
        }
        if let track = currentAudioTrack,
           let attachment = MacAudioLevelTap.make(for: track, level: level) {
            item.audioMix = attachment.mix
            audioLevelTap = attachment.tap
            audioLevelIsProcessing = true
        } else if let asset = currentAudioAsset {
            installAudioLevelTap(for: item, asset: asset)
        }
    }

    var audioLevelStatus: String {
        if settings.audioLevel == .low { return "Off" }
        return audioLevelIsProcessing ? "Active — \(settings.audioLevel.title)" : "Not available for this track"
    }

    var spatialAudioStatus: String {
        settings.spatialAudio ? "Enabled — system spatial audio" : "Off"
    }

    var dolbyAtmosStatus: String {
        settings.dolbyAtmos ? "Enabled — multichannel when the source has it" : "Off"
    }

    var losslessStatus: String {
        settings.losslessAudio ? "Highest available stream quality" : "Capped at 256 kbps"
    }

    private func applySpatialization(to item: AVPlayerItem) {
        if settings.dolbyAtmos {
            item.allowedAudioSpatializationFormats = .multichannel
        } else if settings.spatialAudio {
            item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        } else {
            item.allowedAudioSpatializationFormats = .monoAndStereo
        }
    }

    private func installAudioLevelTap(for item: AVPlayerItem, asset: AVAsset) {
        audioLevelTask?.cancel()
        currentAudioAsset = asset
        currentAudioTrack = nil
        audioLevelTap = nil
        audioLevelIsProcessing = false
        let level = settings.audioLevel
        guard level != .low else {
            item.audioMix = nil
            return
        }
        let box = MacAudioLevelTap.AssetBox(asset: asset)
        audioLevelTask = Task { [weak self, weak item] in
            guard let self, let item else { return }
            let attachment = await MacAudioLevelTap.make(for: box, level: level)
            guard !Task.isCancelled, self.avPlayer.currentItem === item else { return }
            guard let attachment else {
                self.audioLevelIsProcessing = false
                return
            }
            item.audioMix = attachment.mix
            self.audioLevelTap = attachment.tap
            self.currentAudioTrack = attachment.track
            self.audioLevelIsProcessing = true
        }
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

    /// Set by `MacSmartShuffleController` while Smart Shuffle is available.
    var smartShuffleOrder: (@MainActor (_ songs: [Song], _ current: Song?) -> [Song])?

    func selectShuffleMode(_ mode: ShuffleMode) {
        let effective = FeatureFlags.isEnabled(FeatureFlags.smartShuffle) ? mode : .standard
        shuffleMode = effective
        if !isShuffled {
            if effective == .intelligent, let order = smartShuffleOrder {
                queueState.shuffleUpcoming(ordered: order(automaticUpcomingSongs, current))
            } else {
                queueState.toggleShuffle()
            }
            isShuffled = queueState.isShuffled
        } else {
            reshuffleSmartShuffle()
        }
        syncQueuePublished()
    }

    func reshuffleSmartShuffle() {
        guard isShuffled, current != nil else { return }
        let songs = automaticUpcomingSongs
        guard !songs.isEmpty else { return }
        if shuffleMode == .intelligent,
           FeatureFlags.isEnabled(FeatureFlags.smartShuffle),
           let order = smartShuffleOrder {
            queueState.shuffleUpcoming(ordered: order(songs, current))
        } else {
            queueState.shuffleUpcoming(ordered: songs.shuffled())
        }
        isShuffled = queueState.isShuffled
        syncQueuePublished()
    }

    private var automaticUpcomingSongs: [Song] {
        let playingId = queueState.currentEntry?.id
        let index = queueState.index
        return queueState.entries.enumerated().compactMap { offset, entry in
            if entry.id == playingId { return nil }
            if offset > index && entry.isManual { return nil }
            return entry.song
        }
    }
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
        // Enabling this switch selects standard shuffle. Turning it off must not
        // silently clear a Smart Shuffle mode chosen elsewhere.
        if isShuffled { shuffleMode = .standard }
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

    private func loadCurrentSong(
        autoPlay: Bool,
        initialSong: Song? = nil,
        resumeAt: Double? = nil,
        retryOfFailedStream: Bool = false
    ) {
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
        // A fresh track starts at zero unless the caller is recovering the same
        // stream (expired URL, device change) and asks for the playhead back.
        position = resumeAt ?? 0
        pendingResumePosition = resumeAt
        didRetryStream = retryOfFailedStream
        duration = Double(song.durationMs) / 1000.0
        didHandleCurrentEnd = false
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
                var headers: [String: String] = [:]
                var resolvedStream: Innertube.Stream?

                if let offlineURL {
                    playbackURL = offlineURL
                    isOffline = true
                } else {
                    let stream = try await Innertube.shared.stream(song.videoId)
                    try Task.checkCancellation()
                    playbackURL = stream.url
                    headers = stream.headers
                    resolvedStream = stream
                    isOffline = false
                    if self.duration <= 1, let ms = stream.durationMs, ms > 0 {
                        self.duration = Double(ms) / 1000.0
                    }
                    OpenTuneLog.playback.info("Resolved \(song.videoId, privacy: .public) metadataDuration=\(song.durationMs, privacy: .public)ms streamDuration=\(stream.durationMs ?? -1, privacy: .public)ms hls=\(stream.isHLS, privacy: .public)");
                }

                guard !Task.isCancelled, self.current?.videoId == song.videoId else { return }
                self.currentStream = resolvedStream

                // VISIONOS/IOS clients hand back signed googlevideo URLs that expect the
                // same User-Agent as the player request. Without it AVPlayer can receive
                // a 403. The option key is the documented AVFoundation escape hatch for
                // per-asset HTTP headers (there is no typed API for it).
                let asset: AVURLAsset
                if headers.isEmpty {
                    asset = AVURLAsset(url: playbackURL)
                } else {
                    asset = AVURLAsset(url: playbackURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                }
                let item = AVPlayerItem(asset: asset)
                item.preferredPeakBitRate = self.settings.losslessAudio ? 0 : 256_000
                self.applySpatialization(to: item)
                self.observePlayerItem(item, song: song)
                self.avPlayer.replaceCurrentItem(with: item)
                self.installAudioLevelTap(for: item, asset: asset)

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
                OpenTuneLog.playback.error("Playback load failed for \(song.videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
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

    /// User-initiated recovery. Re-resolves the stream instead of replaying a dead item.
    private func retryCurrentStream() {
        guard let song = current else { return }
        let resume = position
        Task { @MainActor [weak self] in
            await Innertube.shared.reportStreamBlocked(song.videoId)
            self?.loadCurrentSong(autoPlay: true, initialSong: song, resumeAt: resume)
        }
    }

    /// One automatic recovery after an item fails (expired googlevideo URL, 403,
    /// network change). The retry is capped so a permanently broken stream shows
    /// its real error instead of looping.
    private func retryCurrentStreamAfterFailure() {
        guard !didRetryStream, currentStream != nil, let song = current else { return }
        let resume = position
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.didRetryStream = true
            await Innertube.shared.reportStreamBlocked(song.videoId)
            self.loadCurrentSong(
                autoPlay: true,
                initialSong: song,
                resumeAt: resume,
                retryOfFailedStream: true
            )
        }
    }

    private func stopPlayback() {
        finishListening(reason: .stopped)
        loadTask?.cancel()
        audioLevelTask?.cancel()
        audioLevelTap = nil
        currentAudioAsset = nil
        currentAudioTrack = nil
        audioLevelIsProcessing = false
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
                    OpenTuneLog.playback.info("Item ready \(song.videoId, privacy: .public) itemDuration=\(itemDuration, privacy: .public) metadataDuration=\(self.duration, privacy: .public)")
                    if itemDuration.isFinite, itemDuration > 0 {
                        let metadata = self.duration
                        if metadata <= 1 {
                            self.duration = itemDuration
                        } else if abs(itemDuration - metadata) <= max(4, metadata * 0.15) {
                            self.duration = itemDuration
                        } else {
                            // Progressive googlevideo URLs occasionally report a
                            // duration roughly twice the real track (estimated from
                            // a partial moov/bitrate). The catalogue duration is the
                            // reliable one for the scrubber and seeking.
                            OpenTuneLog.playback.info("Ignoring implausible item duration for \(song.videoId, privacy: .public); keeping metadata duration")
                        }
                    }
                    if let target = self.pendingResumePosition {
                        self.pendingResumePosition = nil
                        if target > 0.5 {
                            self.seek(to: target)
                        }
                    }
                    self.updateNowPlaying()
                case .failed:
                    self.isLoading = false
                    self.isPlaying = false
                    self.pauseSessionTimer()
                    self.error = observedItem.error?.localizedDescription ?? "Failed to load track."
                    self.updateNowPlaying()
                    self.retryCurrentStreamAfterFailure()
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
                self.retryCurrentStreamAfterFailure()
            }
        }
    }

    private func handleTrackEnded() {
        guard !didHandleCurrentEnd else { return }
        didHandleCurrentEnd = true
        if repeatMode == .one {
            finishListening(reason: .finished)
            if let current {
                trackListening(current, startPositionSeconds: 0, isOffline: sessionIsOffline)
            }
            seek(to: 0)
            didHandleCurrentEnd = false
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
                if self.duration <= 1,
                   let itemDur = self.avPlayer.currentItem?.duration.seconds,
                   itemDur.isFinite, itemDur > 0 {
                    self.duration = itemDur
                }
                if self.duration > 1,
                   !self.isLoading,
                   !self.didHandleCurrentEnd,
                   self.avPlayer.timeControlStatus == .playing,
                   secs >= self.duration - 0.2 {
                    self.handleTrackEnded()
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
                let artwork = makeNowPlayingArtwork(box)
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
