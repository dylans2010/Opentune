import SwiftUI
import WidgetKit

struct STNWidgetEntry: TimelineEntry {
    var date = Date.now
    let snapshot: STNWidgetSnapshot?
}

struct STNWidgetDataProvider: TimelineProvider {
    func placeholder(in context: Context) -> STNWidgetEntry { STNWidgetEntry(snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (STNWidgetEntry) -> Void) {
        completion(STNWidgetEntry(snapshot: STNWidgetSnapshot.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<STNWidgetEntry>) -> Void) {
        completion(Timeline(entries: [STNWidgetEntry(snapshot: STNWidgetSnapshot.read())], policy: .never))
    }
}

struct STNWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: STNWidgetSnapshot.kind, provider: STNWidgetDataProvider()) { entry in
            STNWidgetView(entry: entry)
        }
        .configurationDisplayName("Song to Note")
        .description("Daily Note")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct STNWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: STNWidgetEntry

    var body: some View {
        let value = entry.snapshot
        let tint = value.map { Color(hue: $0.hue, saturation: $0.saturation, brightness: $0.brightness) } ?? .secondary
        Group {
            if let value {
                if family == .accessoryInline {
                    Label(value.title + " · " + value.artist, systemImage: "music.note")
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        if family != .accessoryRectangular {
                            Label("Daily Note", systemImage: "text.bubble.fill").foregroundStyle(tint).font(.caption.bold())
                            Spacer()
                        }
                        Text(value.title).font(.headline).lineLimit(1)
                        Text(value.artist).font(.caption).lineLimit(1)
                        Text(value.range).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Image(systemName: "music.note").redacted(reason: .placeholder)
            }
        }
        .privacySensitive()
        .containerBackground(tint.opacity(0.15).gradient, for: .widget)
        .widgetURL(value == nil ? nil : URL(string: "opentune://song-to-note"))
    }
}
