import AppIntents
import Foundation

struct NowPlayingConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Now Playing Options"
    static let description = IntentDescription("Choose what the Now Playing widget shows.")

    @Parameter(title: "Show Artwork", default: true)
    var showArtwork: Bool

    @Parameter(title: "Show Controls", default: true)
    var showControls: Bool

    @Parameter(title: "Show Progress", default: true)
    var showProgress: Bool

    @Parameter(title: "Show Like Button", default: true)
    var showLikeButton: Bool

    @Parameter(title: "Show Up Next", default: true)
    var showUpNext: Bool

    init() {}
}

/// Shared by the Up Next, Recently Played and Liked Songs list widgets.
struct SongListConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Song List Options"
    static let description = IntentDescription("Choose what the song list widget shows.")

    @Parameter(title: "Show Header", default: true)
    var showHeader: Bool

    @Parameter(title: "Show Artwork", default: true)
    var showArtwork: Bool

    init() {}
}

struct QuickActionsConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Quick Actions"
    static let description = IntentDescription("Choose which action each slot performs.")

    @Parameter(title: "Action 1", default: .resumePlayback)
    var action1: ListenifyWidgetAction

    @Parameter(title: "Action 2", default: .shuffleLibrary)
    var action2: ListenifyWidgetAction

    @Parameter(title: "Action 3", default: .playFavorites)
    var action3: ListenifyWidgetAction

    @Parameter(title: "Action 4", default: .startDJ)
    var action4: ListenifyWidgetAction

    @Parameter(title: "Action 5", default: .surpriseMe)
    var action5: ListenifyWidgetAction

    @Parameter(title: "Action 6", default: .openSearch)
    var action6: ListenifyWidgetAction

    var actions: [ListenifyWidgetAction] {
        [action1, action2, action3, action4, action5, action6]
    }

    init() {}
}

struct StatsConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Stats Options"
    static let description = IntentDescription("Choose which numbers the stats widget shows.")

    @Parameter(title: "Show Streak", default: true)
    var showStreak: Bool

    @Parameter(title: "Show Total Time", default: true)
    var showTotal: Bool

    init() {}
}

struct TopTrackConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Top Track Options"
    static let description = IntentDescription("Choose what the Top Track widget shows.")

    @Parameter(title: "Show Artwork", default: true)
    var showArtwork: Bool

    @Parameter(title: "Show Play Count", default: true)
    var showPlays: Bool

    init() {}
}

struct DownloadsConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Downloads Options"
    static let description = IntentDescription("Choose what the Downloads widget shows.")

    @Parameter(title: "Show Storage Size", default: true)
    var showSize: Bool

    @Parameter(title: "Show Play Button", default: true)
    var showPlayButton: Bool

    init() {}
}

struct DJConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "DJ Options"
    static let description = IntentDescription("Choose which DJ direction the widget starts.")

    @Parameter(title: "DJ Mode", default: .forYou)
    var mode: SCDJMode

    init() {}
}

struct StreakConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Streak Options"
    static let description = IntentDescription("Choose what the streak widget shows.")

    @Parameter(title: "Show Best Streak", default: true)
    var showLongest: Bool

    init() {}
}

struct SurpriseConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Surprise Options"
    static let description = IntentDescription("Choose which DJ direction the roll uses.")

    @Parameter(title: "DJ Mode", default: .surprise)
    var mode: SCDJMode

    init() {}
}

enum WidgetOpenTarget: String, AppEnum, CaseIterable, Sendable {
    case search, nowPlaying, library, queue, statistics, liked

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Open Destination"

    static let caseDisplayRepresentations: [WidgetOpenTarget: DisplayRepresentation] = [
        .search: "Search",
        .nowPlaying: "Now Playing",
        .library: "Library",
        .queue: "Queue",
        .statistics: "Statistics",
        .liked: "Liked Songs",
    ]

    var deepLink: OpenTuneDeepLink {
        switch self {
        case .search: return .search(query: nil)
        case .nowPlaying: return .nowPlaying
        case .library: return .library
        case .queue: return .queue
        case .statistics: return .statistics
        case .liked: return .liked
        }
    }
}

struct SearchConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Search Options"
    static let description = IntentDescription("Choose where the widget opens.")

    @Parameter(title: "Open", default: .search)
    var target: WidgetOpenTarget

    init() {}
}

struct DailyNoteConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Daily Note Options"
    static let description = IntentDescription("Choose what the Daily Note widget shows.")

    @Parameter(title: "Show Time Range", default: true)
    var showRange: Bool

    init() {}
}
