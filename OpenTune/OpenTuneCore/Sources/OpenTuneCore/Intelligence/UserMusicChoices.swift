import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Model

/// The discovery rows OpenTune can build from real user activity and catalog
/// content. This is a capability list, not a fixed layout: the engine only
/// emits a row when it can ground it in data the user actually produced.
public enum UserMusicChoiceKind: String, Codable, CaseIterable, Sendable {
    case moreForYou
    case dailyMix
    case favoriteArtists
    case genres
    case rediscover
    case recents
    case forgottenFavorites
    case deepCuts
    case hiddenGems
    case newReleases
    case newArtists
    case similarArtists
    case throwbacks
    case morningMix
    case nightMix
    case weekendMix
    case workout
    case chill
    case focus
    case explore
    case radio
    case moodStations
    case playlists
    case songCollections
    case genreExplorations
    case artistDiscovery
}

public enum UserMusicChoiceCategory: String, Codable, Hashable, Sendable {
    case songs
    case playlists
    case artists
    case genres
    case songCollections
    case similarArtists
    case genreExplorations
}

public enum UserMusicChoiceLayout: String, Codable, Sendable {
    /// Artwork-first hero cards (For You Right Now / More for You).
    case hero
    /// Standard horizontal shelf.
    case shelf
    /// Compact row of square artwork.
    case compact
}

public struct UserMusicChoiceCollection: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var genre: String?
    public var thumbnailUrl: String?
    public var songs: [Song]
    public var browseId: String?

    public init(
        id: String,
        title: String,
        subtitle: String,
        genre: String? = nil,
        thumbnailUrl: String? = nil,
        songs: [Song] = [],
        browseId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.genre = genre
        self.thumbnailUrl = thumbnailUrl ?? songs.first?.thumbnailUrl
        self.songs = songs
        self.browseId = browseId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        genre = try c.decodeIfPresent(String.self, forKey: .genre)
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl) ?? songs.first?.thumbnailUrl
        browseId = try c.decodeIfPresent(String.self, forKey: .browseId)
    }
}

public enum UserMusicChoiceItem: Codable, Hashable, Identifiable, Sendable {
    case song(Song)
    case browse(BrowseItem)
    case collection(UserMusicChoiceCollection)

    public var id: String {
        switch self {
        case .song(let song):
            return "s:" + song.videoId
        case .browse(let item):
            return "b:" + item.browseId
        case .collection(let collection):
            return "c:" + collection.id
        }
    }

    public var title: String {
        switch self {
        case .song(let song): return song.title
        case .browse(let item): return item.title
        case .collection(let collection): return collection.title
        }
    }

    public var subtitle: String {
        switch self {
        case .song(let song): return song.artist
        case .browse(let item): return item.subtitle
        case .collection(let collection): return collection.subtitle
        }
    }

    public var thumbnailUrl: String? {
        switch self {
        case .song(let song): return song.thumbnailUrl
        case .browse(let item): return item.thumbnailUrl
        case .collection(let collection): return collection.thumbnailUrl ?? collection.songs.first?.thumbnailUrl
        }
    }

    public var isCircle: Bool {
        if case .browse(let item) = self {
            return item.type == .artist
        }
        return false
    }

    public var explicit: Bool {
        switch self {
        case .song(let song): return song.isExplicit == true
        case .browse(let item): return item.explicit
        case .collection: return false
        }
    }

    public var asShelfItem: ShelfItem {
        switch self {
        case .song(let song):
            return ShelfItem(
                title: song.title,
                subtitle: song.artist,
                thumbnailUrl: song.thumbnailUrl,
                videoId: song.videoId,
                browseId: nil,
                explicit: song.isExplicit == true
            )
        case .browse(let item):
            return ShelfItem(
                title: item.title,
                subtitle: item.subtitle,
                thumbnailUrl: item.thumbnailUrl,
                videoId: nil,
                browseId: item.browseId,
                explicit: item.explicit
            )
        case .collection(let collection):
            return ShelfItem(
                title: collection.title,
                subtitle: collection.subtitle,
                thumbnailUrl: collection.thumbnailUrl ?? collection.songs.first?.thumbnailUrl,
                videoId: collection.songs.first?.videoId,
                browseId: collection.browseId,
                explicit: false
            )
        }
    }
}

public struct UserMusicChoiceSection: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: UserMusicChoiceKind
    public var category: UserMusicChoiceCategory
    public var title: String
    public var subtitle: String
    public var rationale: String?
    public var layout: UserMusicChoiceLayout
    public var songs: [Song]
    public var items: [UserMusicChoiceItem]
    public var seedArtists: [String]
    /// 0...100, higher is more relevant right now. Used for ordering only.
    public var relevance: Double
    public var batchIndex: Int
    public var generatedAt: Date

    public var resolvedItems: [UserMusicChoiceItem] {
        items.isEmpty ? songs.map { .song($0) } : items
    }

    public init(
        id: String? = nil,
        kind: UserMusicChoiceKind,
        category: UserMusicChoiceCategory = .songs,
        title: String,
        subtitle: String,
        rationale: String? = nil,
        layout: UserMusicChoiceLayout = .shelf,
        songs: [Song] = [],
        items: [UserMusicChoiceItem] = [],
        seedArtists: [String] = [],
        relevance: Double,
        batchIndex: Int = 0,
        generatedAt: Date = Date()
    ) {
        self.id = id ?? "choice-" + kind.rawValue
        self.kind = kind
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.rationale = rationale
        self.layout = layout
        self.songs = songs
        self.items = items
        self.seedArtists = seedArtists
        self.relevance = relevance
        self.batchIndex = batchIndex
        self.generatedAt = generatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(UserMusicChoiceKind.self, forKey: .kind) ?? .moreForYou
        category = try c.decodeIfPresent(UserMusicChoiceCategory.self, forKey: .category) ?? .songs
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "choice-" + kind.rawValue
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        rationale = try c.decodeIfPresent(String.self, forKey: .rationale)
        layout = try c.decodeIfPresent(UserMusicChoiceLayout.self, forKey: .layout) ?? .shelf
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        items = try c.decodeIfPresent([UserMusicChoiceItem].self, forKey: .items) ?? []
        seedArtists = try c.decodeIfPresent([String].self, forKey: .seedArtists) ?? []
        relevance = try c.decodeIfPresent(Double.self, forKey: .relevance) ?? 0
        batchIndex = try c.decodeIfPresent(Int.self, forKey: .batchIndex) ?? 0
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? .distantPast
    }
}

public struct UserMusicChoicesCursor: Codable, Equatable, Sendable {
    public var pageIndex: Int
    public var usedSectionIds: Set<String>
    public var usedVideoIds: Set<String>
    public var usedBrowseIds: Set<String>
    public var exploredGenres: [String]
    public var exploredArtists: [String]
    public var hasMore: Bool

    public static let initial = UserMusicChoicesCursor(
        pageIndex: 0,
        usedSectionIds: [],
        usedVideoIds: [],
        usedBrowseIds: [],
        exploredGenres: [],
        exploredArtists: [],
        hasMore: true
    )

    public init(
        pageIndex: Int = 0,
        usedSectionIds: Set<String> = [],
        usedVideoIds: Set<String> = [],
        usedBrowseIds: Set<String> = [],
        exploredGenres: [String] = [],
        exploredArtists: [String] = [],
        hasMore: Bool = true
    ) {
        self.pageIndex = pageIndex
        self.usedSectionIds = usedSectionIds
        self.usedVideoIds = usedVideoIds
        self.usedBrowseIds = usedBrowseIds
        self.exploredGenres = exploredGenres
        self.exploredArtists = exploredArtists
        self.hasMore = hasMore
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        usedSectionIds = try c.decodeIfPresent(Set<String>.self, forKey: .usedSectionIds) ?? []
        usedVideoIds = try c.decodeIfPresent(Set<String>.self, forKey: .usedVideoIds) ?? []
        usedBrowseIds = try c.decodeIfPresent(Set<String>.self, forKey: .usedBrowseIds) ?? []
        exploredGenres = try c.decodeIfPresent([String].self, forKey: .exploredGenres) ?? []
        exploredArtists = try c.decodeIfPresent([String].self, forKey: .exploredArtists) ?? []
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore) ?? true
    }

    public mutating func record(_ sections: [UserMusicChoiceSection]) {
        for section in sections {
            usedSectionIds.insert(section.id)
            for song in section.songs where !song.videoId.isEmpty {
                usedVideoIds.insert(song.videoId)
            }
            for item in section.items {
                switch item {
                case .song(let song):
                    if !song.videoId.isEmpty { usedVideoIds.insert(song.videoId) }
                case .browse(let browse):
                    usedBrowseIds.insert(browse.browseId)
                    if browse.type == .artist {
                        let key = MusicMemorySnapshot.key(browse.title)
                        if !key.isEmpty && !exploredArtists.contains(key) {
                            exploredArtists.append(key)
                        }
                    }
                case .collection(let collection):
                    if let browseId = collection.browseId { usedBrowseIds.insert(browseId) }
                    for song in collection.songs where !song.videoId.isEmpty {
                        usedVideoIds.insert(song.videoId)
                    }
                    if let genre = collection.genre {
                        let key = MusicMemorySnapshot.key(genre)
                        if !key.isEmpty && !exploredGenres.contains(key) {
                            exploredGenres.append(key)
                        }
                    }
                }
            }
        }
    }
}

