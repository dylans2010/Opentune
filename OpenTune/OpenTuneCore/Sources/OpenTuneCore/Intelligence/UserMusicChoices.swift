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
}

public enum UserMusicChoiceLayout: String, Codable, Sendable {
    /// Artwork-first hero cards (For You Right Now / More for You).
    case hero
    /// Standard horizontal shelf.
    case shelf
    /// Compact row of square artwork.
    case compact
}

public struct UserMusicChoiceSection: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: UserMusicChoiceKind
    public var title: String
    public var subtitle: String
    public var layout: UserMusicChoiceLayout
    public var songs: [Song]
    public var seedArtists: [String]
    /// 0...100, higher is more relevant right now. Used for ordering only.
    public var relevance: Double
    public var generatedAt: Date

    public init(
        id: String? = nil,
        kind: UserMusicChoiceKind,
        title: String,
        subtitle: String,
        layout: UserMusicChoiceLayout = .shelf,
        songs: [Song],
        seedArtists: [String] = [],
        relevance: Double,
        generatedAt: Date = Date()
    ) {
        self.id = id ?? "choice-" + kind.rawValue
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.layout = layout
        self.songs = songs
        self.seedArtists = seedArtists
        self.relevance = relevance
        self.generatedAt = generatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(UserMusicChoiceKind.self, forKey: .kind) ?? .moreForYou
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "choice-" + kind.rawValue
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        layout = try c.decodeIfPresent(UserMusicChoiceLayout.self, forKey: .layout) ?? .shelf
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        seedArtists = try c.decodeIfPresent([String].self, forKey: .seedArtists) ?? []
        relevance = try c.decodeIfPresent(Double.self, forKey: .relevance) ?? 0
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? .distantPast
    }
}

public struct UserMusicChoicesSnapshot: Codable, Equatable, Sendable {
    public static let schemaVersion = 1
    public var schemaVersion: Int
    public var generatedAt: Date
    /// Cheap fingerprint of the signals that produced this snapshot. The app
    /// refreshes only when this changes or when the cache age is exceeded.
    public var contextSignature: String
    public var sections: [UserMusicChoiceSection]

    public init(
        generatedAt: Date = Date(),
        contextSignature: String,
        sections: [UserMusicChoiceSection]
    ) {
        schemaVersion = Self.schemaVersion
        self.generatedAt = generatedAt
        self.contextSignature = contextSignature
        self.sections = sections
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersion
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? .distantPast
        contextSignature = try c.decodeIfPresent(String.self, forKey: .contextSignature) ?? ""
        sections = try c.decodeIfPresent([UserMusicChoiceSection].self, forKey: .sections) ?? []
    }

    public static let empty = UserMusicChoicesSnapshot(contextSignature: "", sections: [])

    public var isEmpty: Bool { sections.isEmpty }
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
        var lastPlayed: Date?
        var firstPlayed: Date?
        var dateAdded: Date?
        var isLiked = false
        var isDownloaded = false
        var feedback = 0

        var score: Int {
            plays * 2 + completions + (isLiked ? 3 : 0) + (isDownloaded ? 1 : 0)
                - min(3, skips) + feedback * 2
        }
    }

    private struct Candidate {
        var kind: UserMusicChoiceKind
        var title: String
        var subtitle: String
        var layout: UserMusicChoiceLayout
        var songs: [Song]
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
        let signals = buildSignals(from: store, memory: memory)
        // Dictionary iteration order is randomised per process, so every row
        // starts from a stable order and every comparator has a full tie-break.
        let orderedSignals = signals.values.sorted { $0.song.videoId < $1.song.videoId }
        let librarySongs = store.allLibrarySongs()
        let ownedIds = Set(librarySongs.map(\.videoId))
        let libraryArtistKeys = Set(librarySongs.map { MusicMemorySnapshot.artistKey(for: $0) })

        let fresh = freshCandidates.filter { song in
            !song.videoId.isEmpty && !song.isLocalTrack && !ownedIds.contains(song.videoId)
        }
        let personalizedFresh = RecommendationEngine.personalize(fresh, memory: memory, now: now)
        let artists = rankedArtists(from: signals)
        let topArtistNames = Array(artists.prefix(5).map(\.artist))
        let topArtistKeys = Set(topArtistNames.map { MusicMemorySnapshot.key($0) })

        var candidates: [Candidate] = []

        func add(
            _ kind: UserMusicChoiceKind,
            _ title: String,
            _ subtitle: String,
            layout: UserMusicChoiceLayout = .shelf,
            songs: [Song],
            seedArtists: [String] = [],
            relevance: Double
        ) {
            let clean = cleaned(songs, memory: memory, limit: limitPerSection)
            guard clean.count >= minimumCount(for: layout) else { return }
            candidates.append(
                Candidate(
                    kind: kind,
                    title: title,
                    subtitle: subtitle,
                    layout: layout,
                    songs: clean,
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
                genre.name,
                "From your library",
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
                    kind: candidate.kind,
                    title: candidate.title,
                    subtitle: candidate.subtitle,
                    layout: candidate.layout,
                    songs: candidate.songs,
                    seedArtists: candidate.seedArtists,
                    relevance: candidate.relevance,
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
                    title: "Because You Searched",
                    subtitle: term,
                    layout: .shelf,
                    songs: matched,
                    relevance: 30,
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
        return UserMusicChoicesSnapshot(generatedAt: now, contextSignature: signature, sections: sections)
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

    // MARK: - Signals

    private static func buildSignals(from store: LibraryStore, memory: MusicMemorySnapshot) -> [String: Signal] {
        var map: [String: Signal] = [:]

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
            map[skip.videoId] = signal
        }
        if memory.isEnabled {
            for (id, track) in memory.tracks where map[id] != nil {
                map[id]?.feedback = track.feedback
            }
        }
        return map
    }

    private static func rankedArtists(from signals: [String: Signal]) -> [(artist: String, score: Int)] {
        var scores: [String: Int] = [:]
        for signal in signals.values where signal.score > 0 {
            let artist = MusicMemorySnapshot.primaryArtist(signal.song.artist)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !artist.isEmpty else { continue }
            scores[artist, default: 0] += signal.score
        }
        return scores
            .map { (artist: $0.key, score: $0.value) }
            .sorted { $0.score == $1.score ? $0.artist < $1.artist : $0.score > $1.score }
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
