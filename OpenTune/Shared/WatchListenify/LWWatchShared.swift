import AppIntents
import Foundation

extension Notification.Name {
    /// Posted inside the app when a widget or control queues a request.
    static let lwWidgetRequest = Notification.Name("com.listenify.watch.widget.request")
    /// Posted inside the app after a widget or control asks for a screen.
    static let lwOpenWatchDestination = Notification.Name("com.listenify.watch.openDestination")
}

/// What a Listenify watch-face complication shows and does when tapped.
enum LWWidgetDisplay: String, AppEnum, CaseIterable, Sendable {
    case nowPlaying
    case playPause
    case shuffle
    case playLibrary
    case shuffleLibrary
    case library
    case search
    case downloads
    case queue
    case dj

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Widget"
    static let caseDisplayRepresentations: [LWWidgetDisplay: DisplayRepresentation] = [
        .nowPlaying: "Now Playing",
        .playPause: "Play / Pause",
        .shuffle: "Shuffle",
        .playLibrary: "Play Library",
        .shuffleLibrary: "Shuffle Library",
        .library: "Library",
        .search: "Search",
        .downloads: "Downloads",
        .queue: "Queue",
        .dj: "DJ",
    ]

    var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .playPause: return "Play / Pause"
        case .shuffle: return "Shuffle"
        case .playLibrary: return "Play Library"
        case .shuffleLibrary: return "Shuffle Library"
        case .library: return "Library"
        case .search: return "Search"
        case .downloads: return "Downloads"
        case .queue: return "Queue"
        case .dj: return "DJ"
        }
    }

    var shortTitle: String {
        switch self {
        case .nowPlaying: return "Playing"
        case .playPause: return "Play"
        case .shuffle: return "Shuffle"
        case .playLibrary: return "Library"
        case .shuffleLibrary: return "Shuffle"
        case .library: return "Songs"
        case .search: return "Search"
        case .downloads: return "Offline"
        case .queue: return "Queue"
        case .dj: return "DJ"
        }
    }

    var systemImage: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .playPause: return "playpause.fill"
        case .shuffle: return "shuffle"
        case .playLibrary: return "play.circle.fill"
        case .shuffleLibrary: return "shuffle"
        case .library: return "music.note.list"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .queue: return "list.bullet"
        case .dj: return "dot.radiowaves.left.and.right"
        }
    }

    var deepLinkPath: String {
        switch self {
        case .nowPlaying: return "now-playing"
        case .playPause: return "play-pause"
        case .shuffle: return "shuffle"
        case .playLibrary: return "play-library"
        case .shuffleLibrary: return "shuffle-library"
        case .library: return "library"
        case .search: return "search"
        case .downloads: return "downloads"
        case .queue: return "queue"
        case .dj: return "dj"
        }
    }

    var deepLinkURL: URL {
        URL(string: "listenify://watch/\(deepLinkPath)") ?? URL(string: "listenify://watch/now-playing")!
    }
}

/// Actions a Control Center control or complication can run on Apple Watch.
enum LWWidgetCommand: String, AppEnum, CaseIterable, Sendable {
    case playPause = "play-pause"
    case nextTrack = "next"
    case previousTrack = "previous"
    case toggleShuffle = "shuffle"
    case playLibrary = "play-library"
    case shuffleLibrary = "shuffle-library"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Control"
    static let caseDisplayRepresentations: [LWWidgetCommand: DisplayRepresentation] = [
        .playPause: "Play / Pause",
        .nextTrack: "Next Song",
        .previousTrack: "Previous Song",
        .toggleShuffle: "Shuffle",
        .playLibrary: "Play Library",
        .shuffleLibrary: "Shuffle Library",
    ]

    var title: String {
        switch self {
        case .playPause: return "Play / Pause"
        case .nextTrack: return "Next Song"
        case .previousTrack: return "Previous Song"
        case .toggleShuffle: return "Shuffle"
        case .playLibrary: return "Play Library"
        case .shuffleLibrary: return "Shuffle Library"
        }
    }