public struct UserMusicChoicesSnapshot: Codable, Equatable, Sendable {
    public static let schemaVersion = 2
    public var schemaVersion: Int
    public var generatedAt: Date
    /// Cheap fingerprint of the signals that produced this snapshot. The app
    /// refreshes only when this changes or when the cache age is exceeded.
    public var contextSignature: String
    public var sections: [UserMusicChoiceSection]
    public var cursor: UserMusicChoicesCursor

    public init(
        generatedAt: Date = Date(),
        contextSignature: String,
        sections: [UserMusicChoiceSection],
        cursor: UserMusicChoicesCursor = .initial
    ) {
        schemaVersion = Self.schemaVersion
        self.generatedAt = generatedAt
        self.contextSignature = contextSignature
        self.sections = sections
        self.cursor = cursor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersion
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? .distantPast
        contextSignature = try c.decodeIfPresent(String.self, forKey: .contextSignature) ?? ""
        sections = try c.decodeIfPresent([UserMusicChoiceSection].self, forKey: .sections) ?? []
        cursor = try c.decodeIfPresent(UserMusicChoicesCursor.self, forKey: .cursor) ?? .initial
    }

    public static let empty = UserMusicChoicesSnapshot(contextSignature: "", sections: [])

    public var isEmpty: Bool { sections.isEmpty }
}

// MARK: - Catalog Source

public protocol UserMusicChoicesCatalogSource: Sendable {
    func search(_ query: String, params: String?) async throws -> [SearchResult]
}

public struct InnertubeUserMusicChoicesCatalogSource: UserMusicChoicesCatalogSource {
    public static let albumsParams = "EgWKAQIYAWoMEA4QChADEAQQCRAF"
    public static let artistsParams = "EgWKAQIgAWoMEA4QChADEAQQCRAF"
    public static let playlistsParams = "EgeKAQQoAEABagwQDhAKEAMQBBAJEAU="

    public init() {}

    public func search(_ query: String, params: String?) async throws -> [SearchResult] {
        if let params {
            return try await MusicCatalogSearch.shared.page(query, params: params, retry: .none).results
        }
        return try await MusicCatalogSearch.shared.results(query, retry: .none)
    }
}

// MARK: - Taste Profile & Graph

public enum UserMusicAcousticCluster: String, CaseIterable, Sendable {
    case highEnergy
    case deepFocus
    case nocturnalChill
    case upbeatDiscovery
    case anthem
}

public struct UserMusicChoicesTasteProfile: Sendable {
    public struct ArtistNode: Sendable {
        public let key: String
        public let name: String
        public let weight: Double
        public let trackCount: Int
        public let genres: [String]
    }

    public struct GenreNode: Sendable {
        public let key: String
        public let name: String
        public let weight: Double
        public let trackCount: Int
    }

    public let topArtists: [ArtistNode]
    public let topGenres: [GenreNode]
    public let adjacentGenres: [String]
    public let relatedArtistPairs: [(seed: String, related: String, weight: Double)]
    public let sessionArtists: [String]
    public let sessionGenres: [String]
    public let dominantCluster: UserMusicAcousticCluster
    public let discoveryAffinity: Double
    public let timeWindowLabel: String

    public static let empty = UserMusicChoicesTasteProfile(
        topArtists: [],
        topGenres: [],
        adjacentGenres: [],
        relatedArtistPairs: [],
        sessionArtists: [],
        sessionGenres: [],
        dominantCluster: .upbeatDiscovery,
        discoveryAffinity: 0.5,
        timeWindowLabel: "Right Now"
    )
}

// MARK: - Engine

/// Builds personalized discovery rows from signals the app already owns:
/// the library document, play/skip history, Music Memory, the recent search
/// history and whatever the catalog actually returned.
///
/// The engine never invents content. Each row is a pure function of its
/// inputs and the current time, so offline launches keep a stable interface
/// and tests can assert exact output.
public enum UserMusicChoicesEngine {
    private struct Signal {
        let song: Song
        var plays = 0
        var recentPlays = 0
        var completions = 0
        var skips = 0
        var recentSkips = 0
        var lastPlayed: Date?
        var firstPlayed: Date?
        var lastSkipped: Date?
        var dateAdded: Date?
        var isLiked = false
        var isDownloaded = false
        var feedback = 0
        var repeats = 0
        var lateNightPlays = 0

        var score: Int {
            plays * 2 + completions + (isLiked ? 3 : 0) + (isDownloaded ? 1 : 0)
                - min(3, skips) + feedback * 2
        }

        var completionRate: Double {
            plays > 0 ? Double(completions) / Double(plays) : (isLiked ? 0.85 : 0.5)
        }

        var skipRate: Double {
            let total = plays + skips
            return total > 0 ? Double(skips) / Double(total) : 0
        }

        func recencyDecay(now: Date, halfLifeDays: Double = 21.0) -> Double {
            guard let lastPlayed else { return isLiked ? 0.6 : 0.35 }
            let ageDays = max(0, now.timeIntervalSince(lastPlayed) / 86_400)
            return pow(0.5, ageDays / halfLifeDays)
        }

        func weightedScore(now: Date, memory: MusicMemorySnapshot) -> Double {
            let playComponent = Double(plays) * (1.2 + completionRate * 1.4)
            let explicitComponent = (isLiked ? 4.5 : 0) + (isDownloaded ? 1.5 : 0) + Double(feedback) * 3.0
            let repeatComponent = Double(min(repeats, 6)) * 0.75
            let skipDecay: Double = {
                guard skips > 0 else { return 0 }
                let recentPenalty = Double(recentSkips) * 2.2
                let basePenalty = Double(skips - recentSkips) * 0.8
                return min(8.0, recentPenalty + basePenalty)
            }()
            let artistBonus = memory.isEnabled
                ? max(-2.0, min(4.0, (memory.artistAffinity[MusicMemorySnapshot.artistKey(for: song)] ?? 0) * 2.5))
                : 0
            let genreBonus: Double = {
                guard memory.isEnabled, let genre = song.genre, !genre.isEmpty else { return 0 }
                return max(-1.5, min(3.0, (memory.genreAffinity[MusicMemorySnapshot.key(genre)] ?? 0) * 2.0))
            }()
            let raw = (playComponent + explicitComponent + repeatComponent + artistBonus + genreBonus - skipDecay)
            return raw * (0.45 + 0.55 * recencyDecay(now: now))
        }

        var acousticCluster: UserMusicAcousticCluster {
            let ms = song.durationMs
            if plays >= 4 && completionRate >= 0.65 && isLiked {
                return .anthem
            }
            if lateNightPlays >= 2 || (ms >= 220_000 && skips <= 1 && isLiked) {
                return .nocturnalChill
            }
            if ms >= 210_000 && skips == 0 && completionRate >= 0.7 {
                return .deepFocus
            }
            if ms > 0 && ms <= 255_000 && (recentPlays > 0 || plays >= 2) && skipRate < 0.35 {
                return .highEnergy
            }
            return .upbeatDiscovery
        }
    }

    private struct Candidate {
        var id: String? = nil
        var kind: UserMusicChoiceKind
        var category: UserMusicChoiceCategory = .songs
        var title: String
        var subtitle: String
        var rationale: String? = nil
        var layout: UserMusicChoiceLayout
        var songs: [Song]
        var items: [UserMusicChoiceItem] = []
        var seedArtists: [String] = []
        var relevance: Double
    }

