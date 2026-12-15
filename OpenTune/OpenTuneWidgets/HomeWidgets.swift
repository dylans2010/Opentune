import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Now Playing

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.nowPlaying, provider: ListenifyWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("See what's playing and control playback from your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            if entry.snapshot == nil {
                WidgetPlaceholderBody()
            } else if let song = snapshot.nowPlaying {
                songView(song: song, snapshot: snapshot)
            } else if let radio = snapshot.radioName {
                radioView(name: radio)
            } else {
                idleView(hasLibrary: snapshot.songCount > 0)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.nowPlaying.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }

    @ViewBuilder
    private func songView(song: ListenifyWidgetSong, snapshot: ListenifyWidgetSnapshot) -> some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    WidgetArtwork(file: song.artworkFile, size: 42)
                    Spacer()
                    playPauseButton(snapshot: snapshot)
                }
                Spacer(minLength: 0)
                Text(song.title).font(.headline).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                WidgetProgressBar(snapshot: snapshot)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemLarge:
            VStack(spacing: 10) {
                WidgetArtwork(file: song.artworkFile, size: 190)
                VStack(spacing: 2) {
                    Text(song.title).font(.headline).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                transportRow(snapshot: snapshot)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            HStack(spacing: 12) {
                WidgetArtwork(file: song.artworkFile, size: 110)
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title).font(.headline).lineLimit(1)
                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 2)
                    WidgetProgressBar(snapshot: snapshot)
                    transportRow(snapshot: snapshot)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func transportRow(snapshot: ListenifyWidgetSnapshot) -> some View {
        HStack(spacing: 14) {
            Button(intent: PreviousTrackIntent()) {
                WidgetTransportButton(systemImage: "backward.fill")
            }
            .buttonStyle(.plain)
            playPauseButton(snapshot: snapshot)
            Button(intent: NextTrackIntent()) {
                WidgetTransportButton(systemImage: "forward.fill")
            }
            .buttonStyle(.plain)
            Spacer()
            Button(intent: ListenifyWidgetActionIntent(action: .likeCurrentSong)) {
                WidgetTransportButton(systemImage: "heart")
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func playPauseButton(snapshot: ListenifyWidgetSnapshot) -> some View {
        Button(intent: PlayPauseIntent()) {
            WidgetTransportButton(systemImage: snapshot.isPlaying ? "pause.fill" : "play.fill")
        }
        .buttonStyle(.plain)
    }

    private func radioView(name: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                WidgetArtwork(file: nil, size: family == .systemSmall ? 42 : 72, icon: "dot.radiowaves.left.and.right")
                Spacer()
                playPauseButton(snapshot: entry.snapshot ?? .empty)
            }
            Spacer(minLength: 0)
            Text(name).font(.headline).lineLimit(1)
            Text("Internet Radio").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func idleView(hasLibrary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "Listenify", icon: "play.rectangle.fill")
            Spacer()
            Text("Not Playing")
                .font(.headline)
            if hasLibrary {
                Button(intent: ResumePlaybackIntent()) {
                    Label("Resume", systemImage: "play.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WidgetTheme.accent.opacity(0.15), in: Capsule())
                        .foregroundStyle(WidgetTheme.accent)
                }
                .buttonStyle(.plain)
            } else {
                Text("Import or play music to get started")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - Up Next

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.upNext, provider: ListenifyWidgetProvider()) { entry in
            UpNextWidgetView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("See and play the songs coming up in your queue.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct UpNextWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            if entry.snapshot == nil {
                WidgetPlaceholderBody()
            } else if snapshot.upNext.isEmpty {
                WidgetEmptyState(
                    icon: "list.bullet",
                    title: "Queue is empty",
                    subtitle: "Play something to see what's next"
                )
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    WidgetHeader(title: "Up Next", icon: "list.bullet")
                    let rows = family == .systemLarge ? 5 : 3
                    ForEach(Array(snapshot.upNext.prefix(rows))) { song in
                        WidgetSongRow(song: song)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.queue.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Recently Played

struct RecentlyPlayedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.recentlyPlayed, provider: ListenifyWidgetProvider()) { entry in
            RecentlyPlayedWidgetView(entry: entry)
        }
        .configurationDisplayName("Recently Played")
        .description("Jump back into the songs you played most recently.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct RecentlyPlayedWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            if entry.snapshot == nil {
                WidgetPlaceholderBody()
            } else if snapshot.recent.isEmpty {
                WidgetEmptyState(icon: "clock.arrow.circlepath", title: "Nothing played yet")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    WidgetHeader(title: "Recently Played", icon: "clock.arrow.circlepath")
                    let rows = family == .systemLarge ? 5 : 3
                    ForEach(Array(snapshot.recent.prefix(rows))) { song in
                        WidgetSongRow(song: song)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.recents.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Quick Actions

struct QuickActionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.quickActions, provider: ListenifyWidgetProvider()) { entry in
            QuickActionsWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Actions")
        .description("Resume, shuffle, start the DJ, or open Search in one tap.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct QuickActionsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        Group {
            if family == .systemSmall {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    resumeCell
                    shuffleCell
                    favoritesCell
                    searchCell
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    resumeCell
                    shuffleCell
                    favoritesCell
                    djCell
                    surpriseCell
                    searchCell
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .widgetURL(OpenTuneDeepLink.nowPlaying.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }

    private var resumeCell: some View {
        Button(intent: ResumePlaybackIntent()) { QuickActionCell(icon: "play.fill", title: "Resume") }
            .buttonStyle(.plain)
    }

    private var shuffleCell: some View {
        Button(intent: ListenifyWidgetActionIntent(action: .shuffleLibrary)) { QuickActionCell(icon: "shuffle", title: "Shuffle") }
            .buttonStyle(.plain)
    }

    private var favoritesCell: some View {
        Button(intent: ListenifyWidgetActionIntent(action: .playFavorites)) { QuickActionCell(icon: "heart.fill", title: "Liked") }
            .buttonStyle(.plain)
    }

    private var djCell: some View {
        Button(intent: ListenifyWidgetActionIntent(action: .startDJ)) { QuickActionCell(icon: "dot.radiowaves.left.and.right", title: "DJ") }
            .buttonStyle(.plain)
    }

    private var surpriseCell: some View {
        Button(intent: ListenifyWidgetActionIntent(action: .surpriseMe)) { QuickActionCell(icon: "dice.fill", title: "Surprise") }
            .buttonStyle(.plain)
    }

    private var searchCell: some View {
        Link(destination: OpenTuneDeepLink.search(query: nil).url) {
            QuickActionCell(icon: "magnifyingglass", title: "Search")
        }
    }
}

// MARK: - Listening Stats

struct ListeningStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.statistics, provider: ListenifyWidgetProvider()) { entry in
            ListeningStatsWidgetView(entry: entry)
        }
        .configurationDisplayName("Listening Stats")
        .description("Today's listening time, plays, and your streak.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct ListeningStatsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            switch family {
            case .accessoryInline:
                Label("\(snapshot.todayMinutes) min · \(snapshot.streakDays)d streak", systemImage: "chart.bar.fill")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Listenify Today", systemImage: "chart.bar.fill")
                        .font(.caption.bold())
                    Text("\(snapshot.todayMinutes) min · \(snapshot.todayPlays) plays")
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(snapshot.streakDays)-day streak · \(snapshot.totalHours) h total")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemMedium:
                HStack(spacing: 10) {
                    statCell(value: "\(snapshot.todayMinutes)", unit: "min", label: "Today")
                    statCell(value: "\(snapshot.todayPlays)", unit: "plays", label: "Today")
                    statCell(value: "\(snapshot.streakDays)", unit: "days", label: "Streak")
                    statCell(value: "\(snapshot.totalHours)", unit: "h", label: "All Time")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            default:
                VStack(alignment: .leading, spacing: 4) {
                    WidgetHeader(title: "Today", icon: "chart.bar.fill")
                    Spacer()
                    HStack(alignment: .lastTextBaseline, spacing: 3) {
                        Text("\(snapshot.todayMinutes)")
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundStyle(WidgetTheme.accent)
                        Text("min")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    Text("\(snapshot.todayPlays) plays · \(snapshot.streakDays)d streak")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.statistics.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }

    private func statCell(value: String, unit: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(WidgetTheme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(.caption2.bold())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WidgetTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Top Track

struct TopTrackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.topTrack, provider: ListenifyWidgetProvider()) { entry in
            TopTrackWidgetView(entry: entry)
        }
        .configurationDisplayName("Top Track")
        .description("Your most-played song — tap to play it.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TopTrackWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        let song = snapshot.topSongs.first
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if let url = ListenifyWidgetArtwork.url(for: song?.artworkFile),
                       let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        VStack(spacing: 2) {
                            Image(systemName: "number")
                            Text("Top").font(.caption2.bold())
                        }
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Top Track", systemImage: "chart.bar.fill")
                        .font(.caption.bold())
                    Text(song?.title ?? "—").font(.headline).lineLimit(1)
                    Text(song.map { "\($0.artist)" } ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryInline:
                Label(song.map { "\($0.title) · \($0.artist)" } ?? "No top track yet", systemImage: "chart.bar.fill")
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        WidgetHeader(title: "Top Track", icon: "chart.bar.fill")
                        Spacer()
                        WidgetArtwork(file: song?.artworkFile, size: 44)
                    }
                    Spacer()
                    Text(song?.title ?? "Nothing played yet")
                        .font(.headline)
                        .lineLimit(2)
                    if let song {
                        Text(song.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(song.map { OpenTuneDeepLink.play(videoId: $0.videoId, title: $0.title, artist: $0.artist).url } ?? OpenTuneDeepLink.statistics.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Favorites

struct FavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.favorites, provider: ListenifyWidgetProvider()) { entry in
            FavoritesWidgetView(entry: entry)
        }
        .configurationDisplayName("Liked Songs")
        .description("Your liked songs, one tap from playing.")
        .supportedFamilies([.systemMedium])
    }
}

struct FavoritesWidgetView: View {
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            if entry.snapshot == nil {
                WidgetPlaceholderBody()
            } else if snapshot.likedCount == 0 {
                WidgetEmptyState(icon: "heart", title: "No liked songs yet")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        WidgetHeader(title: "Liked Songs", icon: "heart.fill")
                        Spacer()
                        Text("\(snapshot.likedCount)")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Button(intent: ListenifyWidgetActionIntent(action: .playFavorites)) {
                            WidgetTransportButton(systemImage: "play.fill", size: 28)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(Array(snapshot.favorites.prefix(3))) { song in
                        WidgetSongRow(song: song)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.liked.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Downloads

struct DownloadsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.downloads, provider: ListenifyWidgetProvider()) { entry in
            DownloadsWidgetView(entry: entry)
        }
        .configurationDisplayName("Downloads")
        .description("Your offline library — size and one-tap playback.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

struct DownloadsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Downloads", systemImage: "arrow.down.circle.fill")
                        .font(.caption.bold())
                    Text("\(snapshot.downloadedCount) songs")
                        .font(.headline)
                    Text("\(snapshot.downloadedMB) MB offline")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        WidgetHeader(title: "Downloads", icon: "arrow.down.circle.fill")
                        Spacer()
                        if snapshot.downloadedCount > 0 {
                            Button(intent: ListenifyWidgetActionIntent(action: .playDownloads)) {
                                WidgetTransportButton(systemImage: "play.fill", size: 30)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer()
                    Text("\(snapshot.downloadedCount)")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(WidgetTheme.accent)
                    Text("songs · \(snapshot.downloadedMB) MB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.downloads.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - DJ

struct DJWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.dj, provider: ListenifyWidgetProvider()) { entry in
            DJWidgetView(entry: entry)
        }
        .configurationDisplayName("Listenify DJ")
        .description("Start or stop your personal DJ from the Home or Lock Screen.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct DJWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 2) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                        Text(snapshot.djActive ? "On Air" : "DJ")
                            .font(.caption2.bold())
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Listenify DJ", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.bold())
                    Text(snapshot.djActive ? "On Air — tap to manage" : "Tap to open the DJ")
                        .font(.headline)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 6) {
                    WidgetHeader(title: "Listenify DJ", icon: "dot.radiowaves.left.and.right")
                    Spacer()
                    Text(snapshot.djActive ? "On Air" : "Ready")
                        .font(.headline)
                    Button(intent: ListenifyWidgetActionIntent(action: snapshot.djActive ? .stopDJ : .startDJ)) {
                        Label(snapshot.djActive ? "Stop" : "Start", systemImage: snapshot.djActive ? "stop.fill" : "play.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(WidgetTheme.accent.opacity(0.15), in: Capsule())
                            .foregroundStyle(WidgetTheme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.dj.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Listening Streak

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.streak, provider: ListenifyWidgetProvider()) { entry in
            StreakWidgetView(entry: entry)
        }
        .configurationDisplayName("Listening Streak")
        .description("How many days in a row you've listened.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct StreakWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(WidgetTheme.accent)
                        Text("\(snapshot.streakDays)")
                            .font(.headline.bold())
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Listening Streak", systemImage: "flame.fill")
                        .font(.caption.bold())
                    Text("\(snapshot.streakDays) days")
                        .font(.headline)
                    Text(snapshot.streakDays > 0 ? "Keep it alive" : "Play a song today")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                Label("\(snapshot.streakDays)-day listening streak", systemImage: "flame.fill")
            }
        }
        .privacySensitive()
        .widgetURL(OpenTuneDeepLink.statistics.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Surprise Me

struct SurpriseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.surprise, provider: ListenifyWidgetProvider()) { entry in
            SurpriseWidgetView(entry: entry)
        }
        .configurationDisplayName("Surprise Me")
        .description("Roll the dice — the DJ picks a direction for you.")
        .supportedFamilies([.systemSmall])
    }
}

struct SurpriseWidgetView: View {
    let entry: ListenifyWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "dice.fill")
                .font(.title)
                .foregroundStyle(WidgetTheme.accent)
            Spacer()
            Text("Surprise Me")
                .font(.headline)
            Button(intent: ListenifyWidgetActionIntent(action: .surpriseMe)) {
                Label("Roll", systemImage: "play.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(WidgetTheme.accent.opacity(0.15), in: Capsule())
                    .foregroundStyle(WidgetTheme.accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(OpenTuneDeepLink.dj.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}

// MARK: - Search

struct SearchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ListenifyWidgetKind.search, provider: ListenifyWidgetProvider()) { entry in
            SearchWidgetView(entry: entry)
        }
        .configurationDisplayName("Search Listenify")
        .description("Jump straight into Listenify Search.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct SearchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "magnifyingglass")
                        .font(.title3.bold())
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Listenify", systemImage: "magnifyingglass")
                        .font(.caption.bold())
                    Text("Search your music")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                Label("Search Listenify", systemImage: "magnifyingglass")
            }
        }
        .widgetURL(OpenTuneDeepLink.search(query: nil).url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }
}
