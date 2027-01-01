import Foundation

/// One rendered complication state. `isRedacted` records that privacy removed
/// music details; `hasData` is false when the snapshot has nothing real yet.
public struct WFKComplicationContent: Codable, Hashable, Sendable {
    public var kind: WFKComplicationKind
    public var header: String
    public var title: String
    public var subtitle: String
    public var symbol: String
    public var deepLinkURLString: String
    public var isRedacted: Bool
    public var hasData: Bool
    public var progress: Double?
    /// Optional App Group artwork file rendered by the complication (for
    /// example the last known album artwork). The widget falls back to a
    /// symbol when the file is missing.
    public var artworkFileName: String?

    public init(
        kind: WFKComplicationKind,
        header: String,
        title: String,
        subtitle: String,
        symbol: String,
        deepLinkURLString: String,
        isRedacted: Bool = false,
        hasData: Bool = true,
        progress: Double? = nil,
        artworkFileName: String? = nil
    ) {
        self.kind = kind
        self.header = header
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.deepLinkURLString = deepLinkURLString
        self.isRedacted = isRedacted
        self.hasData = hasData
        self.progress = progress
        self.artworkFileName = artworkFileName
    }
}

public struct WFKTimelineEntryModel: Codable, Hashable, Sendable {
    public var date: Date
    public var content: WFKComplicationContent
    public var isPlaceholder: Bool
    public var refreshAfter: Date?

    public init(date: Date, content: WFKComplicationContent, isPlaceholder: Bool = false, refreshAfter: Date? = nil) {
        self.date = date
        self.content = content
        self.isPlaceholder = isPlaceholder
        self.refreshAfter = refreshAfter
    }
}

public struct WFKTimelinePlan: Sendable {
    public var entries: [WFKTimelineEntryModel]
    public var refreshDate: Date

    public init(entries: [WFKTimelineEntryModel], refreshDate: Date) {
        self.entries = entries
        self.refreshDate = refreshDate
    }
}

/// Pure timeline logic: turns a cached snapshot into meaningful complication
/// entries and a conservative refresh date. It never fetches, never loops, and
/// never asks widgetOS to refresh faster than the minimum interval.
public enum WFKTimelinePlanner {
    /// WidgetKit budgets refreshes; 15 minutes is the shortest interval
    /// Listenify ever asks for.
    public static let minimumRefreshInterval: TimeInterval = 15 * 60
    public static let maximumRefreshInterval: TimeInterval = 6 * 60 * 60
    /// Reload requests for the same content are coalesced for a minute.
    public static let minimumReloadGap: TimeInterval = 60

    // MARK: Content

    public static func placeholder(for kind: WFKComplicationKind) -> WFKComplicationContent {
        WFKComplicationContent(
            kind: kind,
            header: "LISTENIFY",
            title: kind.shortTitle,
            subtitle: "Listenify",
            symbol: kind.symbol,
            deepLinkURLString: kind.deepLinkURL.absoluteString,
            isRedacted: false,
            hasData: false,
            progress: nil
        )
    }

    private static func present(_ value: String?, privacy: WFKComplicationPrivacy, fallback: String) -> String {
        guard let value else { return fallback }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        switch privacy {
        case .showDetails:
            return trimmed
        case .initialsOnly:
            return privacy.redact(trimmed)
        case .hidden:
            return fallback
        }
    }

    public static func minutesText(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let rest = clamped % 60
        if hours > 0 {
            return rest > 0 ? "\(hours)h \(rest)m" : "\(hours)h"
        }
        return "\(rest) min"
    }

