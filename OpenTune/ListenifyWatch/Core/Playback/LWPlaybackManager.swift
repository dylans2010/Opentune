import AVFoundation
import Combine
import Foundation

/// Owns what the watch shows about playback. Two modes exist:
///
/// - **Independent** — the watch's own `WPEPlaybackEngine` plays downloaded
///   audio through `AVPlayer`. `snapshot` is mirrored from the engine so every
///   existing view keeps working unchanged.
/// - **Companion** — the iPhone is authoritative: the watch applies timestamped
///   snapshots, interpolates the playhead locally and never invents state.
///
/// Remote control is never the default: taps try local playback first and only
/// fall back to companion commands when no downloaded file exists.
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

    /// Playback mode chosen in the paired iPhone's Devices settings.
    var playbackMode: LCWPlaybackMode = .companion

    /// The watch's own playback engine. Created eagerly so Now Playing and
    /// remote commands are registered before the first local play.
    let engine = WPEPlaybackEngine()

    /// Set by the coordinator; delivers a companion command to the iPhone.
    var onCommand: ((LCWPlaybackCommand) -> Void)?
    /// Set by the coordinator; asks for a fresh authoritative snapshot.
    var onRequestSnapshot: (() -> Void)?
    /// Resolves a songID to a playable local file + metadata, or nil when the
    /// watch does not hold that audio.
    var localResolver: ((String) -> WPEQueueItem?)?
    /// Builds a streamable queue item for a library song (downloaded file when
    /// present, otherwise resolved on demand).
    var streamQueueResolver: ((String) -> WPEQueueItem?)?
    /// Reports the library's favourite state for a songID (local playback).
    var localIsFavorite: ((String) -> Bool)?
    /// Local-mode favourite toggle; the coordinator routes it to watch sync.
    var onLocalFavoriteToggle: ((String, Bool) -> Void)?
    /// Local-mode track start; the coordinator can record history/preferences.
    var onLocalTrackStarted: ((String) -> Void)?

    private var ticker: Timer?
    private let clockOffset: TimeInterval = 0
    private var cancellables = Set<AnyCancellable>()
    /// Favorite taps made during local playback, kept until the synced library
    /// catches up so the 2 Hz mirror doesn't flicker the heart back.
    private var likeOverrides: [String: Bool] = [:]
    /// Last mirrored local state, so the 2 Hz playhead tick only moves
    /// `position` instead of rebuilding snapshot and queue every time.
    private var lastLocalSignature = ""

    init() {
        // Now Playing is always live state. Clear any snapshot left by an
        // older build so it can never reappear after launch.
        LWPlaybackStateStore().clear()
        engine.onTrackBecameCurrent = { [weak self] item in
            self?.onLocalTrackStarted?(item.songID)
        }
        engine.objectWillChange
            .sink { [weak self] _ in
                // The publisher fires before the properties change; mirror on
                // the next main-queue pass so the new values are read.
                Task { @MainActor in self?.mirrorLocalState() }
            }
            .store(in: &cancellables)
    }

    var currentTrack: LCWTrackSnapshot? { snapshot?.track }

    var isPlaying: Bool { snapshot?.isPlaying == true && !companionUnavailable }

    var sourceDeviceName: String {
        snapshot?.playbackMode == .independent ? "This Apple Watch" : (snapshot?.sourceDeviceName ?? "iPhone")
    }

    var repeatMode: LCWRepeatMode { snapshot?.repeatMode ?? .off }

    var shuffleEnabled: Bool { snapshot?.shuffleEnabled ?? false }

    var djEnabled: Bool { snapshot?.djEnabled ?? false }

    var smartShuffleEnabled: Bool { snapshot?.smartShuffleEnabled ?? false }

    var isLiked: Bool { localLiked }

    /// Effective output volume (0...1): the watch engine's own level for local
    /// playback, or the companion snapshot's volume otherwise.
    var effectiveVolume: Double {
        if isIndependent || engine.isActive { return engine.volume }
        return min(1, max(0, localVolume ?? 1))
    }

    /// Song IDs in the engine's current play order, for queue row taps.
    var localQueueSongIDs: [String] {
        engine.order.map { engine.queue[$0].songID }
    }

    var duration: Double { currentTrack?.duration ?? 0 }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    // MARK: Applying authoritative state

    func apply(_ incoming: LCWPlaybackSnapshot) {
        // A local session owns playback until the iPhone starts a different
        // song. Paused or old snapshots must not stop a Watch song that is
        // already playing.
        if engine.isActive {
            let localID = engine.currentItem?.songID
            if incoming.isPlaying, incoming.playbackMode != .independent, incoming.track?.id != localID {
                engine.stop()
            } else {
                return
            }
        }
        var next = incoming
        // Correct for clock difference only in the direction that keeps the
        // playhead close to the phone's own reading.
        if next.isPlaying {
            next.timestamp = next.timestamp.addingTimeInterval(clockOffset)
        }
        let trackChanged = snapshot?.track?.id != next.track?.id
        isIndependent = false
        snapshot = next
        companionUnavailable = false
        localLiked = next.isLiked
        if let volume = next.volume {
            localVolume = volume
        }
        position = next.interpolatedPosition(at: Date())
        if trackChanged {
            position = next.position
        }
        if trackChanged {
            onRequestSnapshot?()
        }
    }

    func apply(_ incoming: LCWQueueSnapshot) {
        guard !isIndependent else { return }
        queue = incoming
    }

    /// Called when the connection drops. Companion playback on the phone
    /// continues; the watch just cannot see it any more. Local playback is
    /// unaffected.
    func markCompanionUnavailable(_ unavailable: Bool) {
        guard !isIndependent else { return }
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
    }

    func applyVolume(_ volume: Double) {
        localVolume = volume
        snapshot?.volume = volume
    }

    /// Recomputes the playhead from the last authoritative snapshot. Cheap; runs
    /// once a second only while a screen that shows the playhead is visible.
    func refreshPlayhead() {
        if isIndependent {
            position = engine.position
            return
        }
        guard let snapshot, snapshot.isPlaying else {
            if let snapshot { position = snapshot.position }
            return
        }
        position = snapshot.interpolatedPosition(at: Date())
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

    // MARK: Independent playback

    /// Attempts to play `songID` on the watch from downloaded audio. `queueIDs`
    /// is the ordered context the caller wants (playlist order, album order,
    /// library order); only IDs that resolve to local files are kept in that
    /// same order. Returns false when the tapped song has no local file so the
    /// caller can fall back to a companion command.
    /// True when this song has a playable file on the Watch. Checks one
    /// track only, so non-local songs take the stream path without scanning
    /// the whole library.
    func hasLocalTrack(_ songID: String) -> Bool {
        localResolver?(songID) != nil
    }

    @discardableResult
    func playLocal(songID: String, queueIDs: [String]) -> Bool {
        guard let resolver = localResolver, let tapped = resolver(songID) else { return false }
        var items: [WPEQueueItem] = []
        var startIndex = -1
        for id in queueIDs {
            let resolved: WPEQueueItem
            if id == songID {
                resolved = tapped
            } else if let candidate = resolver(id) {
                resolved = candidate
            } else {
                continue
            }
            if id == songID { startIndex = items.count }
            items.append(resolved)
        }
        guard startIndex >= 0, !items.isEmpty else { return false }
        guard engine.play(items: items, startIndex: startIndex) else { return false }
        mirrorLocalState()
        return true
    }

    /// Plays `songID` on the watch, streaming songs that are not downloaded.
    /// Downloaded songs use their local file; the rest are resolved on demand
    /// through the paired iPhone's stream URL. Returns false when nothing can
    /// be queued.
    @discardableResult
    func playStream(songID: String, queueIDs: [String]) -> Bool {
        guard let builder = streamQueueResolver else { return false }
        var items: [WPEQueueItem] = []
        var startIndex = -1
        for id in queueIDs {
            guard let item = localResolver?(id) ?? builder(id) else { continue }
            if id == songID { startIndex = items.count }
            items.append(item)
        }
        guard startIndex >= 0, !items.isEmpty else { return false }
        guard engine.play(items: items, startIndex: startIndex) else { return false }
        mirrorLocalState()
        return true
    }

    /// Rebuilds `snapshot`/`queue`/`position` from the engine so every view
    /// keeps reading the same shape regardless of playback mode.
    private func mirrorLocalState() {
        guard let item = engine.currentItem else {
            isIndependent = false
            lastLocalSignature = ""
            // The local queue finished: do not leave its last track cached on
            // screen. A live snapshot from the iPhone is kept untouched.
            if snapshot?.playbackMode == .independent {
                snapshot = nil
                queue = nil
                position = 0
            }
            return
        }
        if localVolume != engine.volume { localVolume = engine.volume }
        let signature = [
            item.songID,
            engine.isPlaying ? "1" : "0",
            engine.isActive ? "1" : "0",
            engine.shuffleEnabled ? "1" : "0",
            engine.repeatMode.rawValue,
            "\(engine.order.count)",
            "\(engine.currentOrderCursor)",
        ].joined(separator: "|")
        if signature == lastLocalSignature {
            // Only the playhead moved.
            if position != engine.position { position = engine.position }
            return
        }
        lastLocalSignature = signature
        isIndependent = engine.isActive
        if let resolver = localIsFavorite {
            let synced = resolver(item.songID)
            if let override = likeOverrides[item.songID] {
                localLiked = override
                if synced == override { likeOverrides.removeValue(forKey: item.songID) }
            } else {
                localLiked = synced
            }
        }
        var track = item.track
        if engine.duration > 0 { track.duration = engine.duration }
        snapshot = LCWPlaybackSnapshot(
            track: track,
            isPlaying: engine.isPlaying,
            position: engine.position,
            timestamp: Date(),
            shuffleEnabled: engine.shuffleEnabled,
            repeatMode: engine.repeatMode,
            playbackRevision: (snapshot?.playbackRevision ?? 0) &+ 1,
            queueRevision: (snapshot?.queueRevision ?? 0) &+ 1,
            sourceDeviceName: "This Apple Watch",
            sourceDeviceKind: "Apple Watch",
            playbackMode: .independent,
            isLiked: localLiked,
            volume: engine.volume,
            djEnabled: false,
            smartShuffleEnabled: false
        )
        position = engine.position
        companionUnavailable = false

        // Mirror the remaining queue for the Queue screen.
        var upcoming: [LCWTrackSnapshot] = []
        var history: [LCWTrackSnapshot] = []
        if !engine.order.isEmpty {
            let current = engine.currentOrderCursor
            for orderIndex in engine.order[(current + 1)...] {
                upcoming.append(engine.queue[orderIndex].track)
            }
            for orderIndex in engine.order[..<current] {
                history.append(engine.queue[orderIndex].track)
            }
        }
        queue = LCWQueueSnapshot(
            revision: (queue?.revision ?? 0) &+ 1,
            currentTrackID: item.songID,
            upcoming: upcoming,
            history: history,
            shuffleEnabled: engine.shuffleEnabled
        )
    }

    // MARK: Commands

    func toggle() {
        if isIndependent {
            engine.toggle()
            return
        }
        // Use the authoritative snapshot, not `isPlaying`: that property is
        // false while the iPhone is unreachable, which sent `.play` instead of
        // `.pause` and made the button look like it did nothing.
        dispatch(snapshot?.isPlaying == true ? .pause : .play)
    }

    func next() {
        if isIndependent {
            engine.next()
            return
        }
        dispatch(.next)
    }

    func previous() {
        if isIndependent {
            engine.previous()
            return
        }
        dispatch(.previous)
    }

    /// Stops local watch playback when the music moves back to the iPhone.
    func stopLocal() {
        engine.stop()
        mirrorLocalState()
    }

    func seek(to seconds: Double) {
        if isIndependent {
            engine.seek(to: seconds)
            return
        }
        let clamped = max(0, min(duration > 0 ? duration : seconds, seconds))
        position = clamped
        dispatch(.seek(clamped))
    }

    func setShuffle(_ enabled: Bool) {
        if isIndependent {
            engine.setShuffle(enabled)
            return
        }
        snapshot?.shuffleEnabled = enabled
        dispatch(.setShuffle(enabled))
    }

    func setRepeat(_ mode: LCWRepeatMode) {
        if isIndependent {
            engine.setRepeat(mode)
            return
        }
        snapshot?.repeatMode = mode
        dispatch(.setRepeat(mode))
    }

    func setLiked(_ liked: Bool) {
        LWHaptics.success()
        setLikedLocally(liked)
        if playbackMode == .independent {
            guard let songID = snapshot?.track?.id else { return }
            likeOverrides[songID] = liked
            onLocalFavoriteToggle?(songID, liked)
            return
        }
        if isIndependent, let songID = snapshot?.track?.id {
            likeOverrides[songID] = liked
            onLocalFavoriteToggle?(songID, liked)
            return
        }
        onCommand?(.setLiked(liked))
    }

    func setVolume(_ value: Double) {
        let clamped = max(0, min(1, value))
        localVolume = clamped
        if isIndependent || engine.isActive {
            // Local watch playback: apply directly to the watch audio player.
            engine.setVolume(clamped)
            snapshot?.volume = clamped
            return
        }
        snapshot?.volume = clamped
        if playbackMode != .independent || snapshot != nil {
            dispatch(.setVolume(clamped))
        }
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
        // Companion transport controls must work even when the watch is set to
        // Independent Playback: when the iPhone is playing, the watch shows its
        // snapshot and its Now Playing buttons control that playback. The
        // coordinator blocks starting new iPhone playback in Independent mode.
        lastCommandError = nil
        onCommand?(command)
    }
}

enum LWIndependentPlaybackError: LocalizedError {
    case notAvailable
    case audioSessionFailed

    var errorDescription: String? {
        switch self {
        case .notAvailable:
            return "This song is not downloaded on this Apple Watch."
        case .audioSessionFailed:
            return "The audio session could not be started."
        }
    }
}