    public static func generate(
        from store: LibraryStore,
        memory: MusicMemorySnapshot,
        searchHistory: [String] = [],
        freshCandidates: [Song] = [],
        now: Date = Date(),
        limitPerSection: Int = 12,
        maxSections: Int = 8
    ) -> UserMusicChoicesSnapshot {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let year = calendar.component(.year, from: now)
        let isWeekend = calendar.isDateInWeekend(now)
        let signals = buildSignals(from: store, memory: memory, now: now)
        let profile = buildTasteProfile(from: store, memory: memory, signals: signals, now: now)
        // Dictionary iteration order is randomised per process, so every row
        // starts from a stable order and every comparator has a full tie-break.
        let orderedSignals = signals.values.sorted { $0.song.videoId < $1.song.videoId }
        let librarySongs = store.allLibrarySongs()
        let ownedIds = Set(librarySongs.map(\.videoId))
        let libraryArtistKeys = Set(librarySongs.map { MusicMemorySnapshot.artistKey(for: $0) })

        let fresh = freshCandidates.filter { song in
            !song.videoId.isEmpty && !song.isLocalTrack && !ownedIds.contains(song.videoId)
        }
        let personalizedFresh = diversifySongs(
            RecommendationEngine.personalize(fresh, memory: memory, now: now),
            maxPerArtist: 2
        )
        let artists = rankedArtists(from: signals, memory: memory, now: now)
        let topArtistNames = Array(artists.prefix(5).map(\.artist))
        let topArtistKeys = Set(topArtistNames.map { MusicMemorySnapshot.key($0) })

        var candidates: [Candidate] = []

        func add(
            _ kind: UserMusicChoiceKind,
            category: UserMusicChoiceCategory = .songs,
            id: String? = nil,
            _ title: String,
            _ subtitle: String,
            rationale: String? = nil,
            layout: UserMusicChoiceLayout = .shelf,
            songs: [Song],
            items: [UserMusicChoiceItem] = [],
            seedArtists: [String] = [],
            relevance: Double
        ) {
            let clean = cleaned(songs, memory: memory, limit: limitPerSection)
            if items.isEmpty {
                guard clean.count >= minimumCount(for: layout) else { return }
            }
            candidates.append(
                Candidate(
                    id: id,
                    kind: kind,
                    category: category,
                    title: title,
                    subtitle: subtitle,
                    rationale: rationale,
                    layout: layout,
                    songs: clean,
                    items: items,
                    seedArtists: seedArtists,
                    relevance: relevance
                )
            )
        }

        // MARK: Catalog-backed rows

        if !personalizedFresh.isEmpty {
            let artistLine = topArtistNames.prefix(2).joined(separator: ", ")
            add(
                .moreForYou,
                "More for You",
                artistLine.isEmpty ? "Fresh picks for you" : "Inspired by " + artistLine,
                layout: .hero,
                songs: personalizedFresh,
                seedArtists: topArtistNames,
                relevance: 100 - freshnessPenalty(for: personalizedFresh, signals: signals)
            )
        }

        if !fresh.isEmpty {
            let recentReleases = fresh.filter { song in
                guard let releaseYear = song.releaseYear else { return false }
                return releaseYear >= year - 1
            }
            add(
                .newReleases,
                "New Releases",
                "Recent catalogue releases",
                songs: recentReleases,
                relevance: 46
            )

            var byArtist: [String: [Song]] = [:]
            for song in fresh {
                byArtist[MusicMemorySnapshot.artistKey(for: song), default: []].append(song)
            }

            let newArtistSongs = byArtist
                .filter { !libraryArtistKeys.contains($0.key) }
                .sorted { $0.key < $1.key }
                .map(\.value)
                .flatMap { $0 }
            add(.newArtists, "New Voices", "Artists new to you", songs: newArtistSongs, relevance: 42)

            if let top = topArtistNames.first,
               let related = byArtist[MusicMemorySnapshot.key(top)], related.count >= 3 {
                add(
                    .similarArtists,
                    "More from " + shortArtist(top),
                    "An artist you play",
                    songs: related,
                    seedArtists: [top],
                    relevance: 58
                )
            }
        }

        // MARK: Library-backed rows

        add(
            .recents,
            "Recents",
            "Pick up where you left off",
            layout: .compact,
            songs: store.recentSongs(limit: limitPerSection),
            relevance: 70
        )

        let thirtyDaysAgo = now.addingTimeInterval(-30 * 86_400)
        let sixtyDaysAgo = now.addingTimeInterval(-60 * 86_400)
        let ninetyDaysAgo = now.addingTimeInterval(-90 * 86_400)

        let rediscover = orderedSignals
            .filter { $0.plays > 0 && ($0.lastPlayed ?? .distantPast) < thirtyDaysAgo }
            .sorted { lhs, rhs in
                if lhs.plays != rhs.plays { return lhs.plays > rhs.plays }
                if lhs.lastPlayed != rhs.lastPlayed {
                    return (lhs.lastPlayed ?? .distantPast) > (rhs.lastPlayed ?? .distantPast)
                }
                return lhs.song.videoId < rhs.song.videoId
            }
            .map(\.song)
        add(.rediscover, "Rediscover", "From your listening history", songs: rediscover, relevance: 62)

        let forgotten = orderedSignals
            .filter { ($0.isLiked || $0.isDownloaded) && $0.plays >= 1 && ($0.lastPlayed ?? .distantPast) < sixtyDaysAgo }
            .sorted { $0.plays == $1.plays ? $0.song.videoId < $1.song.videoId : $0.plays > $1.plays }
            .map(\.song)
        add(.forgottenFavorites, "Forgotten Favorites", "Loved once, quiet lately", songs: forgotten, relevance: 54)

        let deepCuts = orderedSignals
            .filter { ($0.isLiked || $0.isDownloaded) && $0.plays <= 1 && $0.skips == 0 }
            .sorted { lhs, rhs in
                if lhs.dateAdded != rhs.dateAdded {
                    return (lhs.dateAdded ?? .distantPast) > (rhs.dateAdded ?? .distantPast)
                }
                return lhs.song.videoId < rhs.song.videoId
            }
            .map(\.song)
        add(.deepCuts, "Deep Cuts", "Saved but barely played", songs: deepCuts, relevance: 40)

        let hiddenGems = orderedSignals
            .filter { $0.plays == 0 && ($0.isDownloaded || $0.dateAdded != nil) }
            .sorted { lhs, rhs in
                if lhs.dateAdded != rhs.dateAdded {
                    return (lhs.dateAdded ?? .distantPast) > (rhs.dateAdded ?? .distantPast)
                }
                return lhs.song.videoId < rhs.song.videoId
            }
            .map(\.song)
        add(.hiddenGems, "Hidden Gems", "Waiting in your library", songs: hiddenGems, relevance: 38)

        let throwbacks = orderedSignals
            .filter { $0.plays > 0 && ($0.lastPlayed ?? .distantPast) < ninetyDaysAgo }
            .sorted { $0.plays == $1.plays ? $0.song.videoId < $1.song.videoId : $0.plays > $1.plays }
            .map(\.song)
        add(.throwbacks, "Throwbacks", "Older favorites", songs: throwbacks, relevance: 36)

        if !topArtistNames.isEmpty {
            let favorites = orderedSignals
                .filter { topArtistKeys.contains(MusicMemorySnapshot.key($0.song.artist)) }
                .sorted { $0.score == $1.score ? $0.song.videoId < $1.song.videoId : $0.score > $1.score }
                .map(\.song)
            add(
                .favoriteArtists,
                "Favorite Artists",
                topArtistNames.prefix(2).joined(separator: ", "),
                songs: favorites,
                seedArtists: topArtistNames,
                relevance: 66
            )
        }

        let genres = genreCandidates(from: signals, limit: 2)
        for (index, genre) in genres.enumerated() {
            add(
                .genres,
                category: .genres,
                id: "choice-genre-" + MusicMemorySnapshot.key(genre.name),
                genre.name,
                "From your library",
                rationale: "Top genre in your taste profile",
                layout: .compact,
                songs: genre.songs,
                relevance: 48 - Double(index) * 2
            )
        }

        // MARK: Real Daily Mix, only when RecommendationEngine can build one

        let mixes = RecommendationEngine.generateMixes(
            from: store,
            candidateTracks: fresh,
            now: now,
            limitPerMix: limitPerSection
        )
        if let daily = mixes.first {
            add(
                .dailyMix,
                daily.title,
                daily.subtitle,
                layout: .hero,
                songs: daily.songs,
                seedArtists: daily.seedArtists.sorted(),
                relevance: 60
            )
        }

        // MARK: Time-aware rows, only when the matching history exists

        let history = store.history

        if (5..<12).contains(hour) {
            let morning = songsPlayed(history, hours: 5..<12)
            add(.morningMix, "Morning Mix", "For the start of your day", songs: morning, relevance: 64)
        }

        if hour >= 21 || hour < 5 {
            let night = songsPlayed(history, hours: 21..<24) + songsPlayed(history, hours: 0..<5)
            add(.nightMix, "Night Mix", "Late-night listens", songs: night, relevance: 66)
        }

        if isWeekend {
            let weekend = songsPlayedOnWeekends(history, calendar: calendar)
            add(.weekendMix, "Weekend Mix", "Your weekend soundtrack", songs: weekend, relevance: 58)
        }

        let listened = orderedSignals.filter { $0.plays > 0 }

        let workout = listened
            .filter { $0.song.durationMs <= 270_000 }
            .sorted { lhs, rhs in
                if lhs.recentPlays != rhs.recentPlays { return lhs.recentPlays > rhs.recentPlays }
                if lhs.plays != rhs.plays { return lhs.plays > rhs.plays }
                return lhs.song.videoId < rhs.song.videoId
            }
            .map(\.song)
        add(.workout, "Workout", "Short, high-replay tracks", songs: workout, relevance: hour < 12 ? 44 : 30)

        let chill = orderedSignals
            .filter { ($0.isLiked || $0.isDownloaded) && $0.skips <= 1 }
            .sorted { $0.plays == $1.plays ? $0.song.videoId < $1.song.videoId : $0.plays > $1.plays }
            .map(\.song)
        add(.chill, "Chill", "Easygoing favorites", songs: chill, relevance: hour >= 17 || hour < 5 ? 46 : 26)

        let focus = listened
            .filter { $0.skips == 0 && $0.song.durationMs >= 210_000 }
            .sorted { $0.plays == $1.plays ? $0.song.videoId < $1.song.videoId : $0.plays > $1.plays }
            .map(\.song)
        add(
            .focus,
            "Focus",
            "Uninterrupted tracks",
            songs: focus,
            relevance: hour >= 9 && hour < 18 && !isWeekend ? 48 : 24
        )

        // MARK: Relevance ordering

        candidates.sort { lhs, rhs in
            if lhs.relevance != rhs.relevance { return lhs.relevance > rhs.relevance }
            let lhsRank = kindRank(lhs.kind)
            let rhsRank = kindRank(rhs.kind)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        var sections: [UserMusicChoiceSection] = []
        var seenKinds: [UserMusicChoiceKind: Int] = [:]
        for candidate in candidates {
            if sections.count >= maxSections { break }
            // Genres are the one kind allowed to repeat, once per genre row.
            let repeats = seenKinds[candidate.kind, default: 0]
            if candidate.kind != .genres, repeats > 0 { continue }
            seenKinds[candidate.kind] = repeats + 1
            sections.append(
                UserMusicChoiceSection(
                    id: candidate.id,
                    kind: candidate.kind,
                    category: candidate.category,
                    title: candidate.title,
                    subtitle: candidate.subtitle,
                    rationale: candidate.rationale,
                    layout: candidate.layout,
                    songs: candidate.songs,
                    items: candidate.items,
                    seedArtists: candidate.seedArtists,
                    relevance: candidate.relevance,
                    batchIndex: 0,
                    generatedAt: now
                )
            )
        }

        // A recent search is a real signal: surface it only when the term still
        // matches content we actually hold.
        if sections.count < maxSections,
           let term = searchHistory.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
           let matched = matchingSongs(for: term, in: fresh + librarySongs, limit: limitPerSection),
           matched.count >= 3 {
            sections.append(
                UserMusicChoiceSection(
                    kind: .explore,
                    category: .songs,
                    title: "Because You Searched",
                    subtitle: term,
                    rationale: "Matches your recent search",
                    layout: .shelf,
                    songs: matched,
                    relevance: 30,
                    batchIndex: 0,
                    generatedAt: now
                )
            )
        }

        let signature = signature(
            store: store,
            memory: memory,
            searchHistory: searchHistory,
            freshCount: fresh.count,
            now: now
        )
        var cursor = UserMusicChoicesCursor.initial
        cursor.exploredGenres = profile.topGenres.map(\.key)
        cursor.record(sections)
        return UserMusicChoicesSnapshot(generatedAt: now, contextSignature: signature, sections: sections, cursor: cursor)
    }

    /// Deterministic cold-start snapshot built only from library content, used
    /// before the first catalog refresh completes.
    public static func coldStart(
        from store: LibraryStore,
        now: Date = Date(),
        limitPerSection: Int = 12
    ) -> UserMusicChoicesSnapshot {
        generate(
            from: store,
            memory: .empty,
            freshCandidates: [],
            now: now,
            limitPerSection: limitPerSection,
            maxSections: 5
        )
    }

    // MARK: - Catalog Enrichment & Pagination

    /// Enriches an initial snapshot with real catalog playlists, artists,
    /// similar artists, song collections, and new genre explorations.
    public static func enrichInitial(
        snapshot: UserMusicChoicesSnapshot,
        store: LibraryStore,
        memory: MusicMemorySnapshot,
        searchHistory: [String] = [],
        isOnline: Bool,
        catalog: any UserMusicChoicesCatalogSource = InnertubeUserMusicChoicesCatalogSource(),
        now: Date = Date(),
        limitPerSection: Int = 12
    ) async -> UserMusicChoicesSnapshot {
        var cursor = snapshot.cursor
        cursor.record(snapshot.sections)

        let signals = buildSignals(from: store, memory: memory, now: now)
        let profile = buildTasteProfile(from: store, memory: memory, signals: signals, now: now)
        var sections = snapshot.sections

        if isOnline {
            let batch = await fetchCatalogBatch(
                profile: profile,
                memory: memory,
                searchHistory: searchHistory,
                cursor: cursor,
                pageIndex: 0,
                catalog: catalog,
                now: now,
                limitPerSection: limitPerSection
            )
            for section in batch where !cursor.usedSectionIds.contains(section.id) {
                sections.append(section)
            }
            cursor.record(batch)
        } else {
            let offlineCollections = localSongCollections(
                from: store,
                signals: signals,
                cursor: cursor,
                now: now,
                limitPerSection: limitPerSection
            )
            for section in offlineCollections where !cursor.usedSectionIds.contains(section.id) {
                sections.append(section)
            }
            cursor.record(offlineCollections)
        }

        return UserMusicChoicesSnapshot(
            generatedAt: now,
            contextSignature: snapshot.contextSignature,
            sections: sections,
            cursor: cursor
        )
    }

    /// Generates the next non-duplicate batch of recommendations (new genres,
    /// songs, artists, similar artists, playlists, and song collections) using
    /// the taste graph and pagination cursor.
    public static func loadMore(
        from store: LibraryStore,
        memory: MusicMemorySnapshot,
        searchHistory: [String] = [],
        cursor: UserMusicChoicesCursor,
        isOnline: Bool,
        catalog: any UserMusicChoicesCatalogSource = InnertubeUserMusicChoicesCatalogSource(),
        now: Date = Date(),
        limitPerSection: Int = 12
    ) async -> (sections: [UserMusicChoiceSection], cursor: UserMusicChoicesCursor) {
        var nextCursor = cursor
        nextCursor.pageIndex += 1
        let page = nextCursor.pageIndex

        let signals = buildSignals(from: store, memory: memory, now: now)
        let profile = buildTasteProfile(from: store, memory: memory, signals: signals, now: now)
        var newSections: [UserMusicChoiceSection] = []

        if isOnline {
            let batch = await fetchCatalogBatch(
                profile: profile,
                memory: memory,
                searchHistory: searchHistory,
                cursor: nextCursor,
                pageIndex: page,
                catalog: catalog,
                now: now,
                limitPerSection: limitPerSection
            )
            for section in batch where !nextCursor.usedSectionIds.contains(section.id) {
                newSections.append(section)
                nextCursor.record([section])
            }
        }

        // Fill or fall back with unshown library-grounded sections & acoustic clusters.
        if newSections.count < 2 {
            let localBatch = localFallbackBatch(
                from: store,
                signals: signals,
                memory: memory,
                cursor: nextCursor,
                pageIndex: page,
                now: now,
                limitPerSection: limitPerSection
            )
            for section in localBatch where !nextCursor.usedSectionIds.contains(section.id) {
                newSections.append(section)
                nextCursor.record([section])
            }
        }

        if isOnline {
            nextCursor.hasMore = page < 20
        } else {
            nextCursor.hasMore = !newSections.isEmpty && page < 8
        }

        return (newSections, nextCursor)
    }

    private enum CatalogSlot: Sendable {
        case playlists(String, String)
        case similarArtists(String, String)
        case collections(String, String)
        case genreSongs(String, String)
        case freshSongs(String, String)
    }

    private static func fetchCatalogBatch(
        profile: UserMusicChoicesTasteProfile,
        memory: MusicMemorySnapshot,
        searchHistory: [String],
        cursor: UserMusicChoicesCursor,
        pageIndex: Int,
        catalog: any UserMusicChoicesCatalogSource,
        now: Date,
        limitPerSection: Int
    ) async -> [UserMusicChoiceSection] {
        let exploredGenreKeys = Set(cursor.exploredGenres)
        let nextGenre = profile.adjacentGenres.first { !exploredGenreKeys.contains(MusicMemorySnapshot.key($0)) }
            ?? fallbackDiscoveryGenres[pageIndex % fallbackDiscoveryGenres.count]

        let artistPool = profile.topArtists.map(\.name) + profile.sessionArtists + searchHistory
        let seedArtist: String = {
            if !artistPool.isEmpty {
                return artistPool[pageIndex % artistPool.count]
            }
            return nextGenre
        }()

        let seedGenre = profile.topGenres.isEmpty
            ? nextGenre
            : profile.topGenres[pageIndex % profile.topGenres.count].name

        let slots: [CatalogSlot] = [
            .playlists("\(seedGenre) playlist", seedGenre),
            .similarArtists(seedArtist, seedArtist),
            .collections("\(seedArtist) album", seedArtist),
            .genreSongs("\(nextGenre) music", nextGenre),
            .freshSongs("\(seedArtist) \(profile.timeWindowLabel)", seedArtist)
        ]

        var fetchedPlaylists: [BrowseItem] = []
        var fetchedArtists: [BrowseItem] = []
        var fetchedAlbums: [BrowseItem] = []
        var fetchedGenreSongs: [Song] = []
        var fetchedFreshSongs: [Song] = []

        await withTaskGroup(of: (Int, [SearchResult]).self) { group in
            for (idx, slot) in slots.enumerated() {
                group.addTask {
                    let results: [SearchResult]
                    switch slot {
                    case .playlists(let query, _):
                        results = (try? await catalog.search(query, params: InnertubeUserMusicChoicesCatalogSource.playlistsParams)) ?? []
                    case .similarArtists(let query, _):
                        results = (try? await catalog.search(query, params: InnertubeUserMusicChoicesCatalogSource.artistsParams)) ?? []
                    case .collections(let query, _):
                        results = (try? await catalog.search(query, params: InnertubeUserMusicChoicesCatalogSource.albumsParams)) ?? []
                    case .genreSongs(let query, _):
                        results = (try? await catalog.search(query, params: MusicCatalogSearch.songsParams)) ?? []
                    case .freshSongs(let query, _):
                        results = (try? await catalog.search(query, params: MusicCatalogSearch.songsParams)) ?? []
                    }
                    return (idx, results)
                }
            }

            for await (idx, results) in group {
                switch idx {
                case 0:
                    fetchedPlaylists = results.compactMap {
                        if case .browse(let item) = $0, item.type == .playlist || item.type == .other { return item }
                        return nil
                    }
                case 1:
                    fetchedArtists = results.compactMap {
                        if case .browse(let item) = $0, item.type == .artist { return item }
                        return nil
                    }
                case 2:
                    fetchedAlbums = results.compactMap {
                        if case .browse(let item) = $0, item.type == .album || item.type == .playlist { return item }
                        return nil
                    }
                case 3:
                    fetchedGenreSongs = MusicCatalogSearch.songs(from: results)
                case 4:
                    fetchedFreshSongs = MusicCatalogSearch.songs(from: results)
                default:
                    break
                }
            }
        }

        var sections: [UserMusicChoiceSection] = []
        let suffix = pageIndex == 0 ? "" : "-p\(pageIndex)"

        // 1. Playlists
        let uniquePlaylists = deduplicateBrowse(fetchedPlaylists, excluding: cursor.usedBrowseIds, limit: limitPerSection)
        if uniquePlaylists.count >= 2 {
            sections.append(
                UserMusicChoiceSection(
                    id: "choice-playlists" + suffix,
                    kind: .playlists,
                    category: .playlists,
                    title: pageIndex == 0 ? "Recommended Playlists" : "More Playlists in \(seedGenre)",
                    subtitle: "Curated around \(seedGenre)",
                    rationale: "Matched to your \(seedGenre) affinity",
                    layout: .shelf,
                    songs: [],
                    items: uniquePlaylists.map { .browse($0) },
                    seedArtists: [seedArtist],
                    relevance: 72 - Double(pageIndex),
                    batchIndex: pageIndex,
                    generatedAt: now
                )
            )
        }

        // 2. Similar Artists / Artists
        let uniqueArtists = deduplicateBrowse(fetchedArtists, excluding: cursor.usedBrowseIds, limit: limitPerSection)
        if uniqueArtists.count >= 2 {
            let isSimilar = !profile.topArtists.isEmpty
            sections.append(
                UserMusicChoiceSection(
                    id: "choice-similar-artists" + suffix,
                    kind: isSimilar ? .similarArtists : .artistDiscovery,
                    category: isSimilar ? .similarArtists : .artists,
                    title: isSimilar ? "Artists Similar to \(shortArtist(seedArtist))" : "Artists to Discover",
                    subtitle: isSimilar ? "From your taste graph" : "Popular in \(nextGenre)",
                    rationale: "Connected via genre and session affinity",
                    layout: .shelf,
                    songs: [],
                    items: uniqueArtists.map { .browse($0) },
                    seedArtists: [seedArtist],
                    relevance: 68 - Double(pageIndex),
                    batchIndex: pageIndex,
                    generatedAt: now
                )
            )
        }

        // 3. Song Collections (Albums / Compilations)
        let uniqueAlbums = deduplicateBrowse(fetchedAlbums, excluding: cursor.usedBrowseIds, limit: limitPerSection)
        if uniqueAlbums.count >= 2 {
            sections.append(
                UserMusicChoiceSection(
                    id: "choice-collections" + suffix,
                    kind: .songCollections,
                    category: .songCollections,
                    title: pageIndex == 0 ? "Recommended Collections" : "More Collections Around \(shortArtist(seedArtist))",
                    subtitle: "Albums & essentials",
                    rationale: "Expanded from \(seedArtist)",
                    layout: .shelf,
                    songs: [],
                    items: uniqueAlbums.map { .browse($0) },
                    seedArtists: [seedArtist],
                    relevance: 64 - Double(pageIndex),
                    batchIndex: pageIndex,
                    generatedAt: now
                )
            )
        }

        // 4. New Genre Exploration
        let cleanGenreSongs = diversifySongs(
            cleaned(
                fetchedGenreSongs.filter { !cursor.usedVideoIds.contains($0.videoId) },
                memory: memory,
                limit: limitPerSection
            ),
            maxPerArtist: 2
        )
        if cleanGenreSongs.count >= 3 {
            sections.append(
                UserMusicChoiceSection(
                    id: "choice-genre-explore-\(MusicMemorySnapshot.key(nextGenre))" + suffix,
                    kind: .genreExplorations,
                    category: .genreExplorations,
                    title: "Explore \(nextGenre)",
                    subtitle: "New genre adjacent to your taste",
                    rationale: "Adjacent to \(seedGenre) in the genre graph",
                    layout: .shelf,
                    songs: cleanGenreSongs,
                    items: cleanGenreSongs.map { .song($0) },
                    seedArtists: [],
                    relevance: 60 - Double(pageIndex),
                    batchIndex: pageIndex,
                    generatedAt: now
                )
            )
        }

        // 5. Fresh Songs
        let genreUsedIds = Set(cleanGenreSongs.map(\.videoId))
        let cleanFreshSongs = diversifySongs(
            cleaned(
                fetchedFreshSongs.filter { !cursor.usedVideoIds.contains($0.videoId) && !genreUsedIds.contains($0.videoId) },
                memory: memory,
                limit: limitPerSection
            ),
            maxPerArtist: 2
        )
        if cleanFreshSongs.count >= 3 {
            sections.append(
                UserMusicChoiceSection(
                    id: "choice-songs-batch" + suffix,
                    kind: .explore,
                    category: .songs,
                    title: pageIndex == 0 ? "Picked for \(profile.timeWindowLabel)" : "More Songs Like \(shortArtist(seedArtist))",
                    subtitle: "Fresh tracks for your queue",
                    rationale: "Time-of-day and artist momentum",
                    layout: .shelf,
                    songs: cleanFreshSongs,
                    items: cleanFreshSongs.map { .song($0) },
                    seedArtists: [seedArtist],
                    relevance: 56 - Double(pageIndex),
                    batchIndex: pageIndex,
                    generatedAt: now
                )
            )
        }

        return sections
    }

    private static func deduplicateBrowse(
        _ items: [BrowseItem],
        excluding usedIds: Set<String>,
        limit: Int
    ) -> [BrowseItem] {
        var seen = usedIds
        var result: [BrowseItem] = []
        for item in items {
            guard !item.browseId.isEmpty, seen.insert(item.browseId).inserted else { continue }
            result.append(item)
            if result.count >= limit { break }
        }
        return result
    }

    private static func localSongCollections(
        from store: LibraryStore,
        signals: [String: Signal],
        cursor: UserMusicChoicesCursor,
        now: Date,
        limitPerSection: Int
    ) -> [UserMusicChoiceSection] {
        let collections: [UserMusicChoiceCollection] = store.playlists
            .filter { $0.songs.count >= 3 }
            .prefix(limitPerSection)
            .map { playlist in
                UserMusicChoiceCollection(
                    id: "local-pl-" + playlist.id,
                    title: playlist.name,
                    subtitle: "\(playlist.songs.count) tracks",
                    genre: playlist.songs.compactMap(\.genre).first,
                    thumbnailUrl: playlist.songs.first?.thumbnailUrl,
                    songs: playlist.songs
                )
            }
        guard !collections.isEmpty, !cursor.usedSectionIds.contains("choice-local-collections") else { return [] }
        return [
            UserMusicChoiceSection(
                id: "choice-local-collections",
                kind: .songCollections,
                category: .songCollections,
                title: "Your Song Collections",
                subtitle: "Ready offline",
                layout: .shelf,
                songs: [],
                items: collections.map { .collection($0) },
                relevance: 50,
                batchIndex: cursor.pageIndex,
                generatedAt: now
            )
        ]
    }

    private static func localFallbackBatch(
        from store: LibraryStore,
        signals: [String: Signal],
        memory: MusicMemorySnapshot,
        cursor: UserMusicChoicesCursor,
        pageIndex: Int,
        now: Date,
        limitPerSection: Int
    ) -> [UserMusicChoiceSection] {
        var result: [UserMusicChoiceSection] = []
        let ordered = signals.values.sorted { $0.song.videoId < $1.song.videoId }

        let clusterSpecs: [(cluster: UserMusicAcousticCluster, title: String, subtitle: String)] = [
            (.anthem, "Your Anthems", "Highest completion & replay"),
            (.deepFocus, "Deep Focus Flow", "Uninterrupted longer tracks"),
            (.nocturnalChill, "Late-Night Atmosphere", "Low-skip evening favorites"),
            (.highEnergy, "Upbeat Momentum", "Short, high-replay picks")
        ]

        for spec in clusterSpecs {
            let sectionId = "choice-cluster-\(spec.cluster.rawValue)"
            guard !cursor.usedSectionIds.contains(sectionId) else { continue }
            let songs = cleaned(
                ordered
                    .filter { $0.acousticCluster == spec.cluster && !cursor.usedVideoIds.contains($0.song.videoId) }
                    .sorted { $0.weightedScore(now: now, memory: memory) > $1.weightedScore(now: now, memory: memory) }
                    .map(\.song),
                memory: memory,
                limit: limitPerSection
            )
            if songs.count >= 3 {
                result.append(
                    UserMusicChoiceSection(
                        id: sectionId,
                        kind: .moodStations,
                        category: .songs,
                        title: spec.title,
                        subtitle: spec.subtitle,
                        layout: .shelf,
                        songs: songs,
                        items: songs.map { .song($0) },
                        relevance: 42 - Double(pageIndex),
                        batchIndex: pageIndex,
                        generatedAt: now
                    )
                )
                if result.count >= 2 { break }
            }
        }
        return result
    }

    // MARK: - Signals & Taste Graph

    private static func buildSignals(
        from store: LibraryStore,
        memory: MusicMemorySnapshot,
        now: Date = Date()
    ) -> [String: Signal] {
        var map: [String: Signal] = [:]
        let recentWindow = now.addingTimeInterval(-14 * 86_400)
        let recentSkipWindow = now.addingTimeInterval(-7 * 86_400)
        let calendar = Calendar.current

        for song in store.allLibrarySongs() {
            map[song.videoId] = Signal(song: song, dateAdded: store.dateAdded(for: song.videoId))
        }
        for song in store.liked where !song.videoId.isEmpty {
            map[song.videoId, default: Signal(song: song)].isLiked = true
        }
        for download in store.downloads where !download.song.videoId.isEmpty {
            map[download.song.videoId, default: Signal(song: download.song)].isDownloaded = true
        }
        for record in store.history where !record.song.videoId.isEmpty {
            var signal = map[record.song.videoId] ?? Signal(song: record.song)
            signal.plays += 1
            if record.playedAt >= recentWindow { signal.recentPlays += 1 }
            let hour = calendar.component(.hour, from: record.playedAt)
            if hour >= 21 || hour < 5 { signal.lateNightPlays += 1 }
            if record.completed == true { signal.completions += 1 }
            if signal.lastPlayed == nil || record.playedAt > signal.lastPlayed! {
                signal.lastPlayed = record.playedAt
            }
            if signal.firstPlayed == nil || record.playedAt < signal.firstPlayed! {
                signal.firstPlayed = record.playedAt
            }
            map[record.song.videoId] = signal
        }
        for skip in store.skips {
            guard var signal = map[skip.videoId] else { continue }
            signal.skips += 1
            if skip.skippedAt >= recentSkipWindow { signal.recentSkips += 1 }
            if signal.lastSkipped == nil || skip.skippedAt > signal.lastSkipped! {
                signal.lastSkipped = skip.skippedAt
            }
            map[skip.videoId] = signal
        }
        if memory.isEnabled {
            for (id, track) in memory.tracks where map[id] != nil {
                map[id]?.feedback = track.feedback
                map[id]?.repeats = track.repeats
                if track.lateNightPlays > 0 {
                    let existingLateNight = map[id]?.lateNightPlays ?? 0
                    map[id]?.lateNightPlays = max(existingLateNight, track.lateNightPlays)
                }
            }
        }
        return map
    }

    private static func rankedArtists(
        from signals: [String: Signal],
        memory: MusicMemorySnapshot = .empty,
        now: Date = Date()
    ) -> [(artist: String, score: Double)] {
        var scores: [String: Double] = [:]
        var displayNames: [String: String] = [:]
        for signal in signals.values {
            let weight = signal.weightedScore(now: now, memory: memory)
            guard weight > 0 else { continue }
            let artist = MusicMemorySnapshot.primaryArtist(signal.song.artist)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !artist.isEmpty else { continue }
            let key = MusicMemorySnapshot.key(artist)
            displayNames[key] = displayNames[key] ?? artist
            scores[key, default: 0] += weight
        }
        return scores
            .map { (artist: displayNames[$0.key] ?? $0.key, score: $0.value) }
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.001 { return lhs.score > rhs.score }
                return lhs.artist < rhs.artist
            }
    }

