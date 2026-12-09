import AppIntents
import Foundation

enum SiriActionCategory: String, CaseIterable, Identifiable, Sendable {
    case playback, search, playlists, library, queue, smartShuffle, dj, recommendations
    case audioExperience, downloads, lyrics, rewind, radio, social, navigation, settings, workflows, musicRoutines

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .playback: "Playback"
        case .search: "Search"
        case .playlists: "Playlists"
        case .library: "Library"
        case .queue: "Queue"
        case .smartShuffle: "Smart Shuffle"
        case .dj: "DJ"
        case .recommendations: "Recommendations"
        case .audioExperience: "Audio Experience"
        case .downloads: "Downloads"
        case .lyrics: "Lyrics"
        case .rewind: "Rewind"
        case .radio: "Radio"
        case .social: "Social"
        case .navigation: "Navigation"
        case .settings: "Settings"
        case .workflows: "Workflows"
        case .musicRoutines: "Music Routines"
        }
    }

    var symbol: String {
        switch self {
        case .playback: "play.fill"
        case .search: "magnifyingglass"
        case .playlists: "music.note.list"
        case .library: "books.vertical"
        case .queue: "list.bullet"
        case .smartShuffle: "shuffle"
        case .dj: "sparkles"
        case .recommendations: "wand.and.stars"
        case .audioExperience: "waveform"
        case .downloads: "arrow.down.circle"
        case .lyrics: "quote.bubble"
        case .rewind: "clock.arrow.circlepath"
        case .radio: "dot.radiowaves.left.and.right"
        case .social: "person.2"
        case .navigation: "arrow.up.forward.app"
        case .settings: "gearshape"
        case .workflows: "point.3.connected.trianglepath.dotted"
        case .musicRoutines: "calendar.badge.clock"
        }
    }
}

/// Where the system can actually reach an action. Derived from the intent's conformances, not asserted.
enum SiriSystemExperience: String, CaseIterable, Identifiable, Sendable {
    /// A `ToolIntent`: Siri's model can choose and fill it in conversation (iOS 27 or later).
    case siriTool
    /// Adopts an Apple-defined schema that Siri and Apple Intelligence handle natively.
    case appleSchema
    /// Has an App Shortcut: a spoken phrase, a Spotlight tile and the Action button.
    case appShortcut
    /// Every App Intent is available as an action in the Shortcuts app and automations.
    case shortcuts
    /// Results or content that Spotlight can show.
    case spotlight

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .siriTool: "Siri (conversational)"
        case .appleSchema: "Siri and Apple Intelligence (Apple schema)"
        case .appShortcut: "App Shortcut phrase"
        case .shortcuts: "Shortcuts app"
        case .spotlight: "Spotlight"
        }
    }

    var symbol: String {
        switch self {
        case .siriTool: "apple.intelligence"
        case .appleSchema: "checkmark.seal"
        case .appShortcut: "mic"
        case .shortcuts: "square.2.layers.3d"
        case .spotlight: "magnifyingglass"
        }
    }
}

enum SiriExecutionMode: String, Sendable {
    /// Runs without opening the app.
    case background
    /// Opens Listenify to show the result.
    case foreground
}

/// An in-app action a person can try from the directory. It calls the same manager method the intent
/// calls, from inside the app. It is not a Siri execution.
enum SiriActionPreview: String, Sendable {
    case nowPlayingStatus, sleepTimerStatus, audioStatus, featureStatus, downloadStatus
    case libraryStatistics, listeningThisMonth, shuffleStatus, djStatus, lyricsAvailability

    var title: LocalizedStringResource {
        switch self {
        case .nowPlayingStatus: "Read what's playing"
        case .sleepTimerStatus: "Read the sleep timer"
        case .audioStatus: "Read the audio configuration"
        case .featureStatus: "Read feature status"
        case .downloadStatus: "Read download status"
        case .libraryStatistics: "Read library statistics"
        case .listeningThisMonth: "Read this month's listening"
        case .shuffleStatus: "Read the shuffle mode"
        case .djStatus: "Read the DJ status"
        case .lyricsAvailability: "Check for lyrics"
        }
    }
}

struct SiriActionParameter: Identifiable, Sendable {
    var id: String { name.key }
    let name: LocalizedStringResource
    let detail: LocalizedStringResource
    let isRequired: Bool

    static func required(_ name: LocalizedStringResource, _ detail: LocalizedStringResource) -> SiriActionParameter {
        SiriActionParameter(name: name, detail: detail, isRequired: true)
    }

    static func optional(_ name: LocalizedStringResource, _ detail: LocalizedStringResource) -> SiriActionParameter {
        SiriActionParameter(name: name, detail: detail, isRequired: false)
    }
}

struct SiriFeatureRequirement: Identifiable, Sendable {
    var id: String { flag }
    let flag: String
    let name: LocalizedStringResource
}

