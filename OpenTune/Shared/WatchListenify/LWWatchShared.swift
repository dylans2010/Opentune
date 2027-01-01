import AppIntents
import Foundation
import SwiftUI

extension Notification.Name {
    /// Posted inside the app when a widget or control queues a request.
    static let lwWidgetRequest = Notification.Name("com.listenify.watch.widget.request")
    /// Posted inside the app after a widget or control asks for a screen.
    static let lwOpenWatchDestination = Notification.Name("com.listenify.watch.openDestination")
}

/// What a Listenify watch-face complication shows and does when tapped.
enum LWWidgetDisplay: String, AppEnum, CaseIterable, Sendable {
    case automatic
    case nowPlaying
    case playPause
    case shuffle
    case playLibrary
    case shuffleLibrary
    case library
    case favorites
    case recent
    case lyrics
    case radio
    case search
    case downloads
    case queue
    case dj
    case devices

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Widget"
    static let caseDisplayRepresentations: [LWWidgetDisplay: DisplayRepresentation] = [
        .automatic: "Follow Watch Face",
        .nowPlaying: "Now Playing",
        .playPause: "Play / Pause",
        .shuffle: "Shuffle",
        .playLibrary: "Play Library",
        .shuffleLibrary: "Shuffle Library",
        .library: "Library",
        .favorites: "Liked Songs",
        .recent: "Recently Played",
        .lyrics: "Lyrics",
        .radio: "Radio",
        .search: "Search",
        .downloads: "Downloads",
        .queue: "Queue",
        .dj: "DJ",
        .devices: "Devices",
    ]

    var title: String {
        switch self {
        case .automatic: return "Follow Watch Face"
        case .nowPlaying: return "Now Playing"
        case .playPause: return "Play / Pause"
        case .shuffle: return "Shuffle"
        case .playLibrary: return "Play Library"
        case .shuffleLibrary: return "Shuffle Library"
        case .library: return "Library"
        case .favorites: return "Liked Songs"
        case .recent: return "Recently Played"
        case .lyrics: return "Lyrics"
        case .radio: return "Radio"
        case .search: return "Search"
        case .downloads: return "Downloads"
        case .queue: return "Queue"
        case .dj: return "DJ"
        case .devices: return "Devices"
        }
    }

    var shortTitle: String {
        switch self {
        case .automatic: return "Auto"
        case .nowPlaying: return "Playing"
        case .playPause: return "Play"
        case .shuffle: return "Shuffle"
        case .playLibrary: return "Library"
        case .shuffleLibrary: return "Shuffle"
        case .library: return "Songs"
        case .favorites: return "Liked"
        case .recent: return "Recent"
        case .lyrics: return "Lyrics"
        case .radio: return "Radio"
        case .search: return "Search"
        case .downloads: return "Offline"
        case .queue: return "Queue"
        case .dj: return "DJ"
        case .devices: return "Devices"
        }
    }

    var systemImage: String {
        switch self {
        case .automatic: return "wand.and.stars"
        case .nowPlaying: return "music.note"
        case .playPause: return "playpause.fill"
        case .shuffle: return "shuffle"
        case .playLibrary: return "play.circle.fill"
        case .shuffleLibrary: return "shuffle"
        case .library: return "music.note.list"
        case .favorites: return "heart.fill"
        case .recent: return "clock.arrow.circlepath"
        case .lyrics: return "quote.bubble"
        case .radio: return "dot.radiowaves.left.and.right"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .queue: return "list.bullet"
        case .dj: return "waveform"
        case .devices: return "applewatch"
        }
    }

    var deepLinkPath: String {
        switch self {
        case .automatic: return "now-playing"
        case .nowPlaying: return "now-playing"
        case .playPause: return "play-pause"
        case .shuffle: return "shuffle"
        case .playLibrary: return "play-library"
        case .shuffleLibrary: return "shuffle-library"
        case .library: return "library"
        case .favorites: return "favorites"
        case .recent: return "recent"
        case .lyrics: return "lyrics"
        case .radio: return "radio"
        case .search: return "search"
        case .downloads: return "downloads"
        case .queue: return "queue"
        case .dj: return "dj"
        case .devices: return "devices"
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
    case favorites = "favorites"
    case recent = "recent"
    case search = "search"
    case downloads = "downloads"
    case queue = "queue"
    case dj = "dj"
    case lyrics = "lyrics"
    case radio = "radio"
    case devices = "devices"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Screen"
    static let caseDisplayRepresentations: [LWWidgetDestination: DisplayRepresentation] = [
        .nowPlaying: "Now Playing",
        .library: "Library",
        .favorites: "Liked Songs",
        .recent: "Recently Played",
        .search: "Search",
        .downloads: "Downloads",
        .queue: "Queue",
        .dj: "DJ",
        .lyrics: "Lyrics",
        .radio: "Radio",
        .devices: "Devices",
    ]

    var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .library: return "Library"
        case .favorites: return "Liked Songs"
        case .recent: return "Recently Played"
        case .search: return "Search"
        case .downloads: return "Downloads"
        case .queue: return "Queue"
        case .dj: return "DJ"
        case .lyrics: return "Lyrics"
        case .radio: return "Radio"
        case .devices: return "Devices"
        }
    }