    public static func buildTasteProfile(
        from store: LibraryStore,
        memory: MusicMemorySnapshot,
        now: Date = Date()
    ) -> UserMusicChoicesTasteProfile {
        let signals = buildSignals(from: store, memory: memory, now: now)
        return buildTasteProfile(from: store, memory: memory, signals: signals, now: now)
    }

    private static func buildTasteProfile(
        from store: LibraryStore,
        memory: MusicMemorySnapshot,
        signals: [String: Signal],
        now: Date
    ) -> UserMusicChoicesTasteProfile {
        guard !signals.isEmpty || !memory.artistAffinity.isEmpty else { return .empty }

        var artistScores: [String: Double] = [:]
        var artistNames: [String: String] = [:]
        var artistTrackCounts: [String: Int] = [:]
        var artistGenres: [String: Set<String>] = [:]

        var genreScores: [String: Double] = [:]
        var genreNames: [String: String] = [:]
        var genreTrackCounts: [String: Int] = [:]

        var clusterWeights: [UserMusicAcousticCluster: Double] = [:]

        for signal in signals.values {
            let weight = max(0.1, signal.weightedScore(now: now, memory: memory))
            let primary = MusicMemorySnapshot.primaryArtist(signal.song.artist)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !primary.isEmpty {
                let aKey = MusicMemorySnapshot.key(primary)
                artistNames[aKey] = artistNames[aKey] ?? primary
                artistScores[aKey, default: 0] += weight
                artistTrackCounts[aKey, default: 0] += 1
                if let genre = signal.song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty {
                    artistGenres[aKey, default: []].insert(genre)
                }
            }
            if let genre = signal.song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty {
                let gKey = MusicMemorySnapshot.key(genre)
                genreNames[gKey] = genreNames[gKey] ?? genre
                genreScores[gKey, default: 0] += weight
                genreTrackCounts[gKey, default: 0] += 1
            }
            clusterWeights[signal.acousticCluster, default: 0] += weight
        }

        if memory.isEnabled {
            for (key, affinity) in memory.artistAffinity where affinity > 0.05 {
                artistScores[key, default: 0] += affinity * 5.0
                if artistNames[key] == nil, let name = memory.artistNames[key] {
                    artistNames[key] = name
                }
            }
            for (key, affinity) in memory.genreAffinity where affinity > 0.05 {
                genreScores[key, default: 0] += affinity * 5.0
                if genreNames[key] == nil, let name = memory.genreNames[key] {
                    genreNames[key] = name
                }
            }
        }

        let topArtists: [UserMusicChoicesTasteProfile.ArtistNode] = artistScores
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(20)
            .map { key, weight in
                UserMusicChoicesTasteProfile.ArtistNode(
                    key: key,
                    name: artistNames[key] ?? key,
                    weight: weight,
                    trackCount: artistTrackCounts[key] ?? 1,
                    genres: Array(artistGenres[key] ?? []).sorted()
                )
            }

        let topGenres: [UserMusicChoicesTasteProfile.GenreNode] = genreScores
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(12)
            .map { key, weight in
                UserMusicChoicesTasteProfile.GenreNode(
                    key: key,
                    name: genreNames[key] ?? key,
                    weight: weight,
                    trackCount: genreTrackCounts[key] ?? 1
                )
            }

        // Artist <-> Artist co-occurrence edges from playlists and 45-minute listening sessions
        var edgeWeights: [String: Double] = [:]
        for playlist in store.playlists where playlist.songs.count >= 2 {
            let artists = Array(Set(playlist.songs.map { MusicMemorySnapshot.primaryArtist($0.artist) }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })).sorted()
            for i in 0..<min(artists.count, 10) {
                for j in (i + 1)..<min(artists.count, 10) {
                    let pairKey = "\(artists[i])||\(artists[j])"
                    edgeWeights[pairKey, default: 0] += 1.5
                }
            }
        }
        let sortedHistory = store.history.sorted { $0.playedAt < $1.playedAt }
        for i in 0..<sortedHistory.count {
            let a = MusicMemorySnapshot.primaryArtist(sortedHistory[i].song.artist)
            guard !a.isEmpty else { continue }
            var j = i + 1
            while j < sortedHistory.count && sortedHistory[j].playedAt.timeIntervalSince(sortedHistory[i].playedAt) <= 2700 {
                let b = MusicMemorySnapshot.primaryArtist(sortedHistory[j].song.artist)
                if !b.isEmpty && MusicMemorySnapshot.key(a) != MusicMemorySnapshot.key(b) {
                    let ordered = a < b ? "\(a)||\(b)" : "\(b)||\(a)"
                    edgeWeights[ordered, default: 0] += 1.0
                }
                j += 1
            }
        }
        let relatedPairs: [(seed: String, related: String, weight: Double)] = edgeWeights
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(16)
            .compactMap { entry in
                let parts = entry.key.components(separatedBy: "||")
                guard parts.count == 2 else { return nil }
                return (seed: parts[0], related: parts[1], weight: entry.value)
            }

