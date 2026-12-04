import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

// MARK: - Listening modes

/// The intentional shape of a DJ session. Modes are not cosmetic: each one
/// changes the plan (library share, novelty, search seeds), the ranking
/// signals and the energy curve used to order the upcoming queue.
public enum DJListeningMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case forYou, discover, favorites, rediscover, mix, mood, similar, energy, chill, focus, throwback, surprise, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .forYou: return "For You"
        case .discover: return "Discover"
        case .favorites: return "Favorites"
        case .rediscover: return "Rediscover"
        case .mix: return "Mix"
        case .mood: return "Mood"
        case .similar: return "Similar"
        case .energy: return "Energy"
        case .chill: return "Chill"
        case .focus: return "Focus"
        case .throwback: return "Throwback"
        case .surprise: return "Surprise"
        case .custom: return "Custom"
        }
    }

    public var systemImage: String {
        switch self {
        case .forYou: return "sparkles"
        case .discover: return "safari"
        case .favorites: return "heart.fill"
        case .rediscover: return "clock.arrow.circlepath"
        case .mix: return "square.stack.3d.up"
        case .mood: return "face.smiling"
        case .similar: return "waveform"
        case .energy: return "bolt.fill"
        case .chill: return "leaf.fill"
        case .focus: return "brain.head.profile"
        case .throwback: return "calendar"
        case .surprise: return "dice"
        case .custom: return "text.bubble"
        }
    }

    public var detail: String {
        switch self {
        case .forYou: return "Your taste, updated as you listen"
        case .discover: return "Unfamiliar music picked for your taste"
        case .favorites: return "Proven favourites you keep finishing"
        case .rediscover: return "Music you loved but have not played lately"
        case .mix: return "A balance of familiar music and new finds"
        case .mood: return "Built around a mood you choose"
        case .similar: return "Continues the current musical direction"
        case .energy: return "Builds a fuller, more energetic session"
        case .chill: return "Keeps the session calm and steady"
        case .focus: return "Fewer disruptive changes"
        case .throwback: return "Returns to music you enjoyed before"
        case .surprise: return "Wider discovery with fewer repeats"
        case .custom: return "Follows your own instruction"
        }
    }

    /// The intent this mode applies on top of any instruction the listener gave.
    public func intent(base: DJIntent, preferences: DJPreferences) -> DJIntent {
        var intent = base
        switch self {
        case .forYou:
            // For You is the neutral mode: it must not erase an explicit
            // request such as "more like this" or "something new".
            break
        case .discover, .surprise:
            intent.action = .discover
            intent.mood = nil
        case .favorites, .throwback:
            intent.action = .familiar
            intent.mood = nil
        case .rediscover:
            intent.action = .unheardRecently
            intent.mood = nil
        case .mix:
            intent.action = .steer
            intent.mood = nil
        case .mood:
            intent.action = .steer
            intent.mood = preferences.mood ?? intent.mood ?? .chill
        case .similar:
            intent.action = .moreLikeThis
            intent.mood = nil
        case .energy:
            intent.action = .steer
            intent.mood = .energy
            intent.terms = "energetic"
        case .chill:
            intent.action = .steer
            intent.mood = .chill
            intent.terms = "chill"
        case .focus:
            intent.action = .steer
            intent.mood = .focus
            intent.terms = "focus"
        case .custom:
            break
        }
        return intent
    }

    public var isNoveltyForward: Bool { self == .discover || self == .surprise }
    public var isFamiliarityForward: Bool { self == .favorites || self == .throwback }
}

// MARK: - Preferences

public enum DJRepetitionPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case avoidRecent, balanced, allow

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .avoidRecent: return "Avoid recently played"
        case .balanced: return "Balanced"
        case .allow: return "Allow repeats"
        }
    }
}

public enum DJGenreDiversity: String, Codable, CaseIterable, Identifiable, Sendable {
    case low, balanced, high

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .low: return "Similar"
        case .balanced: return "Balanced"
        case .high: return "Varied"
        }
    }

    /// How many tracks from one genre may cluster before the sequencer pushes
    /// a different genre forward.
    var maxRun: Int {
        switch self {
        case .low: return 4
        case .balanced: return 2
        case .high: return 1
        }
    }
}

