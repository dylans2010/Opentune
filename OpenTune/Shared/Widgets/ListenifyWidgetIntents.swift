import AppIntents
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

enum ListenifyWidgetAction: String, AppEnum, CaseIterable, Sendable {
    case shuffleLibrary
    case playFavorites
    case playRecentlyPlayed
    case playDownloads
    case playMostPlayed
    case startDJ
    case stopDJ
    case surpriseMe
    case likeCurrentSong
    case startRadioFromCurrent
    case sleepTimer15
    case sleepTimer30
    case sleepTimer60

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Widget Action"

    static let caseDisplayRepresentations: [ListenifyWidgetAction: DisplayRepresentation] = [
        .shuffleLibrary: "Shuffle Library",
        .playFavorites: "Play Liked Songs",
        .playRecentlyPlayed: "Play Recently Played",
        .playDownloads: "Play Downloads",
        .playMostPlayed: "Play Most Played",
        .startDJ: "Start DJ",
        .stopDJ: "Stop DJ",
        .surpriseMe: "Surprise Me",
        .likeCurrentSong: "Like Current Song",
        .startRadioFromCurrent: "Start Radio from Current Song",
        .sleepTimer15: "Sleep in 15 Minutes",
        .sleepTimer30: "Sleep in 30 Minutes",
        .sleepTimer60: "Sleep in 60 Minutes",
    ]

    var displayTitle: String {
        switch self {
        case .shuffleLibrary: return String(localized: "Shuffle Library")
        case .playFavorites: return String(localized: "Play Liked Songs")
        case .playRecentlyPlayed: return String(localized: "Play Recently Played")
        case .playDownloads: return String(localized: "Play Downloads")
        case .playMostPlayed: return String(localized: "Play Most Played")
        case .startDJ: return String(localized: "Start DJ")
        case .stopDJ: return String(localized: "Stop DJ")
        case .surpriseMe: return String(localized: "Surprise Me")
        case .likeCurrentSong: return String(localized: "Like Current Song")
        case .startRadioFromCurrent: return String(localized: "Start Radio")
        case .sleepTimer15: return String(localized: "Sleep in 15 min")
        case .sleepTimer30: return String(localized: "Sleep in 30 min")
        case .sleepTimer60: return String(localized: "Sleep in 60 min")
        }
    }
}

/// Implemented by the app so widget buttons act on the real playback engine.
@MainActor
protocol ListenifyWidgetActionHandling: AnyObject {
    func performWidgetAction(_ action: ListenifyWidgetAction) async -> Bool
}

@MainActor
enum ListenifyWidgetActionRegistry {
    static weak var handler: (any ListenifyWidgetActionHandling)?

    /// Widget intents can fire before the app finishes attaching its playback
    /// handler; wait briefly, then run the action exactly once.
    static func perform(_ action: ListenifyWidgetAction) async -> Bool {
        for _ in 0..<40 {
            if let handler { return await handler.performWidgetAction(action) }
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

    init() {
        action = .shuffleLibrary
    }

    init(action: ListenifyWidgetAction) {
        self.action = action
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await ListenifyWidgetActionRegistry.perform(action) else { throw ListenifyWidgetIntentError.unavailable }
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
