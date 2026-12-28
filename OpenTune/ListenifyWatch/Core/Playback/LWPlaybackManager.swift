import AVFoundation
import Foundation

/// Owns what the watch shows about playback. With Companion Playback the iPhone
/// is authoritative: the watch applies timestamped snapshots, interpolates the
/// playhead locally and never invents state. When the iPhone goes away for long
/// enough, the watch says so instead of showing a track that is not playing.
@MainActor
final class LWPlaybackManager: ObservableObject {
    @Published private(set) var snapshot: LCWPlaybackSnapshot?
    @Published private(set) var queue: LCWQueueSnapshot?
    @Published private(set) var position: Double = 0
    @Published private(set) var isIndependent = false
    @Published private(set) var companionUnavailable = false
    @Published private(set) var lastCommandError: String?
    @Published private(set) var localLiked = false
    @Published private(set) var localVolume: Double?

    /// Set by the coordinator; delivers a command to the iPhone.
    var onCommand: ((LCWPlaybackCommand) -> Void)?
    /// Set by the coordinator; asks for a fresh authoritative snapshot.
    var onRequestSnapshot: (() -> Void)?

    private let stateStore = LWPlaybackStateStore()
    private let independentPlayer = LWIndependentPlayer()
    private var queueRevisionGate: Int64 = -1
    private var ticker: Timer?
    private var staleTimer: Timer?
    private var lastSnapshotAt: Date?
    private let staleWindow: TimeInterval = 45
    private let clockOffset: TimeInterval = 0

    init() {
        if let stored = stateStore.loadSnapshot() {
            snapshot = stateStore.restoreAsPaused(stored)
            position = snapshot?.position ?? 0
            localLiked = snapshot?.isLiked ?? false
        }
        queue = stateStore.loadQueue()
    }

    var currentTrack: LCWTrackSnapshot? { snapshot?.track }

    var isPlaying: Bool { snapshot?.isPlaying == true && !companionUnavailable }

    var sourceDeviceName: String { snapshot?.sourceDeviceName ?? "iPhone" }

    var repeatMode: LCWRepeatMode { snapshot?.repeatMode ?? .off }

    var shuffleEnabled: Bool { snapshot?.shuffleEnabled ?? false }

    var djEnabled: Bool { snapshot?.djEnabled ?? false }

    var smartShuffleEnabled: Bool { snapshot?.smartShuffleEnabled ?? false }

    var isLiked: Bool { localLiked }

    var duration: Double { currentTrack?.duration ?? 0 }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    // MARK: Applying authoritative state

    func apply(_ incoming: LCWPlaybackSnapshot) {
        if let current = snapshot, incoming.playbackRevision > 0, incoming.playbackRevision < current.playbackRevision {
            return
        }
        var next = incoming
        // Correct for clock difference only in the direction that keeps the
        // playhead close to the phone's own reading.
        if next.isPlaying {
            next.timestamp = next.timestamp.addingTimeInterval(clockOffset)
        }
        let trackChanged = snapshot?.track?.id != next.track?.id
        snapshot = next
        lastSnapshotAt = Date()
        companionUnavailable = false
        localLiked = next.isLiked
        if let volume = next.volume {
            localVolume = volume
        }
        position = next.interpolatedPosition(at: Date())
        if trackChanged {
            position = next.position
        }
        stateStore.save(snapshot: next, queue: queue)
        if trackChanged {
            onRequestSnapshot?()
        }
    }

    func apply(_ incoming: LCWQueueSnapshot) {
        guard incoming.revision > queueRevisionGate else { return }
        queueRevisionGate = incoming.revision
        queue = incoming
        stateStore.save(snapshot: snapshot, queue: incoming)
    }

    /// Called when the connection drops. Playback on the phone continues; the
    /// watch just cannot see it any more.
    func markCompanionUnavailable(_ unavailable: Bool) {
        companionUnavailable = unavailable
        if unavailable {
            stopTicking()
        }
    }

    func applyLiked(_ liked: Bool) {
        localLiked = liked
        snapshot?.isLiked = liked
    }

