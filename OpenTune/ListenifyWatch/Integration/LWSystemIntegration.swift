import AppIntents
import Foundation
import WatchKit

/// Siri and Shortcuts integration for Listenify on Apple Watch.
enum LWIntentRunner {
    @MainActor
    static func playLibrary(shuffle: Bool) -> String {
        let app = LWAppCoordinator.shared
        guard let first = app.library.tracks.first else {
            return "Your Listenify library is empty. Sync from your iPhone first."
        }
        if shuffle {
            app.playback.setShuffle(true)
        }
        app.playSong(songID: first.track.id)
        if app.playback.isIndependent {
            return "Playing \(first.track.title) on your Apple Watch."
        }
        return "Opening \(first.track.title). Download songs to listen without your iPhone."
    }

    @MainActor
    static func togglePlayback() -> String {
        let app = LWAppCoordinator.shared
        app.playback.toggle()
        return app.playback.isPlaying ? "Playing." : "Paused."
    }

    @MainActor
    static func nowPlaying() -> String {
        guard let track = LWAppCoordinator.shared.playback.currentTrack else {
            return "Nothing is playing in Listenify."
        }
        return "\(track.title) by \(track.artist)."
    }
}

struct PlayListenifyLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Library on Watch"
    static let description = IntentDescription("Plays your synced Listenify library on Apple Watch.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await MainActor.run { LWIntentRunner.playLibrary(shuffle: false) }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ShuffleListenifyLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Shuffle Library on Watch"
    static let description = IntentDescription("Shuffles your synced Listenify library on Apple Watch.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await MainActor.run { LWIntentRunner.playLibrary(shuffle: true) }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ToggleListenifyPlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Play or Pause Listenify"
    static let description = IntentDescription("Toggles playback in Listenify on Apple Watch.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await MainActor.run { LWIntentRunner.togglePlayback() }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ListenifyNowPlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Playing in Listenify"
    static let description = IntentDescription("Reads the song playing in Listenify on Apple Watch.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await MainActor.run { LWIntentRunner.nowPlaying() }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ListenifyWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayListenifyLibraryIntent(),
            phrases: [
                "Play my library on \(.applicationName)",
                "Play music on \(.applicationName)",
            ],
            shortTitle: "Play Library",
            systemImageName: "play.circle.fill"
        )
        AppShortcut(
            intent: ShuffleListenifyLibraryIntent(),
            phrases: [
                "Shuffle my library on \(.applicationName)",
                "Shuffle music on \(.applicationName)",
            ],
            shortTitle: "Shuffle Library",
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: ToggleListenifyPlaybackIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Resume \(.applicationName)",
            ],
            shortTitle: "Play or Pause",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: ListenifyNowPlayingIntent(),
            phrases: [
                "What's playing on \(.applicationName)",
            ],
            shortTitle: "Now Playing",
            systemImageName: "music.note"
        )
    }
}

/// Schedules and handles `WKApplicationRefreshBackgroundTask` so synchronization
/// also catches up when the watch app is not on screen.
enum LWBackgroundRefresh {
    static let taskUserInfoKey = "listenify.sync.refresh"

    /// Full sync check every 12 hours, matching the iPhone schedule.
    static let interval: TimeInterval = 12 * 60 * 60

    @MainActor
    static func scheduleNext() {
        let date = Date().addingTimeInterval(interval)
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: date, userInfo: nil) { _ in }
    }

    @MainActor
    static func runSyncCheck() {
        let app = LWAppCoordinator.shared
        app.start()
        app.engine.handleBackgroundRefresh()
        app.requestPlaybackSnapshot()
        scheduleNext()
    }
}

/// Shared defaults for the watch widget extension. Written by the app, read by
/// the complication and Smart Stack widget.
enum LWWidgetSharedStore {
    static let suiteName = "group.com.opentune.ios"

    static func write(songCount: Int, playlistCount: Int, title: String, artist: String, isPlaying: Bool) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defaults.set(songCount, forKey: "watch.widget.songCount")
        defaults.set(playlistCount, forKey: "watch.widget.playlistCount")
        defaults.set(title, forKey: "watch.widget.title")
        defaults.set(artist, forKey: "watch.widget.artist")
        defaults.set(isPlaying, forKey: "watch.widget.isPlaying")
    }

    static func read() -> (songCount: Int, playlistCount: Int, title: String, artist: String, isPlaying: Bool) {
        let defaults = UserDefaults(suiteName: suiteName)
        return (
            defaults?.integer(forKey: "watch.widget.songCount") ?? 0,
            defaults?.integer(forKey: "watch.widget.playlistCount") ?? 0,
            defaults?.string(forKey: "watch.widget.title") ?? "",
            defaults?.string(forKey: "watch.widget.artist") ?? "",
            defaults?.bool(forKey: "watch.widget.isPlaying") ?? false
        )
    }
}