/// User-owned DJ controls. Persisted by the app; all values are optional in the
/// decoder so older stored preferences keep loading.
public struct DJPreferences: Codable, Equatable, Sendable {
    /// 0 = lean toward discovery, 1 = lean toward proven favourites.
    public var familiarity: Double
    public var artistDiversity: Int
    public var genreDiversity: DJGenreDiversity
    public var repetition: DJRepetitionPreference
    public var languages: [String]
    /// 0 = calm, 1 = energetic. Used when the mode has no stronger mood.
    public var energy: Double
    public var mood: MoodStationKind?
    public var allowExplicit: Bool

    public static let `default` = DJPreferences()

    public init(
        familiarity: Double = 0.55,
        artistDiversity: Int = 2,
        genreDiversity: DJGenreDiversity = .balanced,
        repetition: DJRepetitionPreference = .balanced,
        languages: [String] = [],
        energy: Double = 0.55,
        mood: MoodStationKind? = nil,
        allowExplicit: Bool = true
    ) {
        self.familiarity = min(max(familiarity, 0), 1)
        self.artistDiversity = min(max(artistDiversity, 1), 4)
        self.genreDiversity = genreDiversity
        self.repetition = repetition
        self.languages = languages.map { $0.lowercased() }.filter { !$0.isEmpty }
        self.energy = min(max(energy, 0), 1)
        self.mood = mood
        self.allowExplicit = allowExplicit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            familiarity: try c.decodeIfPresent(Double.self, forKey: .familiarity) ?? 0.55,
            artistDiversity: try c.decodeIfPresent(Int.self, forKey: .artistDiversity) ?? 2,
            genreDiversity: try c.decodeIfPresent(DJGenreDiversity.self, forKey: .genreDiversity) ?? .balanced,
            repetition: try c.decodeIfPresent(DJRepetitionPreference.self, forKey: .repetition) ?? .balanced,
            languages: try c.decodeIfPresent([String].self, forKey: .languages) ?? [],
            energy: try c.decodeIfPresent(Double.self, forKey: .energy) ?? 0.55,
            mood: try c.decodeIfPresent(MoodStationKind.self, forKey: .mood),
            allowExplicit: try c.decodeIfPresent(Bool.self, forKey: .allowExplicit) ?? true
        )
    }

    /// Familiar/new split for a plan that does not otherwise force one side.
    public var libraryShare: Double { min(0.85, max(0.15, 0.2 + familiarity * 0.6)) }

    /// The energy the sequencer aims for at the start of a session.
    public func targetEnergy(for mode: DJListeningMode) -> Double {
        switch mode {
        case .energy: return 0.82
        case .chill, .focus: return 0.28
        case .discover, .surprise: return 0.55
        default: return min(max(energy, 0.15), 0.9)
        }
    }

    /// Energy drift per track: high-energy sessions keep building, focus/chill
    /// settle and everything else stays close to the listener preference.
    public func energyStep(for mode: DJListeningMode) -> Double {
        switch mode {
        case .energy: return 0.035
        case .chill, .focus: return -0.02
        case .discover, .surprise: return 0.01
        default: return 0.012
        }
    }
}

// MARK: - Feedback

/// Lightweight, persistent feedback that is deliberately separate from Music
/// Memory: it only steers DJ recommendations, so resetting it never erases the
/// actual listening history.
public struct DJFeedback: Codable, Equatable, Sendable {
    public var likedSongIds: Set<String>
    public var dislikedSongIds: Set<String>
    public var rejectedSongIds: Set<String>
    public var avoidedArtistKeys: Set<String>
    public var dislikedArtistKeys: Set<String>
    public var dislikedGenreKeys: Set<String>
    public var updatedAt: Date

