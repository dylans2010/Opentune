import Foundation

public enum AfterPlaylistMode: String, Codable, CaseIterable, Sendable {
    case recommended
    case repeatPlaylist

    public static let defaultMode: AfterPlaylistMode = .recommended

    public static let userDefaultsKey = "player.afterPlaylist"

    public func automaticRepeatMode(from repeatMode: RepeatMode, atQueueEnd: Bool) -> RepeatMode {
        if self == .recommended, atQueueEnd, repeatMode == .all {
            return .off
        }
        return repeatMode
    }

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
