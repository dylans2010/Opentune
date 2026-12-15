#if canImport(ActivityKit)
import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct LyricsActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var title: String?
        var artist: String?
        var videoId: String?
        var isPlaying: Bool
        var positionSeconds: Double
        var durationSeconds: Double
        var positionUpdatedAt: Date
        var currentLine: String?
        var nextLine: String?
        var artworkFile: String?
        var artworkRGB: LiveActivityRGB?
        /// True while the app itself is suspended/backgrounded — the widget
        /// renders statically (no timers or transitions) until it resumes.
        var appSuspended: Bool
        var settings: LyricsLiveActivitySettings
    }
}
#endif