    var systemImage: String {
        switch self {
        case .nowPlaying: return "play.rectangle"
        case .library: return "music.note.list"
        case .favorites: return "heart.fill"
        case .recent: return "clock.arrow.circlepath"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .queue: return "list.bullet"
        case .dj: return "dot.radiowaves.left.and.right"
        case .lyrics: return "quote.bubble"
        case .radio: return "dot.radiowaves.left.and.right"
        case .devices: return "applewatch"
        }
    }
}

/// Color themes for the Listenify complication and the watch app accent.
/// `.matchFace` tells a complication to use the face chosen on the watch app.
enum LWWatchFaceLook: String, AppEnum, CaseIterable, Sendable, Identifiable {
    case matchFace = "match-face"
    case aurora
    case midnight
    case sunset
    case rose
    case forest
    case ocean
    case gold
    case ice
    case lavender
    case ember
    case mint
    case cobalt
    case crimson
    case sand
    case mono
    case neon

    var id: String { rawValue }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Watch Face Colors"
    static let caseDisplayRepresentations: [LWWatchFaceLook: DisplayRepresentation] = [
        .matchFace: "Match Watch Face",
        .aurora: "Aurora",
        .midnight: "Midnight",
        .sunset: "Sunset",
        .rose: "Rose",
        .forest: "Forest",
        .ocean: "Ocean",
        .gold: "Gold",
        .ice: "Ice",
        .lavender: "Lavender",
        .ember: "Ember",
        .mint: "Mint",
        .cobalt: "Cobalt",
        .crimson: "Crimson",
        .sand: "Sand",
        .mono: "Mono",
        .neon: "Neon",
    ]

    var title: String {
        switch self {
        case .matchFace: return "Match Watch Face"
        case .aurora: return "Aurora"
        case .midnight: return "Midnight"
        case .sunset: return "Sunset"
        case .rose: return "Rose"
        case .forest: return "Forest"
        case .ocean: return "Ocean"
        case .gold: return "Gold"
        case .ice: return "Ice"
        case .lavender: return "Lavender"
        case .ember: return "Ember"
        case .mint: return "Mint"
        case .cobalt: return "Cobalt"
        case .crimson: return "Crimson"
        case .sand: return "Sand"
        case .mono: return "Mono"
        case .neon: return "Neon"
        }
    }

    /// Top-leading, middle and bottom-trailing gradient colors as 0xRRGGBB.
    var gradientHex: [UInt32] {
        switch self {
        case .matchFace, .aurora: return [0x5B3FD1, 0x247A8C, 0x121024]
        case .midnight: return [0x1B2A6B, 0x101B3B, 0x070A14]
        case .sunset: return [0xFF7A45, 0xB23A6B, 0x2A1230]
        case .rose: return [0xF472B6, 0xBE3A7A, 0x2A0E1C]
        case .forest: return [0x2E8B57, 0x145A4A, 0x07160F]
        case .ocean: return [0x1E90FF, 0x0B4F8A, 0x061426]
        case .gold: return [0xF6C453, 0xB07A1F, 0x241605]
        case .ice: return [0x9BD7FF, 0x4A8FC7, 0x0E1B2E]
        case .lavender: return [0xC4A5FF, 0x7A5AC8, 0x1A1230]
        case .ember: return [0xFF5A36, 0xA32016, 0x1E0705]
        case .mint: return [0x7AF2C0, 0x2FA58A, 0x07201A]
        case .cobalt: return [0x3B6BFF, 0x1B2FA8, 0x070B22]
        case .crimson: return [0xE63946, 0x8B1220, 0x22070A]
        case .sand: return [0xE8C99B, 0xA9824F, 0x241A0D]
        case .mono: return [0xD4D4D8, 0x6B6B75, 0x121216]
        case .neon: return [0x00E5FF, 0xFF2BD6, 0x120018]
        }
    }

    var accentHex: UInt32 { gradientHex.first ?? 0x8B5CF6 }
}

extension Color {
    init(lwHex hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

extension LWWatchFaceLook {
    var gradientColors: [Color] { gradientHex.map { Color(lwHex: $0) } }
    var accentColor: Color { Color(lwHex: accentHex) }
}

/// One of the many ready-made Listenify complication faces. Each face pairs a
/// screen with a color theme; the ID format is `<display>-<look>` so the
/// iPhone and the watch generate the same presets.
struct LWWatchFacePreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let display: LWWidgetDisplay
    let look: LWWatchFaceLook

    var symbol: String { display.systemImage }
    var detail: String { "\(display.title) in \(look.title) colors" }
}

enum LWWatchFaceCatalog {
    /// Screens that can be shown by a watch face preset (no auto or duplicate).
    static let displays: [LWWidgetDisplay] = [
        .nowPlaying, .playPause, .shuffle, .playLibrary, .shuffleLibrary,
        .library, .favorites, .recent, .lyrics, .radio, .search,
        .downloads, .queue, .dj, .devices,
    ]
    static let selectableLooks: [LWWatchFaceLook] = LWWatchFaceLook.allCases.filter { $0 != .matchFace }
    static let defaultLook: LWWatchFaceLook = .aurora
    static let defaultPresetID = presetID(display: .nowPlaying, look: .aurora)

