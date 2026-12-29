import SwiftUI
import WidgetKit

struct ListenifyWatchEntry: TimelineEntry {
    let date: Date
    let songCount: Int
    let playlistCount: Int
    let title: String
    let artist: String
    let isPlaying: Bool
}

struct ListenifyWatchTimelineProvider: TimelineProvider {
    private let suiteName = "group.com.opentune.ios"

    func placeholder(in context: Context) -> ListenifyWatchEntry {
        ListenifyWatchEntry(date: Date(), songCount: 0, playlistCount: 0, title: "", artist: "", isPlaying: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (ListenifyWatchEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ListenifyWatchEntry>) -> Void) {
        let next = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry()], policy: .after(next)))
    }

    private func entry() -> ListenifyWatchEntry {
        let defaults = UserDefaults(suiteName: suiteName)
        return ListenifyWatchEntry(
            date: Date(),
            songCount: defaults?.integer(forKey: "watch.widget.songCount") ?? 0,
            playlistCount: defaults?.integer(forKey: "watch.widget.playlistCount") ?? 0,
            title: defaults?.string(forKey: "watch.widget.title") ?? "",
            artist: defaults?.string(forKey: "watch.widget.artist") ?? "",
            isPlaying: defaults?.bool(forKey: "watch.widget.isPlaying") ?? false
        )
    }
}

struct ListenifyWatchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWatchEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                Gauge(value: Double(min(entry.songCount, 100)), in: 0...100) {
                    Image(systemName: entry.isPlaying ? "waveform" : "music.note")
                }
                .gaugeStyle(.accessoryCircular)
                .widgetLabel { Text("\(entry.songCount) songs") }
            case .accessoryInline:
                Label(inlineText, systemImage: entry.isPlaying ? "waveform" : "music.note")
            default:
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
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [
                    Color(red: 0.36, green: 0.24, blue: 0.72),
                    Color(red: 0.14, green: 0.34, blue: 0.46),
                    Color(red: 0.07, green: 0.07, blue: 0.12),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var inlineText: String {
        if !entry.title.isEmpty { return "\(entry.title) · \(entry.artist)" }
        return "\(entry.songCount) songs on Listenify"
    }
}

@main
struct ListenifyWatchWidgets: Widget {
    let kind = "ListenifyWatchWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ListenifyWatchTimelineProvider()) { entry in
            ListenifyWatchWidgetView(entry: entry)
        }
        .configurationDisplayName("Listenify")
        .description("Your synced library and what's playing on Apple Watch.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}
