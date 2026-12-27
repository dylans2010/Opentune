import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyListeningSummaryIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Listening Statistics"
    static let description: IntentDescription? = IntentDescription(
        "Returns the person's real Listenify listening statistics for a period: minutes listened, plays, distinct songs and artists, the most-played song, artist, album and genre, active days, listening streaks, and newly discovered artists. Periods: today, yesterday, this or last week, month or year, and all time. Read-only.",
        categoryName: "Rewind",
        searchKeywords: ["how much music have I listened to", "listening time", "most played song", "most listened artist", "favorite genre", "listening streak", "my stats"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Period", description: "The period to report on.", default: .thisMonth)
    var period: ListenifyPeriod

    static var parameterSummary: some ParameterSummary {
        Summary("Get Listenify listening statistics for \(\.$period)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyListeningSummary> & ProvidesDialog {
        let summary = try await siri.run(Self.catalog.id) { try await $0.statisticsSummary(period).entity }
        guard summary.plays > 0 else {
            return .result(value: summary, dialog: "Listenify has no listening recorded for \(summary.period).")
        }
        let hours = summary.listeningMinutes / 60
        let minutes = summary.listeningMinutes % 60
        if let artist = summary.topArtist, let song = summary.topSong {
            return .result(value: summary, dialog: "\(summary.period): \(hours) hours and \(minutes) minutes across \(summary.plays) plays. Your top artist is \(artist) and your top song is \(song).")
        }
        return .result(value: summary, dialog: "\(summary.period): \(hours) hours and \(minutes) minutes across \(summary.plays) plays.")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyListeningSummaryIntent.self, .rewind, "chart.line.uptrend.xyaxis",
        examples: [
            "How much music have I listened to this year in Listenify?",
            "Who is my most-listened artist in Listenify?",
            "What's my most-played song this month in Listenify?",
            "What's my listening streak in Listenify?",
            "What's my favorite genre in Listenify?",
        ],
        parameters: [.optional("Period", "Today, Yesterday, This Week, Last Week, This Month, Last Month, This Year, Last Year or All Time. Defaults to This Month.")],
        content: ["Listening statistics"], features: [.statistics],
        keywords: ["statistics", "rewind", "listening time", "top artist", "top song", "genre", "streak", "daily", "weekly", "monthly", "yearly"],
        preview: .listeningThisMonth
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyChartIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Personal Chart"
    static let description: IntentDescription? = IntentDescription(
        "Returns one of the person's ranked Listenify charts for a period, most played first: top songs, top artists, top albums, top genres, or artists first heard in that period. Each line has the rank, the name and the play count. Read-only.",
        categoryName: "Rewind",
        searchKeywords: ["top songs", "top artists", "top albums", "my charts", "new artists I discovered"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Chart", description: "Which ranking to return: top songs, artists, albums, genres, or newly discovered artists.")
    var chart: ListenifyChartKind

    @Parameter(title: "Period", description: "The period the ranking covers, such as this month or last year.", default: .thisMonth)
    var period: ListenifyPeriod

    @Parameter(title: "Limit", description: "How many entries to return, from 1 to 50.", default: 5, inclusiveRange: (1, 50))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Get my \(\.$chart) for \(\.$period) in Listenify") {
            \.$limit
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[String]> & ProvidesDialog {
        let lines = try await siri.run(Self.catalog.id) { manager in
            try await manager.chart(chart, period: period, limit: limit).enumerated().map { index, entry in
                let name = [entry.name, entry.subtitle].compactMap { $0 }.joined(separator: " — ")
                return String(localized: "\(index + 1). \(name) (\(entry.plays) plays)")
            }
        }
        return .result(value: lines, dialog: "\(lines.prefix(5).joined(separator: " "))")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyChartIntent.self, .rewind, "list.number",
        examples: [
            "What are my top songs this month in Listenify?",
            "Who are my top artists this year in Listenify?",
            "Which artists did I discover this month in Listenify?",
        ],
        parameters: [
            .required("Chart", "Top Songs, Top Artists, Top Albums, Top Genres or Newly Discovered Artists."),
            .optional("Period", "Defaults to This Month."),
            .optional("Limit", "Up to 50 entries. Defaults to 5."),
        ],
        content: ["Listening statistics"], features: [.statistics],
        keywords: ["charts", "top", "ranking", "discovered"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct PlayListenifyTopSongsIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Listenify Top Songs"
    static let description: IntentDescription? = IntentDescription(
        "Plays the person's most-listened songs in Listenify for a period, most played first, taken from real listening statistics.",
        categoryName: "Rewind",
        searchKeywords: ["play my top songs", "play my most listened songs", "play my most played"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Period", description: "The period whose most-played songs to play, such as this month or this year.", default: .thisMonth)
    var period: ListenifyPeriod

    static var parameterSummary: some ParameterSummary {
        Summary("Play my top songs from \(\.$period) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { manager in
            let songs = try await manager.topSongs(period, limit: 50)
            try manager.start(songs, source: .named(String(localized: "Top Songs"), icon: "chart.bar.fill"))
            return songs.count
        }
        return .result(value: count, dialog: "Playing your top \(count) songs.")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyTopSongsIntent.self, .rewind, "play.square.stack",
        examples: ["Play my top songs from this month in Listenify", "Play my most-listened songs this year in Listenify"],
        parameters: [.optional("Period", "Defaults to This Month.")],
        content: ["Listening statistics"], features: [.statistics],
        keywords: ["top songs", "most played", "play"]
    )
}

@available(iOS 27.3, *)
struct CreateListenifyTopSongsPlaylistIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Playlist from Top Songs"
    static let description: IntentDescription? = IntentDescription(
        "Creates a playlist from the person's most-played songs in a period, using Listenify's real listening statistics.",
        categoryName: "Rewind"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Period", default: .thisYear)
    var period: ListenifyPeriod

    @Parameter(title: "Name")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Listenify playlist of my top songs from \(\.$period)") {
            \.$name
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id) { manager in
            let songs = try await manager.topSongs(period, limit: 50)
            let periodTitle = String(localized: ListenifyPeriod.caseDisplayRepresentations[period]?.title ?? "")
            return manager.entity(try manager.createPlaylist(named: name ?? String(localized: "Top Songs · \(periodTitle)"), songs: songs))
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyTopSongsPlaylistIntent.self, .rewind, "text.badge.star",
        examples: ["Make a playlist of my top songs this year in Listenify"],
        parameters: [.optional("Period", "Defaults to This Year."), .optional("Name", "Name for the playlist.")],
        content: ["Listening statistics"], features: [.statistics, .playlists],
        keywords: ["top songs", "playlist", "rewind"]
    )
}

@available(iOS 27.3, *)
struct OpenListenifyRewindIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Open Listenify Rewind"
    static let description: IntentDescription? = IntentDescription(
        "Opens Rewind, Listenify's listening statistics, or its yearly Replay recap.",
        categoryName: "Rewind"
    )
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Show Replay", description: "On to open the yearly Replay recap instead of the Rewind overview.", default: false)
    var replay: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Open Listenify Rewind") {
            \.$replay
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        try await siri.run(Self.catalog.id) { try $0.open(replay ? .rewindReplay : .rewind) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        OpenListenifyRewindIntent.self, .rewind, "clock.arrow.circlepath",
        examples: ["Open Rewind in Listenify", "Show my Listenify Rewind", "Open my yearly Replay in Listenify"],
        parameters: [.optional("Show Replay", "Open the yearly recap.")],
        features: [.statistics], foreground: true,
        keywords: ["rewind", "replay", "statistics", "recap", "yearly report"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let rewindIntents: [any SiriCataloguedIntent.Type] = [
        GetListenifyListeningSummaryIntent.self, GetListenifyChartIntent.self, PlayListenifyTopSongsIntent.self,
        CreateListenifyTopSongsPlaylistIntent.self, OpenListenifyRewindIntent.self,
    ]
}
