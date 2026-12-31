import AppIntents
import ImageIO
import SwiftUI
import UIKit
import WatchFaceKitCore
import WidgetKit

// MARK: - Entry

struct WFKComplicationEntry: TimelineEntry {
    let date: Date
    let content: WFKComplicationContent
    let featureEnabled: Bool
    let refreshAfter: Date
}

enum WFKWidgetEntryFactory {
    static func placeholder(for kind: WFKComplicationKind) -> WFKComplicationEntry {
        WFKComplicationEntry(
            date: Date(),
            content: WFKTimelinePlanner.placeholder(for: kind),
            featureEnabled: true,
            refreshAfter: Date().addingTimeInterval(WFKTimelinePlanner.minimumRefreshInterval)
        )
    }

    /// Content shown while the iPhone has the feature flag off. No music or
    /// library details are rendered, and the watch app ignores the deep link.
    static func disabledContent(for kind: WFKComplicationKind) -> WFKComplicationContent {
        WFKComplicationContent(
            kind: kind,
            header: "LISTENIFY",
            title: "Off",
            subtitle: "",
            symbol: kind.symbol,
            deepLinkURLString: kind.deepLinkURL.absoluteString,
            isRedacted: false,
            hasData: false,
            progress: nil,
            artworkFileName: nil
        )
    }

    static func entry(
        for kind: WFKComplicationKind,
        snapshot: WFKSharedSnapshot = WFKSharedSnapshotStore.load(),
        now: Date = Date()
    ) -> WFKComplicationEntry {
        guard snapshot.featureEnabled else {
            return WFKComplicationEntry(
                date: now,
                content: disabledContent(for: kind),
                featureEnabled: false,
                refreshAfter: WFKTimelinePlanner.refreshDate(for: kind, now: now)
            )
        }
        let plan = WFKTimelinePlanner.plan(for: kind, snapshot: snapshot, now: now)
        let model = plan.entries.first ?? WFKTimelineEntryModel(
            date: now,
            content: WFKTimelinePlanner.placeholder(for: kind),
            isPlaceholder: true
        )
        return WFKComplicationEntry(
            date: now,
            content: model.content,
            featureEnabled: true,
            refreshAfter: plan.refreshDate
        )
    }

    /// One entry plus a conservative refresh date. WidgetKit decides when the
    /// timeline is actually reloaded, so playback text can be briefly behind.
    static func timeline(
        for kind: WFKComplicationKind,
        snapshot: WFKSharedSnapshot = WFKSharedSnapshotStore.load(),
        now: Date = Date()
    ) -> Timeline<WFKComplicationEntry> {
        let entry = entry(for: kind, snapshot: snapshot, now: now)
        return Timeline(entries: [entry], policy: .after(entry.refreshAfter))
    }
}

// MARK: - Artwork

enum WFKWidgetArtwork {
    /// Reads prepared artwork from the App Group artwork folder. On watchOS,
    /// WidgetKit complications can render UIImage; here the bytes are decoded
    /// with ImageIO so the extension never depends on app-only caches.
    static func uiImage(fileName: String?) -> UIImage? {
        guard let fileName, let data = WFKSharedSnapshotStore.artworkData(fileName: fileName) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - Views

struct WFKComplicationWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WFKComplicationEntry

    var body: some View {
        widgetContent
            .widgetURL(entry.featureEnabled ? URL(string: entry.content.deepLinkURLString) : nil)
    }

    @ViewBuilder
    private var widgetContent: some View {
        if #available(watchOS 10.0, *) {
            content
                .containerBackground(for: .widget) { background }
        } else {
            content.background(background)
        }
    }

