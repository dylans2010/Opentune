import AVFoundation
import Foundation
import MediaPlayer
import UIKit
#if canImport(WatchKit)
import WatchKit
#endif

/// One resolved stream URL the iPhone returned for a watch stream request.
struct WPEStreamResource: Sendable {
    let url: URL
    let headers: [String: String]
}

/// Where a queue item's audio comes from: a downloaded file or a stream URL
/// that is resolved on demand.
enum WPESource: Sendable {
    case file(URL)
    case stream(URL?)
}

/// One queue item the watch can play. `track` is the library metadata mirrored
/// into playback UI.
struct WPEQueueItem: Sendable {
    let songID: String
    let track: LCWTrackSnapshot
    let source: WPESource

    init(songID: String, fileURL: URL, track: LCWTrackSnapshot) {
        self.songID = songID
        self.track = track
        self.source = .file(fileURL)
    }

    init(songID: String, track: LCWTrackSnapshot, streamURL: URL?) {
        self.songID = songID
        self.track = track
        self.source = .stream(streamURL)
    }
}

/// The watch's own playback engine. It owns an AVPlayer, an ordered queue of
/// downloaded files, the audio session, Now Playing metadata and remote
/// commands. It never forwards commands to the iPhone — remote control is a
/// separate, explicitly chosen mode handled by `LWPlaybackManager`'s command
/// path.
@MainActor
final class WPEPlaybackEngine: ObservableObject {
    @Published private(set) var currentItem: WPEQueueItem?
    @Published private(set) var queue: [WPEQueueItem] = []
    @Published private(set) var order: [Int] = []
    @Published private(set) var cursor = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var repeatMode: LCWRepeatMode = .off
    /// Output volume for local watch playback (0...1). Applied to the AVPlayer
    /// so the Digital Crown and the Now Playing volume control change how loud
    /// downloaded music plays on this Apple Watch.
    @Published private(set) var volume: Double
    /// True once a local queue has been started and not fully stopped. Views
    /// use this to decide between local and companion playback state.
    @Published private(set) var isActive = false

    /// Fired after a track actually starts (or resumes) so the coordinator can
    /// mirror history/preferences through the normal sync channels.
    var onTrackBecameCurrent: ((WPEQueueItem) -> Void)?
    /// Fired when playback reaches a terminal state with nothing left to play.
    var onQueueEnded: (() -> Void)?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var configuredSession = false
    private var pendingResumeAfterInterruption = false
    private var cachedArtworkID: String?
    private var cachedArtwork: MPMediaItemArtwork?
    private var remoteCommandsInstalled = false
    private var failureObserver: NSObjectProtocol?
    private var loadToken = UUID()
    // Prefetched stream URLs for the next songs in the queue, so advancing
    // starts immediately instead of waiting for another round trip.
    private var prefetchedStreams: [String: WPEStreamResource] = [:]
    private var prefetchTasks: [String: Task<Void, Never>] = [:]
    private var streamRetries: [String: Int] = [:]

    /// Resolves a stream URL for a library song (the paired iPhone supplies
    /// it). Called only when a queue item has no local audio file.
    var streamResolver: (@MainActor (String) async -> WPEStreamResource?)?
    /// Fired when a stream could not be resolved or played.
    var onStreamFailed: (@MainActor (String) -> Void)?

    private static let volumeDefaultsKey = "lw.playbackVolume"

    init() {
        let stored = UserDefaults.standard.object(forKey: Self.volumeDefaultsKey) as? Double
        let initial = min(1, max(0, stored ?? 1))
        volume = initial
        player.volume = Float(initial)
        installObservers()
    }

    deinit {
        // Observers are removed on the main actor in `stop()`; deinit runs off
        // it, so notification tokens are released with the object.
    }

    // MARK: Queue management

    /// Replaces the queue and starts playback at `startIndex` (an index into
    /// `items`, not the play order). Items whose files no longer exist are
    /// skipped by the caller before reaching here.
    @discardableResult
    func play(items: [WPEQueueItem], startIndex: Int) -> Bool {
        guard !items.isEmpty else { return false }
        cancelPrefetch()
        tearDownItem()
        queue = items
        let clampedStart = min(max(startIndex, 0), items.count - 1)
        order = Self.makeOrder(count: items.count, start: clampedStart, shuffled: shuffleEnabled)
        cursor = 0
        isActive = true
        guard loadCurrentItem() else {
            stop()
            return false
        }
        return true
    }

    /// Appends items not already in the queue (by songID) and keeps playing.
    func append(items: [WPEQueueItem]) {
        let existing = Set(queue.map(\.songID))
        let fresh = items.filter { !existing.contains($0.songID) }
        guard !fresh.isEmpty else { return }
        let base = queue.count
        queue.append(contentsOf: fresh)
        // `order` indexes into `queue`; appended items extend the sequence.
        for index in base..<(base + fresh.count) where !order.contains(index) {
            order.append(index)
        }
        prefetchUpcomingStreams()
    }

