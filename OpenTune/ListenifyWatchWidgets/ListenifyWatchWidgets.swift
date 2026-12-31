import AppIntents
import SwiftUI
import WidgetKit

struct ListenifyWatchEntry: TimelineEntry {
    let date: Date
    let display: LWWidgetDisplay
    let look: LWWatchFaceLook
    let songCount: Int
    let playlistCount: Int
    let title: String
    let artist: String
    let isPlaying: Bool
    let shuffleEnabled: Bool

    static func placeholder(display: LWWidgetDisplay = .nowPlaying, look: LWWatchFaceLook = .aurora) -> ListenifyWatchEntry {
        ListenifyWatchEntry(
            date: Date(),
            display: display,
            look: look,
            songCount: 0,
            playlistCount: 0,
            title: "",
            artist: "",
            isPlaying: false,
            shuffleEnabled: false
        )
    }

    func subtitle(for display: LWWidgetDisplay) -> String {
        switch display {
        case .automatic, .nowPlaying:
            if title.isEmpty { return "\(songCount) songs on Watch" }
            return artist.isEmpty ? title : "\(title) · \(artist)"
        case .playPause:
            if title.isEmpty { return isPlaying ? "Tap to pause" : "Tap to play" }
            return title
        case .shuffle:
            return shuffleEnabled ? "Shuffle is on" : "Tap to turn shuffle on"
        case .playLibrary:
            return songCount == 0 ? "Sync music from your iPhone" : "Play your synced library"
        case .shuffleLibrary:
            return songCount == 0 ? "Sync music from your iPhone" : "Shuffle your synced library"
        case .library:
            return "\(playlistCount) playlists on Watch"
        case .favorites:
            return "Your liked songs on Watch"
        case .recent:
            return "Recently played on Watch"
        case .lyrics:
            return "Sing along on Watch"
        case .radio:
            return "Radio stations on Watch"
        case .search:
            return "Search Listenify"
        case .downloads:
            return "Offline music on Watch"
        case .queue:
            return "Up next on Watch"
        case .dj:
            return "Start the DJ on Watch"
        case .devices:
            return "Sync and watch settings"
        }
    }
}

struct ListenifyWatchTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListenifyWatchEntry {
        .placeholder()
    }

    func snapshot(for configuration: LWWatchWidgetConfigurationIntent, in context: Context) async -> ListenifyWatchEntry {
        makeEntry(display: configuration.display, look: configuration.look)
    }

    func timeline(for configuration: LWWatchWidgetConfigurationIntent, in context: Context) async -> Timeline<ListenifyWatchEntry> {
        let next = Date().addingTimeInterval(15 * 60)
        return Timeline(entries: [makeEntry(display: configuration.display, look: configuration.look)], policy: .after(next))
    }

    func recommendations() -> [AppIntentRecommendation<LWWatchWidgetConfigurationIntent>] {
        [
            AppIntentRecommendation(
                intent: LWWatchWidgetConfigurationIntent(display: .automatic),
                description: "Follow the Listenify watch face picked in the watch app"
            ),
            AppIntentRecommendation(
                intent: LWWatchWidgetConfigurationIntent(display: .nowPlaying, look: .aurora),
                description: "What's playing in Aurora colors"
            ),
            AppIntentRecommendation(
                intent: LWWatchWidgetConfigurationIntent(display: .lyrics, look: .ocean),
                description: "Open Lyrics in Ocean colors"
            ),
            AppIntentRecommendation(
                intent: LWWatchWidgetConfigurationIntent(display: .favorites, look: .rose),
                description: "Open Liked Songs in Rose colors"
            ),
            AppIntentRecommendation(
                intent: LWWatchWidgetConfigurationIntent(display: .playPause, look: .neon),
                description: "Play or pause in Neon colors"
            ),
            AppIntentRecommendation(
                intent: LWWatchWidgetConfigurationIntent(display: .shuffleLibrary, look: .sunset),
                description: "Shuffle your library in Sunset colors"
            ),
        ]
    }

    private func makeEntry(display: LWWidgetDisplay, look: LWWatchFaceLook) -> ListenifyWatchEntry {
        let snapshot = LWWidgetSharedStore.read()
        let preset = snapshot.preset
        let effectiveDisplay: LWWidgetDisplay = display == .automatic ? preset.display : display
        let effectiveLook: LWWatchFaceLook = look == .matchFace ? preset.look : look
        return ListenifyWatchEntry(
            date: Date(),
            display: effectiveDisplay == .automatic ? .nowPlaying : effectiveDisplay,
            look: effectiveLook == .matchFace ? LWWatchFaceCatalog.defaultLook : effectiveLook,
            songCount: snapshot.songCount,
            playlistCount: snapshot.playlistCount,
            title: snapshot.title,
            artist: snapshot.artist,
            isPlaying: snapshot.isPlaying,
            shuffleEnabled: snapshot.shuffleEnabled
        )
    }
}

