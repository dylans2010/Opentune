import Foundation

/// Public catalogue metadata for one track. Only fields Listenify already has
/// are used; nothing here is inferred when the value is unknown.
public struct MIMusicItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var artistID: String?
    public var artist: String
    public var albumID: String?
    public var album: String?
    public var genre: String?
    public var releaseYear: Int?
    public var durationSeconds: Double?
    public var isExplicit: Bool?
    public var isLocal: Bool

    // Optional audio features. They stay nil unless real analysis produced them.
    public var tempoBPM: Double?
    public var energy: Double?
    public var loudnessDB: Double?
    public var acousticness: Double?
    public var instrumentalness: Double?
    public var valence: Double?
    public var musicalKey: String?

    public init(
        id: String,
        title: String,
        artistID: String? = nil,
        artist: String,
        albumID: String? = nil,
        album: String? = nil,
        genre: String? = nil,
        releaseYear: Int? = nil,
        durationSeconds: Double? = nil,
        isExplicit: Bool? = nil,
        isLocal: Bool = false,
        tempoBPM: Double? = nil,
        energy: Double? = nil,
        loudnessDB: Double? = nil,
        acousticness: Double? = nil,
        instrumentalness: Double? = nil,
        valence: Double? = nil,
        musicalKey: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artistID = artistID
        self.artist = artist
        self.albumID = albumID
        self.album = album
        self.genre = genre
        self.releaseYear = releaseYear
        self.durationSeconds = durationSeconds
        self.isExplicit = isExplicit
        self.isLocal = isLocal
        self.tempoBPM = tempoBPM
        self.energy = energy
        self.loudnessDB = loudnessDB
        self.acousticness = acousticness
        self.instrumentalness = instrumentalness
        self.valence = valence
        self.musicalKey = musicalKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        artistID = try c.decodeIfPresent(String.self, forKey: .artistID)
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        albumID = try c.decodeIfPresent(String.self, forKey: .albumID)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        genre = try c.decodeIfPresent(String.self, forKey: .genre)
        releaseYear = try c.decodeIfPresent(Int.self, forKey: .releaseYear)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        isExplicit = try c.decodeIfPresent(Bool.self, forKey: .isExplicit)
        isLocal = try c.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
        tempoBPM = try c.decodeIfPresent(Double.self, forKey: .tempoBPM)
        energy = try c.decodeIfPresent(Double.self, forKey: .energy)
        loudnessDB = try c.decodeIfPresent(Double.self, forKey: .loudnessDB)
        acousticness = try c.decodeIfPresent(Double.self, forKey: .acousticness)
        instrumentalness = try c.decodeIfPresent(Double.self, forKey: .instrumentalness)
        valence = try c.decodeIfPresent(Double.self, forKey: .valence)
        musicalKey = try c.decodeIfPresent(String.self, forKey: .musicalKey)
    }

    /// Stable lower-cased artist key; the credit line is kept as authored.
    public var artistKey: String { MIKey.artist(artist) }
    public var genreKey: String? { genre.map(MIKey.normalize) }
}

/// Coarse, privacy-safe context. No location, no device identifiers, no text.
public struct MIContext: Codable, Hashable, Sendable {
    public var hour: Int
    public var weekday: Int
    public var output: Output
    public var isOffline: Bool
    public var isPrivateSession: Bool
    public var sessionEnergy: Double?

    public enum Output: String, Codable, Sendable, CaseIterable {
        case unknown, speakers, headphones, bluetooth, carPlay, airPlay
    }

    public init(
        hour: Int = Calendar.current.component(.hour, from: Date()),
        weekday: Int = Calendar.current.component(.weekday, from: Date()),
        output: Output = .unknown,
        isOffline: Bool = false,
        isPrivateSession: Bool = false,
        sessionEnergy: Double? = nil
    ) {
        self.hour = min(23, max(0, hour))
        self.weekday = min(7, max(1, weekday))
        self.output = output
        self.isOffline = isOffline
        self.isPrivateSession = isPrivateSession
        self.sessionEnergy = sessionEnergy
    }

