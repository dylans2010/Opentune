import AppIntents
import SwiftUI
import WidgetKit

enum WidgetTheme {
    static let accent = Color(red: 1.0, green: 0.353, blue: 0.396)
    static let background = accent.opacity(0.15).gradient
}

/// The Now Playing widget tints itself with the playing artwork's colour. The
/// rest of the widgets keep the Listenify accent.
private struct WidgetAccentKey: EnvironmentKey {
    static let defaultValue = WidgetTheme.accent
}

extension EnvironmentValues {
    var widgetAccent: Color {
        get { self[WidgetAccentKey.self] }
        set { self[WidgetAccentKey.self] = newValue }
    }
}

extension ListenifyWidgetSong {
    var accentColor: Color? {
        guard let hex = accentHex else { return nil }
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

struct ListenifyWidgetEntry<Configuration>: TimelineEntry {
    var date = Date.now
    var snapshot: ListenifyWidgetSnapshot?
    var configuration: Configuration
}

struct ListenifyWidgetProvider<ConfigurationIntent: WidgetConfigurationIntent>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListenifyWidgetEntry<ConfigurationIntent> {
        ListenifyWidgetEntry(snapshot: nil, configuration: ConfigurationIntent())
    }

    func snapshot(for configuration: ConfigurationIntent, in context: Context) async -> ListenifyWidgetEntry<ConfigurationIntent> {
        ListenifyWidgetEntry(snapshot: ListenifyWidgetSnapshot.read(), configuration: configuration)
    }

    func timeline(for configuration: ConfigurationIntent, in context: Context) async -> Timeline<ListenifyWidgetEntry<ConfigurationIntent>> {
        Timeline(entries: [ListenifyWidgetEntry(snapshot: ListenifyWidgetSnapshot.read(), configuration: configuration)], policy: .never)
    }
}

struct WidgetArtwork: View {
    let file: String?
    var size: CGFloat = 44
    var icon = "music.note"
    @Environment(\.widgetAccent) private var accent

    var body: some View {
        Group {
            if let url = ListenifyWidgetArtwork.url(for: file),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    accent.opacity(0.15)
                    Image(systemName: icon)
                        .font(.system(size: size * 0.38))
                        .foregroundStyle(accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.2), style: .continuous))
    }
}

struct WidgetSongRow: View {
    let song: ListenifyWidgetSong
    var showArtwork = true
    @Environment(\.widgetAccent) private var accent

    var body: some View {
        Link(destination: OpenTuneDeepLink.play(videoId: song.videoId, title: song.title, artist: song.artist).url) {
            HStack(spacing: 8) {
                if showArtwork {
                    WidgetArtwork(file: song.artworkFile, size: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title)
                        .font(.caption.bold())
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "play.fill")
                    .font(.caption2)
                    .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
    }
}

struct WidgetHeader: View {
    let title: String
    let icon: String
    @Environment(\.widgetAccent) private var accent

    var body: some View {
        Label(title, systemImage: icon)
            .font(.caption.bold())
            .foregroundStyle(accent)
            .lineLimit(1)
    }
}

struct WidgetProgressBar: View {
    let snapshot: ListenifyWidgetSnapshot
    @Environment(\.widgetAccent) private var accent

    var body: some View {
        if snapshot.durationSeconds > 1 {
            if snapshot.isPlaying {
                let start = snapshot.positionUpdatedAt.addingTimeInterval(-snapshot.positionSeconds)
                if start < Date.now {
                    ProgressView(timerInterval: start...start.addingTimeInterval(snapshot.durationSeconds))
                        .tint(accent)
                } else {
                    ProgressView(value: 0).tint(accent)
                }
            } else {
                ProgressView(value: min(1, max(0, snapshot.positionSeconds / snapshot.durationSeconds)))
                    .tint(accent)
            }
        }
    }
}

struct WidgetTransportButton: View {
    let systemImage: String
    var size: CGFloat = 34
    var active = true
    @Environment(\.widgetAccent) private var accent

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(active ? accent : Color.secondary)
            .frame(width: size, height: size)
            .background((active ? accent : Color.secondary).opacity(0.15), in: Circle())
    }
}

struct WidgetPlaceholderBody: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetArtwork(file: nil, size: 40)
            Text("Song Title").font(.headline).lineLimit(1)
            Text("Artist").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .redacted(reason: .placeholder)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct WidgetEmptyState: View {
    let icon: String
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(WidgetTheme.accent)
            Text(title)
                .font(.caption.bold())
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct QuickActionCell: View {
    let icon: String
    let title: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(WidgetTheme.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WidgetTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
