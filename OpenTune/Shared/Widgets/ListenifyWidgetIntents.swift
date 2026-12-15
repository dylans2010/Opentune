import AppIntents
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

enum ListenifyWidgetAction: String, AppEnum, CaseIterable, Sendable {
    case playPause
    case resumePlayback
    case nextSong
    case previousSong
    case seekForward15
    case seekBackward15
    case toggleShuffle
    case toggleRepeat
    case shuffleLibrary
    case playFavorites
    case playRecentlyPlayed
    case playDownloads
    case playMostPlayed
    case playImported
    case startDJ
    case stopDJ
    case surpriseMe
    case likeCurrentSong
    case startRadioFromCurrent
    case sleepTimer15
    case sleepTimer30
    case sleepTimer60
    case openNowPlaying
    case openSearch
    case openLibrary
    case openStatistics
    case openQueue
    case openLiked

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Widget Action"

    static let caseDisplayRepresentations: [ListenifyWidgetAction: DisplayRepresentation] = [
        .playPause: "Play / Pause",
        .resumePlayback: "Resume Playback",
        .nextSong: "Next Song",
        .previousSong: "Previous Song",
        .seekForward15: "Skip Forward 15 Seconds",
        .seekBackward15: "Skip Back 15 Seconds",
        .toggleShuffle: "Toggle Shuffle",
        .toggleRepeat: "Cycle Repeat Mode",
        .shuffleLibrary: "Shuffle Library",
        .playFavorites: "Play Liked Songs",
        .playRecentlyPlayed: "Play Recently Played",
        .playDownloads: "Play Downloads",
        .playMostPlayed: "Play Most Played",
        .playImported: "Play Imported Music",
        .startDJ: "Start DJ",
        .stopDJ: "Stop DJ",
        .surpriseMe: "Surprise Me",
        .likeCurrentSong: "Like Current Song",
        .startRadioFromCurrent: "Start Radio from Current Song",
        .sleepTimer15: "Sleep in 15 Minutes",
        .sleepTimer30: "Sleep in 30 Minutes",
        .sleepTimer60: "Sleep in 60 Minutes",
        .openNowPlaying: "Open Now Playing",
        .openSearch: "Open Search",
        .openLibrary: "Open Library",
        .openStatistics: "Open Listening Statistics",
        .openQueue: "Open Queue",
        .openLiked: "Open Liked Songs",
    ]

    /// Navigation actions open the app at a screen; everything else runs in the background.
    var isNavigation: Bool {
        switch self {
        case .openNowPlaying, .openSearch, .openLibrary, .openStatistics, .openQueue, .openLiked:
            return true
        default:
            return false
        }
    }

    var deepLink: OpenTuneDeepLink? {
        switch self {
        case .openNowPlaying: return .nowPlaying
        case .openSearch: return .search(query: nil)
        case .openLibrary: return .library
        case .openStatistics: return .statistics
        case .openQueue: return .queue
        case .openLiked: return .liked
        default: return nil
        }
    }

    var displayTitle: String {
        switch self {
        case .playPause: return String(localized: "Play / Pause")
        case .resumePlayback: return String(localized: "Resume")
        case .nextSong: return String(localized: "Next")
        case .previousSong: return String(localized: "Back")
        case .seekForward15: return String(localized: "+15 s")
        case .seekBackward15: return String(localized: "−15 s")
        case .toggleShuffle: return String(localized: "Shuffle")
        case .toggleRepeat: return String(localized: "Repeat")
        case .shuffleLibrary: return String(localized: "Shuffle All")
        case .playFavorites: return String(localized: "Liked")
        case .playRecentlyPlayed: return String(localized: "Recents")
        case .playDownloads: return String(localized: "Downloads")
        case .playMostPlayed: return String(localized: "Top")
        case .playImported: return String(localized: "Imported")
        case .startDJ: return String(localized: "DJ")
        case .stopDJ: return String(localized: "Stop DJ")
        case .surpriseMe: return String(localized: "Surprise")
        case .likeCurrentSong: return String(localized: "Like")
        case .startRadioFromCurrent: return String(localized: "Radio")
        case .sleepTimer15: return String(localized: "Sleep 15")
        case .sleepTimer30: return String(localized: "Sleep 30")
        case .sleepTimer60: return String(localized: "Sleep 60")
        case .openNowPlaying: return String(localized: "Playing")
        case .openSearch: return String(localized: "Search")
        case .openLibrary: return String(localized: "Library")
        case .openStatistics: return String(localized: "Stats")
        case .openQueue: return String(localized: "Queue")
        case .openLiked: return String(localized: "Liked")
        }
    }