    public static func content(for kind: WFKComplicationKind, snapshot: WFKSharedSnapshot) -> WFKComplicationContent {
        let privacy = snapshot.privacy
        let link = kind.deepLinkURL.absoluteString
        let isRedacted = privacy != .showDetails
        func make(header: String, title: String, subtitle: String, hasData: Bool, progress: Double? = nil) -> WFKComplicationContent {
            WFKComplicationContent(
                kind: kind,
                header: header,
                title: title,
                subtitle: subtitle,
                symbol: kind.symbol,
                deepLinkURLString: link,
                isRedacted: isRedacted,
                hasData: hasData,
                progress: progress
            )
        }
        let playback = snapshot.playback
        let library = snapshot.library
        let stats = snapshot.statistics
        let device = snapshot.device
        let hasPlayback = playback?.title?.isEmpty == false

        switch kind {
        case .nowPlaying:
            let title = present(playback?.title, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "Nothing Playing")
            let artist = present(playback?.artist, privacy: privacy, fallback: privacy == .hidden ? "" : "Tap to open Listenify")
            let header = playback?.isPlaying == true ? "NOW PLAYING" : (hasPlayback ? "PAUSED" : "LISTENIFY")
            var progress: Double?
            if let position = playback?.position, let duration = playback?.duration, duration > 0 {
                progress = min(max(position / duration, 0), 1)
            }
            return make(header: header, title: title, subtitle: artist, hasData: hasPlayback, progress: progress)

        case .currentSong:
            return make(
                header: "NOW PLAYING",
                title: present(playback?.title, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "Nothing Playing"),
                subtitle: present(playback?.artist, privacy: privacy, fallback: "Open Listenify"),
                hasData: hasPlayback
            )

        case .currentArtist:
            return make(
                header: "ARTIST",
                title: present(playback?.artist, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "No Artist"),
                subtitle: present(playback?.title, privacy: privacy, fallback: "Open Listenify"),
                hasData: playback?.artist?.isEmpty == false
            )

        case .currentAlbum:
            return make(
                header: "ALBUM",
                title: present(playback?.album, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "No Album"),
                subtitle: present(playback?.artist, privacy: privacy, fallback: "Open Listenify"),
                hasData: playback?.album?.isEmpty == false
            )

        case .albumArtwork:
            var content = make(
                header: "COVER",
                title: present(playback?.title, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "No Artwork"),
                subtitle: present(playback?.artist, privacy: privacy, fallback: "Open Listenify"),
                hasData: playback?.artworkID?.isEmpty == false
            )
            if content.hasData, privacy == .showDetails {
                content.artworkFileName = WFKSharedArtwork.currentArtworkFileName
            }
            return content

        case .playbackStatus:
            let status: String
            if hasPlayback {
                status = playback?.isPlaying == true ? "Playing" : "Paused"
            } else {
                status = "Open Listenify"
            }
            return make(
                header: "LISTENIFY",
                title: status,
                subtitle: present(playback?.title, privacy: privacy, fallback: privacy == .hidden ? "" : "Tap to play"),
                hasData: hasPlayback
            )

        case .openPlayer:
            return make(
                header: "OPEN PLAYER",
                title: hasPlayback ? "Now Playing" : "Open Listenify",
                subtitle: present(playback?.title, privacy: privacy, fallback: "Tap to open the player"),
                hasData: true
            )

        case .favorites:
            return make(
                header: "FAVORITES",
                title: "\(library?.favoriteCount ?? 0)",
                subtitle: privacy == .hidden ? "Tap to open" : "liked songs",
                hasData: (library?.favoriteCount ?? 0) > 0
            )

        case .recentlyPlayed:
            return make(
                header: "RECENTLY PLAYED",
                title: present(library?.recentlyPlayedTitle, privacy: privacy, fallback: "Open Listenify"),
                subtitle: "Tap to see your recents",
                hasData: library?.recentlyPlayedTitle?.isEmpty == false
            )

        case .recentlyAdded:
            return make(
                header: "RECENTLY ADDED",
                title: present(library?.recentlyAddedTitle, privacy: privacy, fallback: "Open Listenify"),
                subtitle: "Tap to open your library",
                hasData: library?.recentlyAddedTitle?.isEmpty == false
            )

        case .libraryShortcut:
            return make(
                header: "LIBRARY",
                title: "\(library?.songCount ?? 0) songs",
                subtitle: "\(library?.playlistCount ?? 0) playlists",
                hasData: (library?.songCount ?? 0) > 0
            )

        case .playlistShortcut:
            return make(
                header: "PLAYLIST",
                title: present(library?.favoritePlaylistName, privacy: privacy, fallback: "Open Playlists"),
                subtitle: "Tap to open your playlists",
                hasData: library?.favoritePlaylistName?.isEmpty == false
            )

        case .downloadedMusic:
            let count = library?.downloadedCount ?? 0
            return make(
                header: "DOWNLOADED",
                title: "\(count)",
                subtitle: count == 0 ? "Nothing downloaded" : "songs on this Apple Watch",
                hasData: count > 0
            )

        case .offlineLibrary:
            let count = library?.downloadedCount ?? 0
            return make(
                header: "OFFLINE",
                title: count > 0 ? "Ready" : "Sync Needed",
                subtitle: "\(count) songs offline",
                hasData: count > 0
            )

        case .launchDJ:
            return make(header: "DJ", title: "Open DJ", subtitle: "Let the DJ pick what plays next", hasData: true)

        case .smartShuffle:
            return make(header: "SHUFFLE", title: "Smart Shuffle", subtitle: "Open Listenify to change shuffle", hasData: true)

        case .musicDiscovery:
            return make(header: "DISCOVER", title: "Find Music", subtitle: "Open Listenify search", hasData: true)

        case .quickPicks:
            return make(header: "QUICK PICKS", title: "Play Something", subtitle: "Open Listenify", hasData: true)

        case .internetRadio:
            return make(header: "RADIO", title: "Listenify Radio", subtitle: "Tap to open radio", hasData: true)

        case .listeningTime:
            let minutes = stats?.listenedMinutes ?? 0
            return make(
                header: "LISTENING TIME",
                title: minutes > 0 ? minutesText(minutes) : "—",
                subtitle: minutes > 0 ? "total listening time" : "No listening yet",
                hasData: minutes > 0
            )

        case .songsPlayed:
            let plays = stats?.songsPlayed ?? 0
            return make(
                header: "SONGS PLAYED",
                title: "\(plays)",
                subtitle: plays == 1 ? "play" : "plays",
                hasData: plays > 0
            )

        case .topArtist:
            return make(
                header: "TOP ARTIST",
                title: present(stats?.topArtist, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "No listening yet"),
                subtitle: "Tap to see statistics",
                hasData: stats?.topArtist?.isEmpty == false
            )

        case .topSong:
            let song = present(stats?.topSongTitle, privacy: privacy, fallback: privacy == .hidden ? "Listenify" : "No listening yet")
            let artist = present(stats?.topSongArtist, privacy: privacy, fallback: "Top song")
            return make(
                header: "TOP SONG",
                title: song,
                subtitle: artist,
                hasData: stats?.topSongTitle?.isEmpty == false
            )

        case .rewindSummary:
            let minutes = stats?.listenedMinutes ?? 0
            let plays = stats?.songsPlayed ?? 0
            return make(
                header: "REWIND",
                title: minutes > 0 ? minutesText(minutes) : "—",
                subtitle: stats != nil ? "\(plays) plays" : "No listening yet",
                hasData: stats != nil
            )

        case .dailyListeningActivity:
            let today = stats?.listenedTodayMinutes ?? 0
            let plays = stats?.playsToday ?? 0
            let goal = max(120, stats?.dailyMinutes.max() ?? 0, 1)
            let progress = stats == nil ? nil : min(max(Double(today) / Double(goal), 0), 1)
            return make(
                header: "TODAY",
                title: "\(today) min",
                subtitle: plays == 1 ? "1 play today" : "\(plays) plays today",
                hasData: stats != nil,
                progress: progress
            )

        case .downloadStatus:
            let active = device?.downloadActiveCount ?? 0
            let stored = device?.downloadedCount ?? library?.downloadedCount ?? 0
            return make(
                header: "DOWNLOADS",
                title: active > 0 ? "\(active) active" : "\(stored) on watch",
                subtitle: (device?.pendingTransfers ?? 0) > 0 ? "\(device?.pendingTransfers ?? 0) waiting" : "Tap to manage downloads",
                hasData: true,
                progress: active > 0 ? nil : (stored > 0 ? 1 : 0)
            )

        case .offlineAvailability:
            let ready = device?.isOfflineReady == true
            let stored = device?.downloadedCount ?? library?.downloadedCount ?? 0
            return make(
                header: "OFFLINE",
                title: ready ? "Ready" : "Sync Needed",
                subtitle: "\(stored) songs available",
                hasData: ready
            )

        case .librarySyncStatus:
            return make(
                header: "LIBRARY SYNC",
                title: device?.syncStatusLabel?.isEmpty == false ? device?.syncStatusLabel ?? "Synced" : "Open Listenify",
                subtitle: "Tap to see connection details",
                hasData: device?.syncStatusLabel?.isEmpty == false
            )

        case .watchConnectionStatus:
            let paired = device?.isPaired == true
            let reachable = device?.isPhoneReachable == true
            let title: String
            if !paired {
                title = "Not Set Up"
            } else {
                title = reachable ? "iPhone Connected" : "iPhone Away"
            }
            return make(
                header: "LISTENIFY WATCH",
                title: title,
                subtitle: reachable ? "Tap to open Listenify" : "Offline use is available",
                hasData: paired
            )
        }
    }