    public static func now(output: Output = .unknown, privateSession: Bool = false) -> MIContext {
        let components = Calendar.current.dateComponents([.hour, .weekday], from: Date())
        return MIContext(
            hour: components.hour ?? 12,
            weekday: components.weekday ?? 1,
            output: output,
            isPrivateSession: privateSession
        )
    }

    /// Evening/night buckets used by temporal affinity. Coarse on purpose.
    public var timeBucket: Int {
        switch hour {
        case 5..<11: return 0   // morning
        case 11..<15: return 1  // midday
        case 15..<19: return 2  // afternoon
        case 19..<23: return 3  // evening
        default: return 4       // night
        }
    }

    public var slotKey: String { "t\(timeBucket)-w\(weekday)" }
}

public enum MIKey {
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let cleaned = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func artist(_ credit: String) -> String {
        // "A feat. B" and "A & B" belong to the primary credit for affinity.
        var base = credit
        for marker in [" feat. ", " feat ", " featuring ", " ft. ", " with "] {
            if let range = base.range(of: marker, options: .caseInsensitive) {
                base = String(base[..<range.lowerBound])
            }
        }
        return normalize(base)
    }

    public static func tokens(_ text: String) -> [String] {
        normalize(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// FNV-1a, stable across launches and platforms (Swift's `hashValue` is not).
    public static func hash(_ token: String) -> UInt32 {
        var value: UInt32 = 2166136261
        for byte in token.utf8 {
            value ^= UInt32(byte)
            value = value &* 16777619
        }
        return value
    }
}

/// A ranked recommendation with the reasons that produced it.
public struct MIRankedItem: Identifiable, Sendable, Equatable {
    public var id: String { item.id }
    public var item: MIMusicItem
    public var score: Double
    public var components: [String: Double]
    public var reasons: [String]
    public var confidence: Double
    public var isExploration: Bool

    public init(
        item: MIMusicItem,
        score: Double,
        components: [String: Double] = [:],
        reasons: [String] = [],
        confidence: Double = 0.5,
        isExploration: Bool = false
    ) {
        self.item = item
        self.score = score
        self.components = components
        self.reasons = reasons
        self.confidence = confidence
        self.isExploration = isExploration
    }
}

/// Everything the caller may ask for when ranking.
public struct MIRequest: Sendable {
    public enum Objective: String, Sendable, CaseIterable {
        case forYou, discover, favorites, rediscover, similarToSeed, similarArtist,
             genre, energy, chill, focus, throwback, hiddenGems, familiar, surprise,
             lateNight, morning, library, journey
    }

    public var objective: Objective
    public var limit: Int
    public var context: MIContext
    public var seed: MIMusicItem?
    public var exclude: Set<String>
    public var libraryOnly: Bool
    public var novelty: Double
    public var artistDiversity: Int
    public var allowLocalFiles: Bool
    public var explorationBudget: Double

    public init(
        objective: Objective = .forYou,
        limit: Int = 20,
        context: MIContext = .now(),
        seed: MIMusicItem? = nil,
        exclude: Set<String> = [],
        libraryOnly: Bool = false,
        novelty: Double = 0.4,
        artistDiversity: Int = 2,
        allowLocalFiles: Bool = true,
        explorationBudget: Double = 0.15
    ) {
        self.objective = objective
        self.limit = max(1, limit)
        self.context = context
        self.seed = seed
        self.exclude = exclude
        self.libraryOnly = libraryOnly
        self.novelty = min(1, max(0, novelty))
        self.artistDiversity = max(1, artistDiversity)
        self.allowLocalFiles = allowLocalFiles
        self.explorationBudget = min(0.5, max(0, explorationBudget))
    }
}
