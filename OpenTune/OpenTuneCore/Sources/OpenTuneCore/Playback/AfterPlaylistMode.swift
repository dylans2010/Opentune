import Foundation

/// What plays when a playlist finishes and autoplay continues.
///
/// The existing autoplay toggle stays the master on/off for automatic
/// continuation; this only chooses *what* happens when autoplay continues:
/// `recommended` feeds the queue from the recommendations system,
/// `repeatPlaylist` restarts the playlist that just finished.
///
/// Default is `.recommended` (Dylan's decision, 2026-12-03) for new installs
/// and users who never touched the setting. One-line flip: change
/// `defaultMode` below.
public enum AfterPlaylistMode: String, Codable, CaseIterable, Sendable {
    case recommended
    case repeatPlaylist

    public static let defaultMode: AfterPlaylistMode = .recommended

    public static let userDefaultsKey = "player.afterPlaylist"

    /// The effective repeat mode for automatic transitions (gapless, crossfade,
    /// and natural end-of-track advancement).
    ///
    /// When `recommended` is selected and playback is at the end of the queue,
    /// `RepeatMode.all` is suppressed to `.off` so the player never silently
    /// wraps back to track 0 instead of playing recommended songs. `RepeatMode.one`
    /// is always honoured because the listener explicitly asked to loop the
    /// current song.
    public func automaticRepeatMode(from repeatMode: RepeatMode, atQueueEnd: Bool) -> RepeatMode {
        if self == .recommended, atQueueEnd, repeatMode == .all {
            return .off
        }
        return repeatMode
    }

    /// Whether automatic playback should prefetch / extend the queue with
    /// recommendations when the current track is the last item in the queue.
    public func shouldExtendWithRecommendations(
        autoplay: Bool,
        repeatMode: RepeatMode,
        atQueueEnd: Bool,
        hasLivePlaylistRun: Bool
    ) -> Bool {
        guard autoplay, atQueueEnd else { return false }
        let effectiveRepeat = automaticRepeatMode(from: repeatMode, atQueueEnd: atQueueEnd)
        guard effectiveRepeat == .off else { return false }
        if self == .repeatPlaylist, hasLivePlaylistRun {
            return false
        }
        return true
    }

    public static var current: AfterPlaylistMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: userDefaultsKey) else { return defaultMode }
            return AfterPlaylistMode(rawValue: raw) ?? defaultMode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey) }
    }
}