    public init(
        likedSongIds: Set<String> = [], dislikedSongIds: Set<String> = [], rejectedSongIds: Set<String> = [],
        avoidedArtistKeys: Set<String> = [], dislikedArtistKeys: Set<String> = [], dislikedGenreKeys: Set<String> = [],
        updatedAt: Date = .distantPast
    ) {
        self.likedSongIds = likedSongIds
        self.dislikedSongIds = dislikedSongIds
        self.rejectedSongIds = rejectedSongIds
        self.avoidedArtistKeys = avoidedArtistKeys
        self.dislikedArtistKeys = dislikedArtistKeys
        self.dislikedGenreKeys = dislikedGenreKeys
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        likedSongIds = try c.decodeIfPresent(Set<String>.self, forKey: .likedSongIds) ?? []
        dislikedSongIds = try c.decodeIfPresent(Set<String>.self, forKey: .dislikedSongIds) ?? []
        rejectedSongIds = try c.decodeIfPresent(Set<String>.self, forKey: .rejectedSongIds) ?? []
        avoidedArtistKeys = try c.decodeIfPresent(Set<String>.self, forKey: .avoidedArtistKeys) ?? []
        dislikedArtistKeys = try c.decodeIfPresent(Set<String>.self, forKey: .dislikedArtistKeys) ?? []
        dislikedGenreKeys = try c.decodeIfPresent(Set<String>.self, forKey: .dislikedGenreKeys) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }

    public var isEmpty: Bool {
        likedSongIds.isEmpty && dislikedSongIds.isEmpty && rejectedSongIds.isEmpty && avoidedArtistKeys.isEmpty
            && dislikedArtistKeys.isEmpty && dislikedGenreKeys.isEmpty
    }

    public mutating func moreLike(_ song: Song, now: Date = Date()) {
        likedSongIds.insert(song.videoId)
        dislikedSongIds.remove(song.videoId)
        rejectedSongIds.remove(song.videoId)
        dislikedArtistKeys.remove(MusicMemorySnapshot.artistKey(for: song))
        if let genre = song.genre { dislikedGenreKeys.remove(MusicMemorySnapshot.key(genre)) }
        updatedAt = now
    }

    public mutating func lessLike(_ song: Song, now: Date = Date()) {
        dislikedSongIds.insert(song.videoId)
        likedSongIds.remove(song.videoId)
        dislikedArtistKeys.insert(MusicMemorySnapshot.artistKey(for: song))
        if let genre = song.genre { dislikedGenreKeys.insert(MusicMemorySnapshot.key(genre)) }
        updatedAt = now
    }

    public mutating func reject(_ song: Song, now: Date = Date()) {
        rejectedSongIds.insert(song.videoId)
        likedSongIds.remove(song.videoId)
        updatedAt = now
    }

    public mutating func avoid(artistOf song: Song, now: Date = Date()) {
        avoidedArtistKeys.insert(MusicMemorySnapshot.artistKey(for: song))
        updatedAt = now
    }

    public func isAvoided(_ song: Song) -> Bool {
        avoidedArtistKeys.contains(MusicMemorySnapshot.artistKey(for: song))
    }

    public func isDisliked(_ song: Song) -> Bool {
        dislikedSongIds.contains(song.videoId)
            || dislikedArtistKeys.contains(MusicMemorySnapshot.artistKey(for: song))
            || song.genre.map { dislikedGenreKeys.contains(MusicMemorySnapshot.key($0)) } == true
    }

    public func score(_ song: Song) -> Double {
        var score = 0.0
        if likedSongIds.contains(song.videoId) { score += 0.35 }
        if dislikedSongIds.contains(song.videoId) { score -= 0.65 }
        if rejectedSongIds.contains(song.videoId) { score -= 0.9 }
        if isAvoided(song) { score -= 1.4 }
        return score
    }

    public mutating func reset() {
        self = DJFeedback()
    }
}

// MARK: - On-device language signal

/// Language preferences rely only on the text we actually have (title and
/// artist) and only when the recogniser is confident. Nothing is inferred from
/// the catalogue or invented; when recognition is unsure the preference simply
/// stops filtering.
public enum DJLanguageDetection {
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var values: [String: String?] = [:]
    }

    private static let cache = Cache()

    public static func language(for song: Song) -> String? {
        let key = IntelligenceText.normalized(song.title + " " + song.artist)
        guard !key.isEmpty else { return nil }
        cache.lock.lock()
        if let cached = cache.values[key] {
            cache.lock.unlock()
            return cached
        }
        cache.lock.unlock()

        let detected = detect(song.title + " " + song.artist)
        cache.lock.lock()
        if cache.values.count > 2_000 { cache.values.removeAll(keepingCapacity: true) }
        cache.values[key] = detected
        cache.lock.unlock()
        return detected
    }

    private static func detect(_ text: String) -> String? {
        #if canImport(NaturalLanguage)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage,
              let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant],
              confidence >= 0.62 else { return nil }
        return dominant.rawValue.lowercased()
        #else
        return nil
        #endif
    }
}