    var systemImage: String {
        switch self {
        case .playPause: return "playpause.fill"
        case .resumePlayback: return "play.fill"
        case .nextSong: return "forward.end.fill"
        case .previousSong: return "backward.end.fill"
        case .seekForward15: return "goforward.15"
        case .seekBackward15: return "gobackward.15"
        case .toggleShuffle, .shuffleLibrary: return "shuffle"
        case .toggleRepeat: return "repeat"
        case .playFavorites, .likeCurrentSong, .openLiked: return "heart.fill"
        case .playRecentlyPlayed: return "clock.arrow.circlepath"
        case .playDownloads: return "arrow.down.circle.fill"
        case .playMostPlayed: return "chart.bar.fill"
        case .playImported: return "square.and.arrow.down.fill"
        case .startDJ: return "dot.radiowaves.left.and.right"
        case .stopDJ: return "stop.circle.fill"
        case .surpriseMe: return "dice.fill"
        case .startRadioFromCurrent: return "antenna.radiowaves.left.and.right"
        case .sleepTimer15, .sleepTimer30, .sleepTimer60: return "moon.zzz.fill"
        case .openNowPlaying: return "play.rectangle.fill"
        case .openSearch: return "magnifyingglass"
        case .openLibrary: return "music.note.list"
        case .openStatistics: return "chart.xyaxis.line"
        case .openQueue: return "list.bullet"
        }
    }
}

/// Implemented by the app so widget buttons act on the real playback engine.
@MainActor
protocol ListenifyWidgetActionHandling: AnyObject {
    func performWidgetAction(_ action: ListenifyWidgetAction, djMode: SCDJMode) async -> Bool
}

@MainActor
enum ListenifyWidgetActionRegistry {
    static weak var handler: (any ListenifyWidgetActionHandling)?

    /// Widget intents can fire before the app finishes attaching its playback
    /// handler; wait briefly, then run the action exactly once.
    static func perform(_ action: ListenifyWidgetAction, djMode: SCDJMode = .forYou) async -> Bool {
        for _ in 0..<40 {
            if let handler { return await handler.performWidgetAction(action, djMode: djMode) }
            try? await Task.sleep(for: .milliseconds(75))
        }
        return false
    }
}

enum ListenifyWidgetIntentError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        String(localized: "Listenify isn't ready yet. Open Listenify once, then try again.")
    }
}

struct ListenifyWidgetActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Listenify Widget Action"
    static let description = IntentDescription("Runs a playback or library action in Listenify from a home or lock screen widget.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Action")
    var action: ListenifyWidgetAction

    @Parameter(title: "DJ Mode", default: .forYou)
    var djMode: SCDJMode

    init() {
        action = .shuffleLibrary
        djMode = .forYou
    }

    init(action: ListenifyWidgetAction, djMode: SCDJMode = .forYou) {
        self.action = action
        self.djMode = djMode
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await ListenifyWidgetActionRegistry.perform(action, djMode: djMode) else { throw ListenifyWidgetIntentError.unavailable }
        #if canImport(WidgetKit)
        for kind in ListenifyWidgetKind.all {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        #endif
        return .result()
    }
}

@available(iOS 17.0, *)
extension ListenifyWidgetActionIntent: AudioPlaybackIntent {}