    // MARK: Planning

    /// Clamps a refresh interval and aligns daily statistics to the next local
    /// midnight when that is later than the base interval.
    public static func refreshDate(for kind: WFKComplicationKind, now: Date, interval: TimeInterval = minimumRefreshInterval, calendar: Calendar = .current) -> Date {
        let clamped = min(max(interval, minimumRefreshInterval), maximumRefreshInterval)
        let base = now.addingTimeInterval(clamped)
        switch kind {
        case .dailyListeningActivity, .listeningTime, .songsPlayed, .topArtist, .topSong, .rewindSummary:
            guard let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) else {
                return base
            }
            let earliest = now.addingTimeInterval(minimumRefreshInterval)
            return max(earliest, max(base, midnight))
        default:
            return base
        }
    }

    public static func plan(
        for kind: WFKComplicationKind,
        snapshot: WFKSharedSnapshot,
        now: Date = Date(),
        refreshInterval: TimeInterval = minimumRefreshInterval,
        calendar: Calendar = .current
    ) -> WFKTimelinePlan {
        let content = content(for: kind, snapshot: snapshot)
        let next = refreshDate(for: kind, now: now, interval: refreshInterval, calendar: calendar)
        let entry = WFKTimelineEntryModel(date: now, content: content, isPlaceholder: false, refreshAfter: next)
        return WFKTimelinePlan(entries: [entry], refreshDate: next)
    }

    public static func placeholderPlan(for kind: WFKComplicationKind, now: Date = Date()) -> WFKTimelinePlan {
        let entry = WFKTimelineEntryModel(date: now, content: placeholder(for: kind), isPlaceholder: true, refreshAfter: nil)
        return WFKTimelinePlan(entries: [entry], refreshDate: now.addingTimeInterval(minimumRefreshInterval))
    }

    /// Stable signature of everything the complications render. Used to
    /// coalesce reloads so identical snapshots never trigger new reloads.
    public static func snapshotSignature(_ snapshot: WFKSharedSnapshot) -> String {
        var parts: [String] = [
            snapshot.featureEnabled ? "1" : "0",
            snapshot.privacy.rawValue,
            snapshot.activeFaceID ?? "-",
            snapshot.favoriteTemplateIDs.joined(separator: ","),
        ]
        if let p = snapshot.playback {
            parts.append("p:\(p.title ?? "")|\(p.artist ?? "")|\(p.album ?? "")|\(p.artworkID ?? "")|\(p.isPlaying ? 1 : 0)|\(Int(p.position ?? -1))|\(Int(p.duration ?? -1))|\(p.isAvailableOffline ? 1 : 0)")
        } else {
            parts.append("p:-")
        }
        if let l = snapshot.library {
            parts.append("l:\(l.songCount)|\(l.playlistCount)|\(l.favoriteCount)|\(l.downloadedCount)|\(l.recentlyPlayedTitle ?? "")|\(l.recentlyAddedTitle ?? "")|\(l.favoritePlaylistName ?? "")")
        } else {
            parts.append("l:-")
        }
        if let s = snapshot.statistics {
            parts.append("s:\(s.listenedMinutes)|\(s.songsPlayed)|\(s.currentStreakDays)|\(s.topArtist ?? "")|\(s.topSongTitle ?? "")|\(s.topSongArtist ?? "")|\(s.listenedTodayMinutes)|\(s.playsToday)|\(s.dailyMinutes.map(String.init).joined(separator: ","))")
        } else {
            parts.append("s:-")
        }
        if let d = snapshot.device {
            parts.append("d:\(d.downloadActiveCount)|\(d.downloadedCount)|\(d.pendingTransfers)|\(d.isPhoneReachable ? 1 : 0)|\(d.isPaired ? 1 : 0)|\(d.isOfflineReady ? 1 : 0)|\(d.syncStatusLabel ?? "")")
        } else {
            parts.append("d:-")
        }
        return parts.joined(separator: ";")
    }

    /// True when the snapshot changed and enough time passed since the last
    /// reload. This is the single guard the timeline manager uses before
    /// asking WidgetKit to reload.
    public static func shouldReload(
        previous: WFKSharedSnapshot?,
        new: WFKSharedSnapshot,
        lastReloadAt: Date?,
        now: Date = Date(),
        minimumGap: TimeInterval = minimumReloadGap
    ) -> Bool {
        let signature = snapshotSignature(new)
        if let previous, snapshotSignature(previous) == signature {
            return false
        }
        if let lastReloadAt, now.timeIntervalSince(lastReloadAt) < minimumGap {
            return false
        }
        return true
    }
}