    func setLikedLocally(_ liked: Bool) {
        localLiked = liked
        snapshot?.isLiked = liked
        onCommand?(.setLiked(liked))
    }

    func applyVolume(_ volume: Double) {
        localVolume = volume
        snapshot?.volume = volume
    }

    /// Recomputes the playhead from the last authoritative snapshot. Cheap; runs
    /// once a second only while a screen that shows the playhead is visible.
    func refreshPlayhead() {
        guard let snapshot, snapshot.isPlaying else {
            if let snapshot { position = snapshot.position }
            return
        }
        position = snapshot.interpolatedPosition(at: Date())
        if let lastSnapshotAt, Date().timeIntervalSince(lastSnapshotAt) > staleWindow, !companionUnavailable {
            markCompanionUnavailable(true)
        }
    }

    func beginTicking() {
        guard ticker == nil else { return }
        refreshPlayhead()
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlayhead() }
        }
        timer.tolerance = 0.25
        ticker = timer
    }

    func endTicking() {
        stopTicking()
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: Commands (Companion Playback)

    func toggle() {
        guard !isIndependent else {
            independentPlayer.isPlaying ? independentPlayer.pause() : independentPlayer.resume()
            return
        }
        dispatch(isPlaying ? .pause : .play)
    }

    func next() { dispatch(.next) }

    func previous() { dispatch(.previous) }

    func seek(to seconds: Double) {
        let clamped = max(0, min(duration > 0 ? duration : seconds, seconds))
        position = clamped
        dispatch(.seek(clamped))
    }

    func setShuffle(_ enabled: Bool) {
        snapshot?.shuffleEnabled = enabled
        dispatch(.setShuffle(enabled))
    }

    func setRepeat(_ mode: LCWRepeatMode) {
        snapshot?.repeatMode = mode
        dispatch(.setRepeat(mode))
    }

    func setLiked(_ liked: Bool) {
        setLikedLocally(liked)
    }

    func setVolume(_ value: Double) {
        let clamped = max(0, min(1, value))
        localVolume = clamped
        snapshot?.volume = clamped
        dispatch(.setVolume(clamped))
    }

    func play(trackID: String) {
        dispatch(.playSong(id: trackID))
    }

    func playPlaylist(id: String) { dispatch(.playPlaylist(id: id)) }

    func playAlbum(id: String) { dispatch(.playAlbum(id: id)) }

    func playArtist(id: String) { dispatch(.playArtist(id: id)) }

    func setDJ(_ enabled: Bool) { dispatch(.setDJ(enabled)) }

    func setSmartShuffle(_ enabled: Bool) { dispatch(.setSmartShuffle(enabled)) }

    func refresh() {
        onRequestSnapshot?()
    }

    private func dispatch(_ command: LCWPlaybackCommand) {
        lastCommandError = nil
        onCommand?(command)
    }

    /// Independent playback exists only for a file the watch already holds and
    /// only when capability detection allows it. Listenify streams are resolved
    /// on the iPhone, so this path stays closed in the current build.
    func playIndependent(url: URL) throws {
        guard isIndependent else { throw LWIndependentPlaybackError.notAvailable }
        try independentPlayer.play(url: url)
    }
}

enum LWIndependentPlaybackError: LocalizedError {
    case notAvailable
    case audioSessionFailed

    var errorDescription: String? {
        switch self {
        case .notAvailable:
            return "This Apple Watch plays music through your iPhone. Independent playback is not available yet."
        case .audioSessionFailed:
            return "The audio session could not be started."
        }
    }
}

/// A real AVPlayer path for audio the watch owns. It is not used while
/// independent playback is unavailable, and it never fakes progress.
final class LWIndependentPlayer: @unchecked Sendable {
    private let player = AVPlayer()
    private let lock = NSLock()
    private var configured = false

    var isPlaying: Bool {
        lock.lock()
        defer { lock.unlock() }
        return player.rate > 0
    }

    func play(url: URL) throws {
        try configureSession()
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func pause() {
        player.pause()
    }

    func resume() {
        player.play()
    }

    private func configureSession() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !configured else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            configured = true
        } catch {
            throw LWIndependentPlaybackError.audioSessionFailed
        }
    }
}