        // Session context (last 5 played tracks)
        let recent = store.recentSongs(limit: 5)
        let sessionArtists = Array(NSOrderedSet(array: recent.map { MusicMemorySnapshot.primaryArtist($0.artist) }.filter { !$0.isEmpty })) as? [String] ?? []
        let sessionGenres = Array(NSOrderedSet(array: recent.compactMap { $0.genre?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })) as? [String] ?? []

        let dominantCluster = clusterWeights.max { lhs, rhs in
            if abs(lhs.value - rhs.value) > 0.001 { return lhs.value < rhs.value }
            return lhs.key.rawValue > rhs.key.rawValue
        }?.key ?? .upbeatDiscovery

        let hour = Calendar.current.component(.hour, from: now)
        let timeLabel: String
        switch hour {
        case 5..<12: timeLabel = "This Morning"
        case 12..<17: timeLabel = "This Afternoon"
        case 17..<21: timeLabel = "This Evening"
        default: timeLabel = "Late Night"
        }

        let adjacent = adjacentGenres(for: topGenres.map(\.name))

        return UserMusicChoicesTasteProfile(
            topArtists: topArtists,
            topGenres: topGenres,
            adjacentGenres: adjacent,
            relatedArtistPairs: relatedPairs,
            sessionArtists: sessionArtists,
            sessionGenres: sessionGenres,
            dominantCluster: dominantCluster,
            discoveryAffinity: memory.discoveryRate > 0 ? memory.discoveryRate : 0.5,
            timeWindowLabel: timeLabel
        )
    }

    private static func diversifySongs(_ songs: [Song], maxPerArtist: Int) -> [Song] {
        var artistCounts: [String: Int] = [:]
        var primary: [Song] = []
        var overflow: [Song] = []
        for song in songs {
            let key = MusicMemorySnapshot.artistKey(for: song)
            let count = artistCounts[key, default: 0]
            if count < maxPerArtist {
                artistCounts[key] = count + 1
                primary.append(song)
            } else {
                overflow.append(song)
            }
        }
        return primary + overflow
    }

    private static let genreAdjacencyMap: [String: [String]] = [
        "pop": ["Synth-Pop", "Indie Pop", "Dance Pop", "R&B", "Electropop"],
        "indie": ["Indie Rock", "Indie Pop", "Dream Pop", "Bedroom Pop", "Alternative"],
        "indie rock": ["Post-Punk", "Shoegaze", "Garage Rock", "Indie Folk", "Alternative"],
        "rock": ["Alternative Rock", "Classic Rock", "Post-Rock", "Indie Rock", "Blues Rock"],
        "alternative": ["Indie Rock", "Dream Pop", "Grunge", "Electronic", "Art Rock"],
        "hip-hop": ["R&B", "Neo-Soul", "Trap", "Lo-Fi Hip-Hop", "Jazz Rap"],
        "rap": ["Trap", "Jazz Rap", "Neo-Soul", "R&B", "Boom Bap"],
        "r&b": ["Neo-Soul", "Soul", "Alt R&B", "Funk", "Quiet Storm"],
        "electronic": ["House", "Ambient", "Synthwave", "Downtempo", "IDM"],
        "dance": ["House", "Nu-Disco", "Electropop", "UK Garage", "Synth-Pop"],
        "jazz": ["Nu-Jazz", "Soul", "Funk", "Bossa Nova", "Lo-Fi Beats"],
        "classical": ["Neoclassical", "Ambient", "Film Score", "Acoustic", "Minimalism"],
        "metal": ["Progressive Metal", "Post-Metal", "Hard Rock", "Shoegaze", "Industrial"],
        "folk": ["Indie Folk", "Americana", "Acoustic", "Singer-Songwriter", "Chamber Pop"],
        "country": ["Americana", "Folk", "Southern Rock", "Bluegrass", "Alt-Country"],
        "soul": ["Neo-Soul", "Funk", "Motown", "R&B", "Jazz"],
        "ambient": ["Downtempo", "Neoclassical", "Drone", "Chillwave", "Post-Rock"],
        "lo-fi": ["Chillhop", "Jazz Rap", "Ambient", "Downtempo", "Instrumental"]
    ]

    private static let fallbackDiscoveryGenres: [String] = [
        "Indie Pop", "Synthwave", "Neo-Soul", "Jazz Fusion", "Dream Pop",
        "Lo-Fi Beats", "Alternative R&B", "Nu-Disco", "Post-Rock", "Bossa Nova",
        "Ambient Electronic", "Indie Folk", "Funk", "City Pop", "Acoustic"
    ]

    private static func adjacentGenres(for userGenres: [String]) -> [String] {
        let ownedKeys = Set(userGenres.map { MusicMemorySnapshot.key($0) })
        var seen = Set<String>()
        var result: [String] = []
        for genre in userGenres {
            let key = MusicMemorySnapshot.key(genre)
            let matches = genreAdjacencyMap.first { key.contains($0.key) || $0.key.contains(key) }?.value ?? []
            for candidate in matches {
                let cKey = MusicMemorySnapshot.key(candidate)
                if !ownedKeys.contains(cKey) && seen.insert(cKey).inserted {
                    result.append(candidate)
                }
            }
        }
        for fallback in fallbackDiscoveryGenres {
            let fKey = MusicMemorySnapshot.key(fallback)
            if !ownedKeys.contains(fKey) && seen.insert(fKey).inserted {
                result.append(fallback)
            }
        }
        return result
    }

    private static func genreCandidates(from signals: [String: Signal], limit: Int) -> [(name: String, songs: [Song])] {
        var groups: [String: [Signal]] = [:]
        for signal in signals.values {
            guard let genre = signal.song.genre?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !genre.isEmpty else { continue }
            groups[genre, default: []].append(signal)
        }
        let ranked = groups
            .map { (name: $0.key, signals: $0.value) }
            .sorted { lhs, rhs in
                let left = lhs.signals.reduce(0) { $0 + $1.plays + ($1.isLiked ? 2 : 0) }
                let right = rhs.signals.reduce(0) { $0 + $1.plays + ($1.isLiked ? 2 : 0) }
                return left == right ? lhs.name < rhs.name : left > right
            }
        return ranked.prefix(limit).map { group in
            let songs = group.signals
                .sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    if lhs.song.title != rhs.song.title { return lhs.song.title < rhs.song.title }
                    return lhs.song.videoId < rhs.song.videoId
                }
                .map(\.song)
            return (group.name, songs)
        }
    }

    private static func songsPlayed(_ history: [PlayRecord], hours: Range<Int>) -> [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        let calendar = Calendar.current
        for record in history {
            let hour = calendar.component(.hour, from: record.playedAt)
            guard hours.contains(hour), seen.insert(record.song.videoId).inserted else { continue }
            result.append(record.song)
        }
        return result
    }

    private static func songsPlayedOnWeekends(_ history: [PlayRecord], calendar: Calendar) -> [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        for record in history where calendar.isDateInWeekend(record.playedAt) {
            guard seen.insert(record.song.videoId).inserted else { continue }
            result.append(record.song)
        }
        return result
    }

    private static func matchingSongs(for term: String, in songs: [Song], limit: Int) -> [Song]? {
        let foldedTerm = term.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard !foldedTerm.isEmpty else { return nil }
        var seen = Set<String>()
        var result: [Song] = []
        for song in songs {
            guard seen.insert(song.videoId).inserted else { continue }
            let haystack = [song.title, song.artist, song.albumName ?? "", song.genre ?? ""]
                .joined(separator: " ")
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            guard haystack.contains(foldedTerm) else { continue }
            result.append(song)
            if result.count >= limit { break }
        }
        return result
    }

    private static func cleaned(_ songs: [Song], memory: MusicMemorySnapshot, limit: Int) -> [Song] {
        guard limit > 0 else { return [] }
        var ids = Set<String>()
        var identityKeys = Set<String>()
        var result: [Song] = []
        for song in songs {
            guard !song.videoId.isEmpty, ids.insert(song.videoId).inserted else { continue }
            if memory.isEnabled {
                if let track = memory.tracks[song.videoId], track.feedback < 0 { continue }
                if (memory.artistAffinity[MusicMemorySnapshot.artistKey(for: song)] ?? 0) <= -0.6 { continue }
            }
            let hasIdentity = !song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !song.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasIdentity {
                guard identityKeys.insert(LibraryDuplicates.key(for: song)).inserted else { continue }
            }
            result.append(song)
            if result.count >= limit { break }
        }
        return result
    }

    private static func minimumCount(for layout: UserMusicChoiceLayout) -> Int {
        switch layout {
        case .hero: return 4
        case .shelf, .compact: return 3
        }
    }

    private static func freshnessPenalty(for songs: [Song], signals: [String: Signal]) -> Double {
        let played = songs.filter { (signals[$0.videoId]?.plays ?? 0) > 0 }.count
        return min(20, Double(played))
    }

    private static func shortArtist(_ artist: String) -> String {
        let primary = MusicMemorySnapshot.primaryArtist(artist)
        return primary.count > 22 ? String(primary.prefix(21)) + "…" : primary
    }

    private static func kindRank(_ kind: UserMusicChoiceKind) -> Int {
        UserMusicChoiceKind.allCases.firstIndex(of: kind) ?? 0
    }

    /// Fingerprints the inputs that actually change the result. The hour bucket
    /// makes time-sensitive rows rotate on their own while the layout stays
    /// stable inside a session.
    public static func signature(
        store: LibraryStore,
        memory: MusicMemorySnapshot,
        searchHistory: [String],
        freshCount: Int,
        now: Date
    ) -> String {
        let calendar = Calendar.current
        let day = calendar.ordinality(of: .day, in: .year, for: now) ?? 0
        let hour = calendar.component(.hour, from: now)
        var hasher = FNV1a()
        let libraryFingerprint = String(store.historyCount) + "|" + String(store.liked.count)
            + "|" + String(store.downloads.count) + "|" + String(store.playlists.count)
        hasher.combine(libraryFingerprint)
        hasher.combine(searchHistory.prefix(8).joined(separator: "|"))
        hasher.combine(String(memory.updatedAt.timeIntervalSince1970))
        hasher.combine(String(freshCount) + "|" + String(day) + "|" + String(hour))
        return String(hasher.value, radix: 16)
    }

    private struct FNV1a {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        mutating func combine(_ string: String) {
            for byte in string.utf8 {
                value ^= UInt64(byte)
                value = value &* 0x0000_0100_0000_01b3
            }
        }
    }
}