    private var background: some View {
        LinearGradient(
            colors: [
                Color(red: 0.36, green: 0.24, blue: 0.72).opacity(0.85),
                Color(red: 0.14, green: 0.34, blue: 0.46).opacity(0.85),
                Color(red: 0.07, green: 0.07, blue: 0.12),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline:
            Label(inlineText, systemImage: entry.content.symbol)
        case .accessoryCircular:
            circular
        case .accessoryCorner:
            corner
        default:
            rectangular
        }
    }

    @ViewBuilder
    private var circular: some View {
        if !entry.featureEnabled {
            VStack(spacing: 0) {
                Image(systemName: "applewatch.slash").font(.system(size: 14, weight: .semibold))
                Text("Off").font(.system(size: 8, weight: .semibold, design: .rounded))
            }
        } else if entry.content.kind == .dailyListeningActivity, let progress = entry.content.progress {
            Gauge(value: min(max(progress, 0), 1)) {
                Image(systemName: entry.content.symbol)
            }
            .gaugeStyle(.accessoryCircular)
            .widgetLabel { Text(entry.content.title) }
        } else if let image = WFKWidgetArtwork.uiImage(fileName: entry.content.artworkFileName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .clipShape(Circle())
        } else {
            VStack(spacing: 0) {
                Image(systemName: entry.content.symbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(circularLabel)
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private var corner: some View {
        Image(systemName: entry.content.symbol)
            .font(.system(size: 16, weight: .semibold))
            .widgetLabel { Text(cornerLabel) }
    }

    private var rectangular: some View {
        HStack(spacing: 6) {
            if let image = WFKWidgetArtwork.uiImage(fileName: entry.content.artworkFileName) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                Image(systemName: entry.content.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.content.header)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                Text(entry.content.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !entry.content.subtitle.isEmpty {
                    Text(entry.content.subtitle)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var circularLabel: String {
        if !entry.content.hasData && entry.content.kind == .nowPlaying {
            return "Listenify"
        }
        return entry.content.title
    }

    private var cornerLabel: String {
        if !entry.featureEnabled { return "Off" }
        return entry.content.kind.shortTitle
    }

    private var inlineText: String {
        if !entry.featureEnabled { return "Listenify watch faces off" }
        if entry.content.subtitle.isEmpty { return entry.content.title }
        return "\(entry.content.title) · \(entry.content.subtitle)"
    }
}

// MARK: - watchOS 9+ static widget

/// Always renders Now Playing. On watchOS 10 and later the configurable widget
/// lets the wearer choose any of the 29 Listenify complications.
struct WFKStaticComplicationProvider: TimelineProvider {
    private let kind: WFKComplicationKind = .nowPlaying

    func placeholder(in context: Context) -> WFKComplicationEntry {
        WFKWidgetEntryFactory.placeholder(for: kind)
    }

    func getSnapshot(in context: Context, completion: @escaping (WFKComplicationEntry) -> Void) {
        completion(WFKWidgetEntryFactory.entry(for: kind))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WFKComplicationEntry>) -> Void) {
        completion(WFKWidgetEntryFactory.timeline(for: kind))
    }
}

struct WFKWatchFaceComplicationWidget: Widget {
    let kind = WFKConstants.WidgetKind.standard

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WFKStaticComplicationProvider()) { entry in
            WFKComplicationWidgetView(entry: entry)
        }
        .configurationDisplayName("Listenify Now Playing")
        .description("Show what's playing in Listenify, or tap to open the matching screen. On watchOS 10 and later, add the configurable Listenify complication to pick any of 29 types.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

// MARK: - watchOS 10+ configurable widget

@available(watchOS 10.0, *)
enum WFKWidgetComplicationChoice: String, AppEnum, CaseIterable {
    case nowPlaying = "playback.nowPlaying"
    case currentSong = "playback.currentSong"
    case currentArtist = "playback.currentArtist"
    case currentAlbum = "playback.currentAlbum"
    case albumArtwork = "playback.albumArtwork"
    case playbackStatus = "playback.status"
    case openPlayer = "playback.openPlayer"
    case favorites = "library.favorites"
    case recentlyPlayed = "library.recentlyPlayed"
    case recentlyAdded = "library.recentlyAdded"
    case libraryShortcut = "library.shortcut"
    case playlistShortcut = "library.playlistShortcut"
    case downloadedMusic = "library.downloadedMusic"
    case offlineLibrary = "library.offlineLibrary"
    case launchDJ = "discovery.launchDJ"
    case smartShuffle = "discovery.smartShuffle"
    case musicDiscovery = "discovery.musicDiscovery"
    case quickPicks = "discovery.quickPicks"
    case internetRadio = "discovery.internetRadio"
    case listeningTime = "statistics.listeningTime"
    case songsPlayed = "statistics.songsPlayed"
    case topArtist = "statistics.topArtist"
    case topSong = "statistics.topSong"
    case rewindSummary = "statistics.rewindSummary"
    case dailyListeningActivity = "statistics.dailyActivity"
    case downloadStatus = "device.downloadStatus"
    case offlineAvailability = "device.offlineAvailability"
    case librarySyncStatus = "device.librarySyncStatus"
    case watchConnectionStatus = "device.watchConnection"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Complication"
    static let caseDisplayRepresentations: [WFKWidgetComplicationChoice: DisplayRepresentation] = [
        .nowPlaying: DisplayRepresentation(title: "Now Playing"),
        .currentSong: DisplayRepresentation(title: "Current Song"),
        .currentArtist: DisplayRepresentation(title: "Current Artist"),
        .currentAlbum: DisplayRepresentation(title: "Current Album"),
        .albumArtwork: DisplayRepresentation(title: "Album Artwork"),
        .playbackStatus: DisplayRepresentation(title: "Playback Status"),
        .openPlayer: DisplayRepresentation(title: "Open Player"),
        .favorites: DisplayRepresentation(title: "Favorites"),
        .recentlyPlayed: DisplayRepresentation(title: "Recently Played"),
        .recentlyAdded: DisplayRepresentation(title: "Recently Added"),
        .libraryShortcut: DisplayRepresentation(title: "Library Shortcut"),
        .playlistShortcut: DisplayRepresentation(title: "Playlist Shortcut"),
        .downloadedMusic: DisplayRepresentation(title: "Downloaded Music"),
        .offlineLibrary: DisplayRepresentation(title: "Offline Library"),
        .launchDJ: DisplayRepresentation(title: "Launch DJ"),
        .smartShuffle: DisplayRepresentation(title: "Smart Shuffle"),
        .musicDiscovery: DisplayRepresentation(title: "Music Discovery"),
        .quickPicks: DisplayRepresentation(title: "Quick Picks"),
        .internetRadio: DisplayRepresentation(title: "Internet Radio"),
        .listeningTime: DisplayRepresentation(title: "Listening Time"),
        .songsPlayed: DisplayRepresentation(title: "Songs Played"),
        .topArtist: DisplayRepresentation(title: "Top Artist"),
        .topSong: DisplayRepresentation(title: "Top Song"),
        .rewindSummary: DisplayRepresentation(title: "Rewind Summary"),
        .dailyListeningActivity: DisplayRepresentation(title: "Daily Listening Activity"),
        .downloadStatus: DisplayRepresentation(title: "Download Status"),
        .offlineAvailability: DisplayRepresentation(title: "Offline Availability"),
        .librarySyncStatus: DisplayRepresentation(title: "Library Sync Status"),
        .watchConnectionStatus: DisplayRepresentation(title: "Listenify Watch Connection"),
    ]

    var kind: WFKComplicationKind {
        WFKComplicationKind(rawValue: rawValue) ?? .nowPlaying
    }

    init(kind: WFKComplicationKind) {
        self = WFKWidgetComplicationChoice(rawValue: kind.rawValue) ?? .nowPlaying
    }
}

@available(watchOS 10.0, *)
struct WFKComplicationSelectionIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Listenify Complication"
    static let description = IntentDescription("Choose which Listenify complication this widget shows. Tapping it opens the matching Listenify screen; it does not control playback in place.")

    @Parameter(title: "Complication", default: .nowPlaying)
    var kind: WFKWidgetComplicationChoice

    init() {}

    init(kind: WFKWidgetComplicationChoice) {
        self.kind = kind
    }
}

@available(watchOS 10.0, *)
struct WFKConfigurableComplicationProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WFKComplicationEntry {
        WFKWidgetEntryFactory.placeholder(for: .nowPlaying)
    }

    func snapshot(for configuration: WFKComplicationSelectionIntent, in context: Context) async -> WFKComplicationEntry {
        WFKWidgetEntryFactory.entry(for: configuration.kind.kind)
    }

    func timeline(for configuration: WFKComplicationSelectionIntent, in context: Context) async -> Timeline<WFKComplicationEntry> {
        WFKWidgetEntryFactory.timeline(for: configuration.kind.kind)
    }

    func recommendations() -> [AppIntentRecommendation<WFKComplicationSelectionIntent>] {
        [
            AppIntentRecommendation(intent: WFKComplicationSelectionIntent(kind: .nowPlaying), description: "What's playing in Listenify"),
            AppIntentRecommendation(intent: WFKComplicationSelectionIntent(kind: .favorites), description: "Liked songs count"),
            AppIntentRecommendation(intent: WFKComplicationSelectionIntent(kind: .listeningTime), description: "Total listening time"),
            AppIntentRecommendation(intent: WFKComplicationSelectionIntent(kind: .topArtist), description: "Your top artist"),
            AppIntentRecommendation(intent: WFKComplicationSelectionIntent(kind: .albumArtwork), description: "Current album artwork"),
            AppIntentRecommendation(intent: WFKComplicationSelectionIntent(kind: .dailyListeningActivity), description: "Listening today"),
        ]
    }
}

@available(watchOS 10.0, *)
struct WFKConfigurableComplicationWidget: Widget {
    let kind = WFKConstants.WidgetKind.configurable

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: WFKComplicationSelectionIntent.self, provider: WFKConfigurableComplicationProvider()) { entry in
            WFKComplicationWidgetView(entry: entry)
        }
        .configurationDisplayName("Listenify Watch Face")
        .description("Pick any of 29 Listenify complications. They are launchers: tapping opens Listenify on Apple Watch at the matching screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}
