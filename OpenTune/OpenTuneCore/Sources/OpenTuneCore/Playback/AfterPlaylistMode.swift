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

    public func automaticRepeatMode(from repeatMode: RepeatMode, atQueueEnd: Bool) -> RepeatMode {
        self == .recommended && atQueueEnd ? .off : repeatMode
    }

    public static var current: AfterPlaylistMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: userDefaultsKey) else { return defaultMode }
            return AfterPlaylistMode(rawValue: raw) ?? defaultMode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey) }
    }
}