    func stop() {
        cancelPrefetch()
        tearDownItem()
        player.pause()
        isPlaying = false
        position = 0
        currentItem = nil
        queue = []
        order = []
        cursor = 0
        isActive = false
        deactivateAudioSession()
        publishNowPlaying()
    }

    // MARK: Transport

    func toggle() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        guard isActive, currentItem != nil else { return }
        player.pause()
        isPlaying = false
        publishNowPlaying()
    }

    func resume() {
        guard isActive, currentItem != nil else { return }
        do {
            try activateAudioSession()
        } catch {
            return
        }
        player.play()
        isPlaying = true
        publishNowPlaying()
    }

    func next() {
        guard isActive else { return }
        advance(by: 1)
    }

    func previous() {
        guard isActive else { return }
        // Standard behaviour: more than a few seconds in restarts the track.
        if position > 3 {
            seek(to: 0)
            if !isPlaying { resume() }
            return
        }
        advance(by: -1)
    }

    func seek(to seconds: Double) {
        guard duration > 0 else { return }
        let clamped = min(max(0, seconds), duration)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.position = clamped
                self.publishNowPlaying()
            }
        }
    }

    func setShuffle(_ enabled: Bool) {
        guard shuffleEnabled != enabled else { return }
        shuffleEnabled = enabled
        // Keep the current item first, shuffle the remainder.
        guard !queue.isEmpty, let currentIndex = currentQueueIndex else {
            order = Self.makeOrder(count: queue.count, start: 0, shuffled: enabled)
            return
        }
        var rest = queue.indices.filter { $0 != currentIndex }
        if enabled { rest.shuffle() }
        order = [currentIndex] + rest
        cursor = 0
    }

    func setRepeat(_ mode: LCWRepeatMode) {
        repeatMode = mode
    }

    /// Sets local playback volume, clamped to 0...1 and persisted so the next
    /// song and next launch keep the same level.
    func setVolume(_ value: Double) {
        let clamped = min(1, max(0, value))
        guard abs(clamped - volume) > 0.0001 else { return }
        volume = clamped
        player.volume = Float(clamped)
        UserDefaults.standard.set(clamped, forKey: Self.volumeDefaultsKey)
    }

    // MARK: Internals

    private var currentQueueIndex: Int? {
        guard order.indices.contains(cursor) else { return nil }
        return order[cursor]
    }

    /// Cursor clamped into `order`, for queue mirroring in the playback manager.
    var currentOrderCursor: Int {
        guard !order.isEmpty else { return 0 }
        return min(max(cursor, 0), order.count - 1)
    }

    private static func makeOrder(count: Int, start: Int, shuffled: Bool) -> [Int] {
        var indices = Array(0..<count)
        let first = min(max(start, 0), max(0, count - 1))
        indices.removeAll { $0 == first }
        if shuffled { indices.shuffle() }
        return [first] + indices
    }

    @discardableResult
    private func loadCurrentItem() -> Bool {
        guard let index = currentQueueIndex, queue.indices.contains(index) else {
            finishQueue()
            return false
        }
        let item = queue[index]
        let token = UUID()
        loadToken = token
        currentItem = item
        position = 0
        duration = max(0, item.track.duration)
        tearDownEndObserver()
        switch item.source {
        case .file(let url):
            let measured = Self.audioFileDuration(url: url)
            if measured > 0 { duration = measured }
            return startItem(url: url, headers: [:], item: item)
        case .stream(let url?):
            return startItem(url: url, headers: [:], item: item)
        case .stream(nil):
            // A prefetched URL starts at once without another round trip.
            if let resource = prefetchedStreams.removeValue(forKey: item.songID) {
                return startItem(url: resource.url, headers: resource.headers, item: item)
            }
            // Resolve the stream URL in the background; playback starts as
            // soon as the paired iPhone answers.
            isPlaying = false
            publishNowPlaying()
            Task { @MainActor [weak self] in
                guard let self else { return }
                let resource = await self.streamResolver?(item.songID)
                guard self.loadToken == token,
                      self.isActive,
                      self.currentItem?.songID == item.songID else { return }
                guard let resource else {
                    self.handleStreamFailure(item.songID)
                    return
                }
                self.streamRetries[item.songID] = nil
                if !self.startItem(url: resource.url, headers: resource.headers, item: item) {
                    self.handleStreamFailure(item.songID)
                }
            }
            return true
        }
    }

    private func startItem(url: URL, headers: [String: String], item: WPEQueueItem) -> Bool {
        let asset: AVURLAsset
        if headers.isEmpty {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        let playerItem = AVPlayerItem(asset: asset)
        // A small buffer keeps startup quick while still keeping a few seconds
        // ahead of playback for a dropped local connection.
        playerItem.preferredForwardBufferDuration = headers.isEmpty ? 1.5 : 4
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleTrackEnded() }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleStreamFailure(item.songID) }
        }
        player.replaceCurrentItem(with: playerItem)
        player.volume = Float(volume)
        do {
            try activateAudioSession()
            player.play()
            isPlaying = true
        } catch {
            isPlaying = false
            currentItem = nil
            return false
        }
        publishNowPlaying()
        onTrackBecameCurrent?(item)
        prefetchUpcomingStreams()
        return true
    }

    /// Resolves stream URLs for the next few queue items in the background.
    /// The current song never waits for this work.
    private func prefetchUpcomingStreams() {
        guard isActive, streamResolver != nil else { return }
        let upcoming = order.dropFirst(cursor + 1).prefix(4)
        for index in upcoming {
            guard queue.indices.contains(index), case .stream(nil) = queue[index].source else { continue }
            let songID = queue[index].songID
            guard prefetchedStreams[songID] == nil, prefetchTasks[songID] == nil else { continue }
            prefetchTasks[songID] = Task { @MainActor [weak self] in
                guard let self else { return }
                let resource = await self.streamResolver?(songID)
                guard !Task.isCancelled, self.isActive else { return }
                self.prefetchTasks[songID] = nil
                if let resource {
                    self.prefetchedStreams[songID] = resource
                }
            }
        }
    }

    private func cancelPrefetch() {
        for (_, task) in prefetchTasks { task.cancel() }
        prefetchTasks.removeAll()
        prefetchedStreams.removeAll()
    }

    /// A stream could not be resolved or failed while playing: retry the same
    /// song once, then report it and move on when another queue item exists.
    private func handleStreamFailure(_ songID: String) {
        guard currentItem?.songID == songID else { return }
        let attempt = streamRetries[songID] ?? 0
        if attempt == 0 {
            streamRetries[songID] = 1
            isPlaying = false
            player.pause()
            if let index = currentQueueIndex, queue.indices.contains(index) {
                let item = queue[index]
                let token = loadToken
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let resource = await self.streamResolver?(songID)
                    guard self.loadToken == token,
                          self.isActive,
                          self.currentItem?.songID == songID else { return }
                    guard let resource else {
                        self.handleStreamFailure(songID)
                        return
                    }
                    if !self.startItem(url: resource.url, headers: resource.headers, item: item) {
                        self.handleStreamFailure(songID)
                    }
                }
            }
            return
        }
        streamRetries[songID] = nil
        isPlaying = false
        onStreamFailed?(songID)
        player.pause()
        if cursor + 1 < order.count {
            advance(by: 1)
        } else {
            stop()
        }
    }

    /// Reads the duration from the MP4 `mvhd` header. AVPlayer can report a
    /// doubled duration for some downloaded AAC files, so this is preferred.
    /// Only the first 64 KB is read; loading a whole song into memory on the
    /// main actor stalled playback on watchOS.
    private static func audioFileDuration(url: URL) -> Double {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: 65_536) else { return 0 }
        try? handle.close()
        guard let marker = data.range(of: Data([0x6d, 0x76, 0x68, 0x64])) else { return 0 }
        let tail = [UInt8](data[marker.lowerBound...].prefix(48))
        guard tail.count >= 36 else { return 0 }
        let version = tail[4]
        func be32(_ offset: Int) -> UInt32 {
            (UInt32(tail[offset]) << 24) | (UInt32(tail[offset + 1]) << 16)
                | (UInt32(tail[offset + 2]) << 8) | UInt32(tail[offset + 3])
        }
        func be64(_ offset: Int) -> UInt64 {
            (UInt64(be32(offset)) << 32) | UInt64(be32(offset + 4))
        }
        let timescale: UInt32
        let ticks: UInt64
        if version == 1 {
            timescale = be32(24)
            ticks = be64(28)
        } else {
            timescale = be32(16)
            ticks = UInt64(be32(20))
        }
        guard timescale > 0 else { return 0 }
        let seconds = Double(ticks) / Double(timescale)
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    private func advance(by delta: Int) {
        guard !order.isEmpty else { return }
        var nextCursor = cursor + delta
        switch repeatMode {
        case .all where nextCursor >= order.count:
            nextCursor = 0
        case .all where nextCursor < 0:
            nextCursor = order.count - 1
        default:
            break
        }
        guard order.indices.contains(nextCursor) else {
            finishQueue()
            return
        }
        cursor = nextCursor
        loadCurrentItem()
    }

    private func handleTrackEnded() {
        switch repeatMode {
        case .one:
            seek(to: 0)
            if !isPlaying { resume() }
        case .all:
            advance(by: 1)
        case .off:
            if cursor + 1 < order.count {
                advance(by: 1)
            } else {
                finishQueue()
            }
        }
    }

    private func finishQueue() {
        cancelPrefetch()
        isActive = false
        isPlaying = false
        publishNowPlaying()
        onQueueEnded?()
    }

    private func tearDownItem() {
        tearDownEndObserver()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func tearDownEndObserver() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
    }

    // MARK: Audio session

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        if !configuredSession {
            try session.setCategory(.playback, mode: .default, options: [])
            configuredSession = true
        }
        // The system may have deactivated the session during an interruption;
        // re-activating an already-active session is cheap and safe.
        try session.setActive(true)
    }

    private func deactivateAudioSession() {
        guard configuredSession else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        configuredSession = false
    }

    // MARK: System observers

    private func installObservers() {
        let interval = CMTime(seconds: 1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                self.position = time.seconds.isFinite ? time.seconds : 0
                // Fallback only: some files report no usable duration until
                // the player has loaded them.
                if self.duration <= 0.2 {
                    let itemDuration = self.player.currentItem?.duration.seconds ?? 0
                    if itemDuration.isFinite, itemDuration > 0.2 {
                        self.duration = itemDuration
                    }
                }
                self.publishNowPlaying()
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                self?.handleInterruption(typeRaw: rawType, optionsRaw: rawOptions)
            }
        }

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in self?.handleRouteChange(reasonRaw: rawReason) }
        }
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let raw = typeRaw,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if isPlaying {
                pendingResumeAfterInterruption = true
                player.pause()
                isPlaying = false
                publishNowPlaying()
            }
        case .ended:
            let options = optionsRaw.map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            if pendingResumeAfterInterruption, options.contains(.shouldResume) {
                pendingResumeAfterInterruption = false
                resume()
            } else {
                pendingResumeAfterInterruption = false
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        guard let raw = reasonRaw,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        // Headphones unplugged or another route took over: pause rather than
        // blast audio from the watch speaker unexpectedly.
        if reason == .oldDeviceUnavailable {
            pause()
        }
    }

    // MARK: Now Playing

    private func publishNowPlaying() {
        #if canImport(MediaPlayer)
        let center = MPNowPlayingInfoCenter.default()
        guard isActive, let item = currentItem else {
            center.nowPlayingInfo = nil
            cachedArtworkID = nil
            cachedArtwork = nil
            installRemoteCommands(active: false)
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.track.title,
            MPMediaItemPropertyArtist: item.track.artist,
            MPMediaItemPropertyAlbumTitle: item.track.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPMediaItemPropertyPlaybackDuration: max(duration, item.track.duration, 1),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if !queue.isEmpty {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = cursor
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        }
        if let artworkID = item.track.artworkID {
            if cachedArtworkID != artworkID {
                cachedArtworkID = artworkID
                if let bitmap = LWArtworkStore.shared.bitmap(for: artworkID) {
                    // MediaPlayer invokes this handler on its own access queue.
                    // Build it in a nonisolated helper so the closure does not
                    // inherit main actor isolation.
                    cachedArtwork = Self.makeNowPlayingArtwork(image: UIImage(cgImage: bitmap.image))
                } else {
                    cachedArtwork = nil
                }
            }
            if let cachedArtwork {
                info[MPMediaItemPropertyArtwork] = cachedArtwork
            }
        }
        center.nowPlayingInfo = info
        installRemoteCommands(active: true)
        #endif
    }

    private nonisolated static func makeNowPlayingArtwork(image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: CGSize(width: 300, height: 300)) { _ in image }
    }

    private func installRemoteCommands(active: Bool) {
        #if canImport(MediaPlayer)
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = active
        commands.pauseCommand.isEnabled = active
        commands.togglePlayPauseCommand.isEnabled = active
        commands.nextTrackCommand.isEnabled = active && order.count > 1
        commands.previousTrackCommand.isEnabled = active && order.count > 1
        commands.changePlaybackPositionCommand.isEnabled = active

        guard active else {
            remoteCommandsInstalled = false
            return
        }
        // Only attach handlers when playback becomes active; the old code
        // removed and re-added six handlers twice a second.
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        commands.playCommand.removeTarget(nil)
        commands.pauseCommand.removeTarget(nil)
        commands.togglePlayPauseCommand.removeTarget(nil)
        commands.nextTrackCommand.removeTarget(nil)
        commands.previousTrackCommand.removeTarget(nil)
        commands.changePlaybackPositionCommand.removeTarget(nil)

        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
        #endif
    }
}