    static func presetID(display: LWWidgetDisplay, look: LWWatchFaceLook) -> String {
        "\(display.rawValue)-\(look.rawValue)"
    }

    static func preset(display: LWWidgetDisplay, look: LWWatchFaceLook) -> LWWatchFacePreset {
        let resolvedDisplay: LWWidgetDisplay = display == .automatic ? .nowPlaying : display
        let resolvedLook: LWWatchFaceLook = look == .matchFace ? defaultLook : look
        return LWWatchFacePreset(
            id: presetID(display: resolvedDisplay, look: resolvedLook),
            name: "\(resolvedLook.title) \(resolvedDisplay.shortTitle)",
            display: resolvedDisplay,
            look: resolvedLook
        )
    }

    static func preset(id: String) -> LWWatchFacePreset {
        guard let separator = id.lastIndex(of: "-") else {
            return preset(display: .nowPlaying, look: defaultLook)
        }
        let displayRaw = String(id[..<separator])
        let lookRaw = String(id[id.index(after: separator)...])
        guard let display = displays.first(where: { $0.rawValue == displayRaw }),
              let look = LWWatchFaceLook(rawValue: lookRaw), look != .matchFace else {
            return preset(display: .nowPlaying, look: defaultLook)
        }
        return preset(display: display, look: look)
    }

    static func presets(for look: LWWatchFaceLook) -> [LWWatchFacePreset] {
        displays.map { preset(display: $0, look: look) }
    }

    /// Every combination of screen and color: 15 screens x 16 looks = 240 faces.
    static let all: [LWWatchFacePreset] = selectableLooks.flatMap { presets(for: $0) }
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
    var facePresetID: String
    var lookRaw: String

    var preset: LWWatchFacePreset { LWWatchFaceCatalog.preset(id: facePresetID) }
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
    private static let facePresetKey = "watch.widget.facePreset"
    private static let lookKey = "watch.widget.look"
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
        shuffleEnabled: Bool = false,
        facePresetID: String? = nil,
        lookRaw: String? = nil
    ) {
        guard let defaults = defaults() else { return }
        defaults.set(songCount, forKey: songCountKey)
        defaults.set(playlistCount, forKey: playlistCountKey)
        defaults.set(title, forKey: titleKey)
        defaults.set(artist, forKey: artistKey)
        defaults.set(isPlaying, forKey: isPlayingKey)
        defaults.set(shuffleEnabled, forKey: shuffleKey)
        if let facePresetID { defaults.set(facePresetID, forKey: facePresetKey) }
        if let lookRaw { defaults.set(lookRaw, forKey: lookKey) }
    }

    static func read() -> LWWidgetSnapshot {
        let defaults = defaults()
        let presetID = defaults?.string(forKey: facePresetKey) ?? LWWatchFaceCatalog.defaultPresetID
        let lookRaw = defaults?.string(forKey: lookKey) ?? LWWatchFaceCatalog.preset(id: presetID).look.rawValue
        return LWWidgetSnapshot(
            songCount: defaults?.integer(forKey: songCountKey) ?? 0,
            playlistCount: defaults?.integer(forKey: playlistCountKey) ?? 0,
            title: defaults?.string(forKey: titleKey) ?? "",
            artist: defaults?.string(forKey: artistKey) ?? "",
            isPlaying: defaults?.bool(forKey: isPlayingKey) ?? false,
            shuffleEnabled: defaults?.bool(forKey: shuffleKey) ?? false,
            facePresetID: presetID,
            lookRaw: lookRaw
        )
    }

    /// Saves the face picked in the watch app for the widget extension.
    static func writeFace(presetID: String, look: LWWatchFaceLook) {
        guard let defaults = defaults() else { return }
        defaults.set(presetID, forKey: facePresetKey)
        defaults.set(look.rawValue, forKey: lookKey)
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
    static let description = IntentDescription("Choose what the Listenify watch face complication shows and which colors it uses.")

    @Parameter(title: "Show", default: .automatic)
    var display: LWWidgetDisplay

    @Parameter(title: "Colors", default: .matchFace)
    var look: LWWatchFaceLook

    init() {
        display = .automatic
        look = .matchFace
    }

    init(display: LWWidgetDisplay, look: LWWatchFaceLook = .matchFace) {
        self.display = display
        self.look = look
    }
}