/// Application-level metadata for one implemented App Intent. Title and description come from the
/// intent type itself, so the directory can never describe an action differently from the system.
struct SiriActionDescriptor: Identifiable, Sendable {
    /// The intent's type name: the identifier the system, Shortcuts and diagnostics all use.
    let id: String
    let title: LocalizedStringResource
    let summary: LocalizedStringResource
    let category: SiriActionCategory
    let symbol: String
    let examples: [LocalizedStringResource]
    let parameters: [SiriActionParameter]
    let contentTypes: [LocalizedStringResource]
    let features: [SiriFeatureRequirement]
    let execution: SiriExecutionMode
    let requiresConfirmation: Bool
    let requiresAccount: Bool
    let isTool: Bool
    let schema: String?
    let minimumOS: String
    let keywords: [String]
    let preview: SiriActionPreview?

    init<Intent: AppIntent>(
        _ intent: Intent.Type,
        _ category: SiriActionCategory,
        _ symbol: String,
        examples: [LocalizedStringResource],
        parameters: [SiriActionParameter] = [],
        content: [LocalizedStringResource] = [],
        features: [SiriFeatureRequirement] = [],
        foreground: Bool = false,
        confirmation: Bool = false,
        account: Bool = false,
        schema: String? = nil,
        minimumOS: String = "27.0",
        keywords: [String] = [],
        preview: SiriActionPreview? = nil
    ) {
        id = String(describing: intent)
        title = intent.title
        summary = intent.description?.descriptionText ?? intent.title
        self.category = category
        self.symbol = symbol
        self.examples = examples
        self.parameters = parameters
        contentTypes = content
        self.features = features
        execution = foreground ? .foreground : .background
        requiresConfirmation = confirmation
        requiresAccount = account
        // ToolIntent is not present in the Xcode 27.0 SDK this project builds with.
        // The same intents remain available as regular App Intents and App Shortcuts.
        isTool = false
        self.schema = schema
        self.minimumOS = minimumOS
        self.keywords = keywords
        self.preview = preview
    }

    var isAvailableOnThisOS: Bool {
        let parts = minimumOS.split(separator: ".").compactMap { Int($0) }
        let version = OperatingSystemVersion(
            majorVersion: parts.first ?? 0, minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: 0
        )
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(version)
    }
}

/// An App Intent that carries its own directory entry.
protocol SiriCataloguedIntent: AppIntent {
    static var catalog: SiriActionDescriptor { get }
}

extension SiriFeatureRequirement {
    static let playlists = SiriFeatureRequirement(flag: FeatureFlags.playlists, name: "Playlists")
    static let likedSongs = SiriFeatureRequirement(flag: FeatureFlags.likedSongs, name: "Liked Songs")
    static let queue = SiriFeatureRequirement(flag: FeatureFlags.queue, name: "Queue")
    static let smartShuffle = SiriFeatureRequirement(flag: FeatureFlags.smartShuffle, name: "Smart Shuffle")
    static let dj = SiriFeatureRequirement(flag: FeatureFlags.dj, name: "DJ")
    static let djVoice = SiriFeatureRequirement(flag: FeatureFlags.djVoice, name: "DJ Voice")
    static let recommendations = SiriFeatureRequirement(flag: FeatureFlags.recommendations, name: "Recommendations")
    static let rediscover = SiriFeatureRequirement(flag: FeatureFlags.rediscover, name: "Rediscover")
    static let moodStations = SiriFeatureRequirement(flag: FeatureFlags.moodStations, name: "Mood Stations")
    static let generatePlaylist = SiriFeatureRequirement(flag: FeatureFlags.generatePlaylist, name: "Generate Playlist")
    static let audioEffects = SiriFeatureRequirement(flag: FeatureFlags.audioEffects, name: "Audio Effects")
    static let transitions = SiriFeatureRequirement(flag: FeatureFlags.transitions, name: "AutoMix")
    static let audioExperience = SiriFeatureRequirement(flag: FeatureFlags.audioExperienceService, name: "Audio Experience")
    static let downloads = SiriFeatureRequirement(flag: FeatureFlags.downloads, name: "Downloads")
    static let lyrics = SiriFeatureRequirement(flag: FeatureFlags.lyrics, name: "Lyrics")
    static let sing = SiriFeatureRequirement(flag: FeatureFlags.sing, name: "Sing")
    static let statistics = SiriFeatureRequirement(flag: FeatureFlags.listeningStatistics, name: "Rewind")
    static let radio = SiriFeatureRequirement(flag: FeatureFlags.radio, name: "Radio")
    static let sleepTimer = SiriFeatureRequirement(flag: FeatureFlags.sleepTimer, name: "Sleep Timer")
    static let playbackSpeed = SiriFeatureRequirement(flag: FeatureFlags.playbackSpeed, name: "Playback Speed")
    static let social = SiriFeatureRequirement(flag: FeatureFlags.socialFeatures, name: "Social")
    static let presence = SiriFeatureRequirement(flag: FeatureFlags.socialPresence, name: "Listening Status")
    static let search = SiriFeatureRequirement(flag: FeatureFlags.search, name: "Search")
}
