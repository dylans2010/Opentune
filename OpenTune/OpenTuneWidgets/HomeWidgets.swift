import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Now Playing

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.nowPlaying,
            intent: NowPlayingConfigurationIntent.self,
            provider: ListenifyWidgetProvider<NowPlayingConfigurationIntent>()
        ) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("See what's playing and control playback from your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<NowPlayingConfigurationIntent>

    private var config: NowPlayingConfigurationIntent { entry.configuration }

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
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    if config.showArtwork {
                        WidgetArtwork(file: song.artworkFile, size: 40)
                    }
                    Spacer()
                    playPauseButton(snapshot: snapshot, size: 30)
                }
                Spacer(minLength: 0)
                titleBlock(song: song, headline: .headline, subline: .caption)
                if config.showProgress {
                    WidgetProgressBar(snapshot: snapshot)
                }
                if config.showControls {
                    toggleRow(snapshot: snapshot, compact: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemLarge:
            VStack(spacing: 8) {
                if config.showArtwork {
                    WidgetArtwork(file: song.artworkFile, size: 160)
                }
                titleBlock(song: song, headline: .headline, subline: .caption)
                if config.showProgress {
                    progressWithTimes(snapshot: snapshot)
                }
                if config.showControls {
                    transportRow(snapshot: snapshot)
                    toggleRow(snapshot: snapshot, compact: false)
                }
                if let sleepAt = snapshot.sleepAt {
                    sleepChip(sleepAt: sleepAt)
                }
                if config.showUpNext, !snapshot.upNext.isEmpty {
                    VStack(spacing: 4) {
                        WidgetHeader(title: "Up Next", icon: "list.bullet")
                        ForEach(Array(snapshot.upNext.prefix(2))) { next in
                            WidgetSongRow(song: next)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            HStack(spacing: 12) {
                if config.showArtwork {
                    WidgetArtwork(file: song.artworkFile, size: 116)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        titleBlock(song: song, headline: .headline, subline: .caption)
                        Spacer()
                        if let sleepAt = snapshot.sleepAt {
                            sleepChip(sleepAt: sleepAt)
                        }
                    }
                    if config.showProgress {
                        progressWithTimes(snapshot: snapshot)
                    }
                    if config.showControls {
                        transportRow(snapshot: snapshot)
                        toggleRow(snapshot: snapshot, compact: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func titleBlock(song: ListenifyWidgetSong, headline: Font, subline: Font) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(song.title).font(headline).lineLimit(1)
                if song.isExplicit {
                    Image(systemName: "e.square.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text(song.albumName.map { "\(song.artist) · \($0)" } ?? song.artist)
                .font(subline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func transportRow(snapshot: ListenifyWidgetSnapshot) -> some View {
        HStack(spacing: 0) {
            Button(intent: ListenifyWidgetActionIntent(action: .previousSong)) {
                WidgetTransportButton(systemImage: "backward.fill")
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Button(intent: ListenifyWidgetActionIntent(action: .seekBackward15)) {
                WidgetTransportButton(systemImage: "gobackward.15")
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            playPauseButton(snapshot: snapshot, size: 44)
            Spacer(minLength: 0)
            Button(intent: ListenifyWidgetActionIntent(action: .seekForward15)) {
                WidgetTransportButton(systemImage: "goforward.15")
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Button(intent: ListenifyWidgetActionIntent(action: .nextSong)) {
                WidgetTransportButton(systemImage: "forward.fill")
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: 280)
    }

    @ViewBuilder
    private func toggleRow(snapshot: ListenifyWidgetSnapshot, compact: Bool) -> some View {
        let size: CGFloat = compact ? 26 : 30
        HStack(spacing: compact ? 10 : 16) {
            Button(intent: ListenifyWidgetActionIntent(action: .toggleShuffle)) {
                WidgetTransportButton(systemImage: "shuffle", size: size, active: snapshot.shuffled)
            }
            .buttonStyle(.plain)
            Button(intent: ListenifyWidgetActionIntent(action: .toggleRepeat)) {
                WidgetTransportButton(
                    systemImage: snapshot.repeatMode == "one" ? "repeat.1" : "repeat",
                    size: size,
                    active: snapshot.isRepeating
                )
            }
            .buttonStyle(.plain)
            if config.showLikeButton {
                Button(intent: ListenifyWidgetActionIntent(action: .likeCurrentSong)) {
                    WidgetTransportButton(
                        systemImage: snapshot.likedCurrent ? "heart.fill" : "heart",
                        size: size,
                        active: snapshot.likedCurrent
                    )
                }
                .buttonStyle(.plain)
            }
            if !compact {
                Button(intent: ListenifyWidgetActionIntent(action: .startRadioFromCurrent)) {
                    WidgetTransportButton(systemImage: "antenna.radiowaves.left.and.right", size: size, active: snapshot.radioName != nil)
                }
                .buttonStyle(.plain)
                Button(intent: ListenifyWidgetActionIntent(action: .sleepTimer30)) {
                    WidgetTransportButton(systemImage: "moon.zzz.fill", size: size, active: snapshot.sleepAt != nil)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func progressWithTimes(snapshot: ListenifyWidgetSnapshot) -> some View {
        VStack(spacing: 2) {
            WidgetProgressBar(snapshot: snapshot)
            if snapshot.durationSeconds > 1 {
                HStack {
                    Text(Self.timeString(min(snapshot.positionSeconds, snapshot.durationSeconds)))
                    Spacer()
                    Text("-" + Self.timeString(max(0, snapshot.durationSeconds - snapshot.positionSeconds)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private func sleepChip(sleepAt: Date) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "moon.zzz.fill")
            Text(sleepAt, style: .timer)
        }
        .font(.caption2.bold().monospacedDigit())
        .foregroundStyle(WidgetTheme.accent)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(WidgetTheme.accent.opacity(0.15), in: Capsule())
    }

    private static func timeString(_ seconds: Double) -> String {
        let t = max(0, Int(seconds))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    @ViewBuilder
    private func playPauseButton(snapshot: ListenifyWidgetSnapshot, size: CGFloat) -> some View {
        Button(intent: ListenifyWidgetActionIntent(action: .playPause)) {
            WidgetTransportButton(systemImage: snapshot.isPlaying ? "pause.fill" : "play.fill", size: size)
        }
        .buttonStyle(.plain)
    }

    private func radioView(name: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if config.showArtwork {
                    WidgetArtwork(file: nil, size: family == .systemSmall ? 42 : 72, icon: "dot.radiowaves.left.and.right")
                }
                Spacer()
                playPauseButton(snapshot: entry.snapshot ?? .empty, size: 34)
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
                Button(intent: ListenifyWidgetActionIntent(action: .resumePlayback)) {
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.upNext,
            intent: SongListConfigurationIntent.self,
            provider: ListenifyWidgetProvider<SongListConfigurationIntent>()
        ) { entry in
            UpNextWidgetView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("See and play the songs coming up in your queue.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct UpNextWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<SongListConfigurationIntent>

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
                    if entry.configuration.showHeader {
                        WidgetHeader(title: "Up Next", icon: "list.bullet")
                    }
                    let rows = family == .systemLarge ? 5 : 3
                    ForEach(Array(snapshot.upNext.prefix(rows))) { song in
                        WidgetSongRow(song: song, showArtwork: entry.configuration.showArtwork)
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.recentlyPlayed,
            intent: SongListConfigurationIntent.self,
            provider: ListenifyWidgetProvider<SongListConfigurationIntent>()
        ) { entry in
            RecentlyPlayedWidgetView(entry: entry)
        }
        .configurationDisplayName("Recently Played")
        .description("Jump back into the songs you played most recently.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct RecentlyPlayedWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<SongListConfigurationIntent>

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        Group {
            if entry.snapshot == nil {
                WidgetPlaceholderBody()
            } else if snapshot.recent.isEmpty {
                WidgetEmptyState(icon: "clock.arrow.circlepath", title: "Nothing played yet")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if entry.configuration.showHeader {
                        WidgetHeader(title: "Recently Played", icon: "clock.arrow.circlepath")
                    }
                    let rows = family == .systemLarge ? 5 : 3
                    ForEach(Array(snapshot.recent.prefix(rows))) { song in
                        WidgetSongRow(song: song, showArtwork: entry.configuration.showArtwork)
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.quickActions,
            intent: QuickActionsConfigurationIntent.self,
            provider: ListenifyWidgetProvider<QuickActionsConfigurationIntent>()
        ) { entry in
            QuickActionsWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Actions")
        .description("Resume, shuffle, start the DJ, or open Search in one tap.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct QuickActionsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<QuickActionsConfigurationIntent>

    var body: some View {
        let actions = entry.configuration.actions
        let cells = family == .systemSmall ? Array(actions.prefix(4)) : actions
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible()), count: family == .systemSmall ? 2 : 3),
            spacing: 8
        ) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, action in
                actionCell(action)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(OpenTuneDeepLink.nowPlaying.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }

    @ViewBuilder
    private func actionCell(_ action: ListenifyWidgetAction) -> some View {
        if let deepLink = action.deepLink {
            Link(destination: deepLink.url) {
                QuickActionCell(icon: action.systemImage, title: action.displayTitle)
            }
        } else {
            Button(intent: ListenifyWidgetActionIntent(action: action)) {
                QuickActionCell(icon: action.systemImage, title: action.displayTitle)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Listening Stats

struct ListeningStatsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.statistics,
            intent: StatsConfigurationIntent.self,
            provider: ListenifyWidgetProvider<StatsConfigurationIntent>()
        ) { entry in
            ListeningStatsWidgetView(entry: entry)
        }
        .configurationDisplayName("Listening Stats")
        .description("Today's listening time, plays, and your streak.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct ListeningStatsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<StatsConfigurationIntent>

    private var config: StatsConfigurationIntent { entry.configuration }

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
                    Text(rectSubtitle(snapshot: snapshot))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemMedium:
                HStack(spacing: 10) {
                    statCell(value: "\(snapshot.todayMinutes)", unit: "min", label: "Today")
                    statCell(value: "\(snapshot.todayPlays)", unit: "plays", label: "Today")
                    if config.showStreak {
                        statCell(value: "\(snapshot.streakDays)", unit: "days", label: "Streak")
                    }
                    if config.showTotal {
                        statCell(value: "\(snapshot.totalHours)", unit: "h", label: "All Time")
                    }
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
                    Text(smallSubtitle(snapshot: snapshot))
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

    private func rectSubtitle(snapshot: ListenifyWidgetSnapshot) -> String {
        var parts: [String] = []
        if config.showStreak { parts.append("\(snapshot.streakDays)-day streak") }
        if config.showTotal { parts.append("\(snapshot.totalHours) h total") }
        return parts.isEmpty ? "Tap for statistics" : parts.joined(separator: " · ")
    }

    private func smallSubtitle(snapshot: ListenifyWidgetSnapshot) -> String {
        var parts = ["\(snapshot.todayPlays) plays"]
        if config.showStreak { parts.append("\(snapshot.streakDays)d streak") }
        if config.showTotal { parts.append("\(snapshot.totalHours)h all time") }
        return parts.joined(separator: " · ")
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.topTrack,
            intent: TopTrackConfigurationIntent.self,
            provider: ListenifyWidgetProvider<TopTrackConfigurationIntent>()
        ) { entry in
            TopTrackWidgetView(entry: entry)
        }
        .configurationDisplayName("Top Track")
        .description("Your most-played song — tap to play it.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TopTrackWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<TopTrackConfigurationIntent>

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        let song = snapshot.topSongs.first
        let config = entry.configuration
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if config.showArtwork,
                       let url = ListenifyWidgetArtwork.url(for: song?.artworkFile),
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
                    Text(songSubtitle(song, showPlays: config.showPlays))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryInline:
                Label(song.map { "\($0.title) · \($0.artist)" } ?? "No top track yet", systemImage: "chart.bar.fill")
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        WidgetHeader(title: "Top Track", icon: "chart.bar.fill")
                        Spacer()
                        if config.showArtwork {
                            WidgetArtwork(file: song?.artworkFile, size: 44)
                        }
                    }
                    Spacer()
                    Text(song?.title ?? "Nothing played yet")
                        .font(.headline)
                        .lineLimit(2)
                    if let song {
                        Text(songSubtitle(song, showPlays: config.showPlays))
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

    private func songSubtitle(_ song: ListenifyWidgetSong?, showPlays: Bool) -> String {
        guard let song else { return "" }
        return showPlays && song.playCount > 0 ? "\(song.artist) · \(song.playCount) plays" : song.artist
    }
}

// MARK: - Favorites

struct FavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.favorites,
            intent: SongListConfigurationIntent.self,
            provider: ListenifyWidgetProvider<SongListConfigurationIntent>()
        ) { entry in
            FavoritesWidgetView(entry: entry)
        }
        .configurationDisplayName("Liked Songs")
        .description("Your liked songs, one tap from playing.")
        .supportedFamilies([.systemMedium])
    }
}

struct FavoritesWidgetView: View {
    let entry: ListenifyWidgetEntry<SongListConfigurationIntent>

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
                        if entry.configuration.showHeader {
                            WidgetHeader(title: "Liked Songs", icon: "heart.fill")
                        }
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
                        WidgetSongRow(song: song, showArtwork: entry.configuration.showArtwork)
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.downloads,
            intent: DownloadsConfigurationIntent.self,
            provider: ListenifyWidgetProvider<DownloadsConfigurationIntent>()
        ) { entry in
            DownloadsWidgetView(entry: entry)
        }
        .configurationDisplayName("Downloads")
        .description("Your offline library — size and one-tap playback.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

struct DownloadsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<DownloadsConfigurationIntent>

    var body: some View {
        let snapshot = entry.snapshot ?? .empty
        let config = entry.configuration
        Group {
            if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Downloads", systemImage: "arrow.down.circle.fill")
                        .font(.caption.bold())
                    Text("\(snapshot.downloadedCount) songs")
                        .font(.headline)
                    if config.showSize {
                        Text("\(snapshot.downloadedMB) MB offline")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        WidgetHeader(title: "Downloads", icon: "arrow.down.circle.fill")
                        Spacer()
                        if config.showPlayButton, snapshot.downloadedCount > 0 {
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
                    Text(config.showSize ? "songs · \(snapshot.downloadedMB) MB" : "songs offline")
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.dj,
            intent: DJConfigurationIntent.self,
            provider: ListenifyWidgetProvider<DJConfigurationIntent>()
        ) { entry in
            DJWidgetView(entry: entry)
        }
        .configurationDisplayName("Listenify DJ")
        .description("Start or stop your personal DJ from the Home or Lock Screen.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct DJWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<DJConfigurationIntent>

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
                    Button(intent: ListenifyWidgetActionIntent(
                        action: snapshot.djActive ? .stopDJ : .startDJ,
                        djMode: entry.configuration.mode
                    )) {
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.streak,
            intent: StreakConfigurationIntent.self,
            provider: ListenifyWidgetProvider<StreakConfigurationIntent>()
        ) { entry in
            StreakWidgetView(entry: entry)
        }
        .configurationDisplayName("Listening Streak")
        .description("How many days in a row you've listened.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct StreakWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<StreakConfigurationIntent>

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
                    if entry.configuration.showLongest {
                        Text(snapshot.streakDays > 0 ? "Best: \(snapshot.longestStreakDays) days" : "Play a song today")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.surprise,
            intent: SurpriseConfigurationIntent.self,
            provider: ListenifyWidgetProvider<SurpriseConfigurationIntent>()
        ) { entry in
            SurpriseWidgetView(entry: entry)
        }
        .configurationDisplayName("Surprise Me")
        .description("Roll the dice — the DJ picks a direction for you.")
        .supportedFamilies([.systemSmall])
    }
}

struct SurpriseWidgetView: View {
    let entry: ListenifyWidgetEntry<SurpriseConfigurationIntent>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "dice.fill")
                .font(.title)
                .foregroundStyle(WidgetTheme.accent)
            Spacer()
            Text("Surprise Me")
                .font(.headline)
            Button(intent: ListenifyWidgetActionIntent(action: .surpriseMe, djMode: entry.configuration.mode)) {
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
        AppIntentConfiguration(
            kind: ListenifyWidgetKind.search,
            intent: SearchConfigurationIntent.self,
            provider: ListenifyWidgetProvider<SearchConfigurationIntent>()
        ) { entry in
            SearchWidgetView(entry: entry)
        }
        .configurationDisplayName("Search Listenify")
        .description("Jump straight into Listenify Search.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct SearchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListenifyWidgetEntry<SearchConfigurationIntent>

    private var deepLink: OpenTuneDeepLink { entry.configuration.target.deepLink }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: icon)
                        .font(.title3.bold())
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Listenify", systemImage: icon)
                        .font(.caption.bold())
                    Text(label)
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                Label(label, systemImage: icon)
            }
        }
        .widgetURL(deepLink.url)
        .containerBackground(WidgetTheme.background, for: .widget)
    }

    private var icon: String {
        switch entry.configuration.target {
        case .search: return "magnifyingglass"
        case .nowPlaying: return "play.rectangle.fill"
        case .library: return "music.note.list"
        case .queue: return "list.bullet"
        case .statistics: return "chart.xyaxis.line"
        case .liked: return "heart.fill"
        }
    }

    private var label: String {
        switch entry.configuration.target {
        case .search: return "Search your music"
        case .nowPlaying: return "Now Playing"
        case .library: return "Open your Library"
        case .queue: return "See what's up next"
        case .statistics: return "Listening statistics"
        case .liked: return "Liked Songs"
        }
    }
}