// MARK: - Cache

/// Disposable snapshot cache. It lives under Caches/OpenTune/UserMusicChoices,
/// never contains user-owned data, and is safe to delete at any time.
public actor UserMusicChoicesCache: FeatureCacheParticipant {
    public static let shared = UserMusicChoicesCache()

    public nonisolated let cacheID = "userMusicChoices"
    public nonisolated let cacheDisplayName = "Music Choices"

    private let directory: URL
    private let fileURL: URL
    public static let maxAge: TimeInterval = 24 * 3_600

    public init(directory: URL? = nil) {
        let resolved = directory ?? FeatureCacheDirectory.url("UserMusicChoices")
        self.directory = resolved
        self.fileURL = resolved.appendingPathComponent("snapshot.json")
    }

    public func load(allowStale: Bool = true) -> UserMusicChoicesSnapshot? {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(UserMusicChoicesSnapshot.self, from: data) else {
            return nil
        }
        guard !allowStale else { return snapshot }
        return Date().timeIntervalSince(snapshot.generatedAt) <= Self.maxAge ? snapshot : nil
    }

    @discardableResult
    public func save(_ snapshot: UserMusicChoicesSnapshot) -> Bool {
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    public func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: usage.bytes,
            diskEntries: usage.entries
        )
    }

    public func purgeCacheMemory() async {}

    public func clearCache() async {
        clear()
    }

    public func pruneCache() async {
        FeatureCacheDirectory.prune(directory, maxBytes: 4 * 1_024 * 1_024, maxAge: Self.maxAge)
    }
}

// MARK: - Narration

/// Optional on-device subtitle narration. Every call is grounded in a section
/// that already contains real songs; the deterministic engine subtitle is kept
/// whenever the model is unavailable, slow or produces something unsuitable.
public enum UserMusicChoicesNarrator {
    public static func subtitle(for section: UserMusicChoiceSection) async -> String? {
        guard section.songs.count >= 3 else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let seeds = section.seedArtists.prefix(2).joined(separator: ", ")
            let prompt = seeds.isEmpty
                ? "Write a four-word subtitle for a music app row called " + section.title + "."
                : "Write a four-word subtitle for a " + section.title + " row featuring " + seeds + "."
            do {
                let session = LanguageModelSession(
                    instructions: "You write terse music-app section subtitles. Reply with the subtitle only, no quotes."
                )
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count <= 48 else { return nil }
                return text
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}