struct ListenifyWatchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWatchEntry

    var body: some View {
        content
            .widgetURL(entry.display.deepLinkURL)
            .containerBackground(for: .widget) {
                LinearGradient(
                    colors: entry.look.gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline:
            Label(inlineText, systemImage: inlineSymbol)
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
        if entry.display == .library {
            Gauge(value: Double(min(entry.songCount, 100)), in: 0...100) {
                Image(systemName: entry.isPlaying ? "waveform" : "music.note")
            }
            .gaugeStyle(.accessoryCircular)
            .widgetLabel { Text("\(entry.songCount) songs") }
        } else {
            VStack(spacing: 0) {
                Image(systemName: circularSymbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(circularLabel)
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private var corner: some View {
        Image(systemName: circularSymbol)
            .font(.system(size: 16, weight: .semibold))
            .widgetLabel { Text(entry.display.shortTitle) }
    }

    private var rectangular: some View {
        Group {
            if entry.display == .nowPlaying {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: entry.isPlaying ? "waveform" : "music.note")
                            .font(.caption2.weight(.semibold))
                        Text(entry.isPlaying ? "NOW PLAYING" : "LISTENIFY")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    if entry.title.isEmpty {
                        Text("\(entry.songCount) songs")
                            .font(.system(.caption, design: .rounded).weight(.bold))
                            .foregroundStyle(.white)
                        Text("\(entry.playlistCount) playlists on Watch")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                    } else {
                        Text(entry.title)
                            .font(.system(.caption, design: .rounded).weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(entry.artist)
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: circularSymbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.display.title.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                        Text(entry.subtitle(for: entry.display))
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var circularSymbol: String {
        switch entry.display {
        case .automatic, .nowPlaying:
            return entry.isPlaying ? "waveform" : "music.note"
        case .playPause:
            return entry.isPlaying ? "pause.fill" : "play.fill"
        case .shuffle:
            return "shuffle"
        default:
            return entry.display.systemImage
        }
    }

    private var circularLabel: String {
        switch entry.display {
        case .nowPlaying:
            return entry.isPlaying ? "Playing" : "Listenify"
        case .playPause:
            return entry.isPlaying ? "Pause" : "Play"
        case .playLibrary, .shuffleLibrary:
            return "\(entry.songCount)"
        default:
            return entry.display.shortTitle
        }
    }

    private var inlineSymbol: String {
        entry.display == .nowPlaying ? (entry.isPlaying ? "waveform" : "music.note") : circularSymbol
    }

    private var inlineText: String {
        switch entry.display {
        case .automatic, .nowPlaying:
            if !entry.title.isEmpty { return "\(entry.title) · \(entry.artist)" }
            return "\(entry.songCount) songs on Listenify"
        case .playLibrary, .shuffleLibrary:
            return "\(entry.display.title) · \(entry.songCount) songs"
        default:
            return entry.display.title
        }
    }
}

struct ListenifyWatchWidget: Widget {
    let kind = "ListenifyWatchWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: LWWatchWidgetConfigurationIntent.self, provider: ListenifyWatchTimelineProvider()) { entry in
            ListenifyWatchWidgetView(entry: entry)
        }
        .configurationDisplayName("Listenify")
        .description("Show a Listenify screen with the colors of your watch face. Tap to configure.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

@main
struct ListenifyWatchWidgets: WidgetBundle {
    var body: some Widget {
        ListenifyWatchWidget()
        WFKWatchFaceComplicationWidget()
        if #available(watchOS 10.0, *) {
            WFKConfigurableComplicationWidget()
        }
        if #available(watchOS 26.0, *) {
            LWPlayPauseControl()
            LWNextTrackControl()
            LWPreviousTrackControl()
            LWShuffleControl()
            LWPlayLibraryControl()
            LWShuffleLibraryControl()
            LWNowPlayingControl()
            LWSearchControl()
        }
    }
}