// MARK: - Session sequencing

/// Orders chosen tracks into a coherent session instead of a score-sorted list.
/// It respects energy progression, artist and genre diversity, and falls back to
/// the existing Intelligent Shuffle spread when no analysis is available.
public enum DJSessionSequencer {
    public static func order(
        _ songs: [Song], after current: Song?, analyses: [String: TrackAudioAnalysis],
        mode: DJListeningMode, preferences: DJPreferences
    ) -> [Song] {
        guard songs.count > 2 else { return songs }
        let usableEnergy = songs.contains { analyses[$0.videoId]?.energy != nil } || current.flatMap { analyses[$0.videoId]?.energy } != nil
        guard usableEnergy else { return IntelligentShuffle.spread(songs, after: current) }

        var remaining = songs
        var result: [Song] = []
        var target = current.flatMap { analyses[$0.videoId]?.energy } ?? preferences.targetEnergy(for: mode)
        var lastTempo = current.flatMap { analyses[$0.videoId]?.tempoBPM }
        let step = preferences.energyStep(for: mode)
        var lastArtists: [String] = current.map { [MusicMemorySnapshot.artistKey(for: $0)] } ?? []
        var lastAlbum = current?.albumName.map(MusicMemorySnapshot.key)
        var lastGenre = current?.genre.map(MusicMemorySnapshot.key)
        var genreRun = lastGenre == nil ? 0 : 1

        while !remaining.isEmpty {
            var bestIndex = 0
            var bestCost = Double.infinity
            for (index, song) in remaining.enumerated() {
                let energy = analyses[song.videoId]?.energy
                var cost = energy.map { abs($0 - target) } ?? 0.45
                // Prefer a neighbour that can mix cleanly: half/double-time and
                // small tempo drifts are compatible; a large jump is penalised.
                if let bpm = analyses[song.videoId]?.tempoBPM, bpm > 0, let lastTempo, lastTempo > 0 {
                    let direct = abs(bpm - lastTempo) / lastTempo
                    let halfTime = abs(bpm * 2 - lastTempo) / lastTempo
                    let doubleTime = abs(bpm - lastTempo * 2) / (lastTempo * 2)
                    cost += min(0.4, min(direct, min(halfTime, doubleTime)) * 1.4)
                }
                let artist = MusicMemorySnapshot.artistKey(for: song)
                if lastArtists.last == artist {
                    cost += 0.75
                } else if lastArtists.suffix(3).contains(artist) {
                    cost += 0.3
                }
                if lastArtists.suffix(3).filter({ $0 == artist }).count >= 2 { cost += 2.2 }
                if let album = song.albumName.map(MusicMemorySnapshot.key), !album.isEmpty, album == lastAlbum {
                    cost += 0.25
                }
                if let genre = song.genre.map(MusicMemorySnapshot.key), genre == lastGenre,
                   genreRun >= preferences.genreDiversity.maxRun { cost += 0.6 }
                if cost < bestCost { bestCost = cost; bestIndex = index }
            }
            let song = remaining.remove(at: bestIndex)
            result.append(song)
            if let energy = analyses[song.videoId]?.energy { target = min(1.0, max(0.0, energy + step)) }
            if let bpm = analyses[song.videoId]?.tempoBPM, bpm > 0 { lastTempo = bpm }
            let artist = MusicMemorySnapshot.artistKey(for: song)
            lastArtists.append(artist)
            if lastArtists.count > 3 { lastArtists.removeFirst() }
            lastAlbum = song.albumName.map(MusicMemorySnapshot.key)
            let genre = song.genre.map(MusicMemorySnapshot.key)
            genreRun = genre != nil && genre == lastGenre ? genreRun + 1 : (genre == nil ? 0 : 1)
            lastGenre = genre
        }
        return result
    }
}