    var systemImage: String {
        switch self {
        case .playPause: return "playpause.fill"
        case .nextTrack: return "forward.end.fill"
        case .previousTrack: return "backward.end.fill"
        case .toggleShuffle: return "shuffle"
        case .playLibrary: return "play.circle.fill"
        case .shuffleLibrary: return "shuffle"
        }
    }
}

/// Screens a complication or control can open right on Apple Watch.
enum LWWidgetDestination: String, AppEnum, CaseIterable, Sendable {
    case nowPlaying = "now-playing"
    case library = "library"
    case search = "search"
    case downloads = "downloads"
    case queue = "queue"
    case dj = "dj"
    case lyrics = "lyrics"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Screen"
    static let caseDisplayRepresentations: [LWWidgetDestination: DisplayRepresentation] = [
        .nowPlaying: "Now Playing",
        .library: "Library",
        .search: "Search",
        .downloads: "Downloads",
        .queue: "Queue",
        .dj: "DJ",
        .lyrics: "Lyrics",
    ]

    var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .library: return "Library"
        case .search: return "Search"
        case .downloads: return "Downloads"
        case .queue: return "Queue"
        case .dj: return "DJ"
        case .lyrics: return "Lyrics"
        }
    }

    var systemImage: String {
        switch self {
        case .nowPlaying: return "play.rectangle"
        case .library: return "music.note.list"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .queue: return "list.bullet"
        case .dj: return "dot.radiowaves.left.and.right"
        case .lyrics: return "quote.bubble"
        }
    }
}

/// Control widget kinds, shared so the Watch app can refresh their state.
enum LWWatchControlKind {
    static let playPause = "com.opentune.ios.watch.controls.playPause"
    static let nextTrack = "com.opentune.ios.watch.controls.nextTrack"
    static let previousTrack = "com.opentune.ios.watch.controls.previousTrack"
    static let shuffle = "com.opentune.ios.watch.controls.shuffle"
    static let playLibrary = "com.opentune.ios.watch.controls.playLibrary"
    static let shuffleLibrary = "com.opentune.ios.watch.controls.shuffleLibrary"
    static let nowPlaying = "com.opentune.ios.watch.controls.nowPlaying"
    static let search = "com.opentune.ios.watch.controls.search"

    static let all = [
        playPause, nextTrack, previousTrack, shuffle,
        playLibrary, shuffleLibrary, nowPlaying, search,
    ]
}

struct LWWidgetSnapshot: Sendable {
    var songCount: Int
    var playlistCount: Int
    var title: String
    var artist: String
    var isPlaying: Bool
    var shuffleEnabled: Bool
}

/// App-group snapshot and pending-request queue shared by the Watch app and
/// its widget extension. Requests let controls act even when the extension
/// handles the intent before the Watch app is running.
enum LWWidgetSharedStore {
    static let suiteName = "group.com.opentune.ios"

    private static let songCountKey = "watch.widget.songCount"
    private static let playlistCountKey = "watch.widget.playlistCount"
    private static let titleKey = "watch.widget.title"
    private static let artistKey = "watch.widget.artist"
    private static let isPlayingKey = "watch.widget.isPlaying"
    private static let shuffleKey = "watch.widget.shuffleEnabled"
    private static let pendingCommandKey = "watch.widget.pendingCommand"
    private static let pendingDestinationKey = "watch.widget.pendingDestination"
    private static let pendingDateKey = "watch.widget.pendingDate"
    private static let pendingLifetime: TimeInterval = 20

    private static func defaults() -> UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    static func write(
        songCount: Int,
        playlistCount: Int,
        title: String,
        artist: String,
        isPlaying: Bool,
        shuffleEnabled: Bool = false
    ) {
        guard let defaults = defaults() else { return }
        defaults.set(songCount, forKey: songCountKey)
        defaults.set(playlistCount, forKey: playlistCountKey)
        defaults.set(title, forKey: titleKey)
        defaults.set(artist, forKey: artistKey)
        defaults.set(isPlaying, forKey: isPlayingKey)
        defaults.set(shuffleEnabled, forKey: shuffleKey)
    }

    static func read() -> LWWidgetSnapshot {
        let defaults = defaults()
        return LWWidgetSnapshot(
            songCount: defaults?.integer(forKey: songCountKey) ?? 0,
            playlistCount: defaults?.integer(forKey: playlistCountKey) ?? 0,
            title: defaults?.string(forKey: titleKey) ?? "",
            artist: defaults?.string(forKey: artistKey) ?? "",
            isPlaying: defaults?.bool(forKey: isPlayingKey) ?? false,
            shuffleEnabled: defaults?.bool(forKey: shuffleKey) ?? false
        )
    }

    static func enqueue(command: LWWidgetCommand) {
        guard let defaults = defaults() else { return }
        defaults.set(command.rawValue, forKey: pendingCommandKey)
        defaults.removeObject(forKey: pendingDestinationKey)
        defaults.set(Date(), forKey: pendingDateKey)
        NotificationCenter.default.post(name: .lwWidgetRequest, object: nil)
    }

    static func enqueue(destination: LWWidgetDestination) {
        guard let defaults = defaults() else { return }
        defaults.set(destination.rawValue, forKey: pendingDestinationKey)
        defaults.removeObject(forKey: pendingCommandKey)
        defaults.set(Date(), forKey: pendingDateKey)
        NotificationCenter.default.post(name: .lwWidgetRequest, object: nil)
    }

    static func takePendingCommand() -> LWWidgetCommand? {
        guard let defaults = defaults(),
              let raw = defaults.string(forKey: pendingCommandKey) else { return nil }
        defaults.removeObject(forKey: pendingCommandKey)
        guard isFresh(defaults) else { return nil }
        return LWWidgetCommand(rawValue: raw)
    }

    static func takePendingDestination() -> LWWidgetDestination? {
        guard let defaults = defaults(),
              let raw = defaults.string(forKey: pendingDestinationKey) else { return nil }
        defaults.removeObject(forKey: pendingDestinationKey)
        guard isFresh(defaults) else { return nil }
        return LWWidgetDestination(rawValue: raw)
    }

    private static func isFresh(_ defaults: UserDefaults) -> Bool {
        if let date = defaults.object(forKey: pendingDateKey) as? Date {
            return Date().timeIntervalSince(date) <= pendingLifetime
        }
        return true
    }
}

struct LWWidgetCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Listenify Control"
    static let description = IntentDescription("Runs a Listenify control on Apple Watch.")
    static let openAppWhenRun = true

    @Parameter(title: "Control", default: .playPause)
    var command: LWWidgetCommand

    init() {
        command = .playPause
    }

    init(command: LWWidgetCommand) {
        self.command = command
    }

    func perform() async throws -> some IntentResult {
        LWWidgetSharedStore.enqueue(command: command)
        return .result()
    }
}

struct LWWidgetNavigationIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Listenify"
    static let description = IntentDescription("Opens a Listenify screen on Apple Watch.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", default: .nowPlaying)
    var destination: LWWidgetDestination

    init() {
        destination = .nowPlaying
    }

    init(destination: LWWidgetDestination) {
        self.destination = destination
    }

    func perform() async throws -> some IntentResult {
        LWWidgetSharedStore.enqueue(destination: destination)
        return .result()
    }
}

@available(watchOS 10.0, *)
struct LWWatchWidgetConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Listenify Widget"
    static let description = IntentDescription("Choose what the Listenify watch face complication shows.")

    @Parameter(title: "Show", default: .nowPlaying)
    var display: LWWidgetDisplay

    init() {
        display = .nowPlaying
    }

    init(display: LWWidgetDisplay) {
        self.display = display
    }
}
