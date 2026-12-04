import Foundation

// The public model surface of RecommendationKit. These types describe
// music entities, recommendation objectives and policies, results and
// explanations. They are the only values that cross the package API and
// they deliberately carry no application-specific types: the app maps its
// own `Song` / `Album` / `Artist` into `MusicItem` at the integration
// boundary (see `UserMusicRecommendationManager`).

public enum MusicItemKind: String, Codable, Hashable, Sendable, CaseIterable {
    case track
    case artist
    case album
    case genre
    case playlist
}

/// A catalog entity the recommendation system reasons about.
public struct MusicItem: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var kind: MusicItemKind
    public var title: String
    public var artistID: String?
    public var artistName: String?
    public var albumID: String?
    public var albumName: String?
    public var genreName: String?
    public var durationSeconds: Double
    public var isDownloaded: Bool
    public var isLiked: Bool
    /// The catalog's explicit-content flag. It is carried so a policy
    /// can filter explicitly explicit material; a catalog that has no
    /// flag reports false rather than guessing.
    public var isExplicit: Bool
    public var releaseYear: Int?

    public init(
        id: String,
        kind: MusicItemKind = .track,
        title: String,
        artistID: String? = nil,
        artistName: String? = nil,
        albumID: String? = nil,
        albumName: String? = nil,
        genreName: String? = nil,
        durationSeconds: Double = 0,
        isDownloaded: Bool = false,
        isLiked: Bool = false,
        isExplicit: Bool = false,
        releaseYear: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.artistID = artistID
        self.artistName = artistName
        self.albumID = albumID
        self.albumName = albumName
        self.genreName = genreName
        self.durationSeconds = durationSeconds.isFinite ? max(0, durationSeconds) : 0
        self.isDownloaded = isDownloaded
        self.isLiked = isLiked
        self.isExplicit = isExplicit
        self.releaseYear = releaseYear
    }

    /// Stable grouping key for the artist (used for affinity tables and
    /// diversity). Falls back to the lowercased display name when the
    /// catalog exposes no artist identifier, and is empty when unknown.
    public var artistKey: String {
        if let artistID, !artistID.isEmpty { return "id:\(artistID)" }
        let name = (artistName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name.isEmpty ? "" : "name:\(name)"
    }

    public var albumKey: String {
        if let albumID, !albumID.isEmpty { return "id:\(albumID)" }
        let name = (albumName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name.isEmpty ? "" : "name:\(name)"
    }

    public var genreKey: String {
        let name = (genreName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name.isEmpty ? "" : name
    }

    public var hasUnknownArtist: Bool { artistKey.isEmpty }
    public var isTrack: Bool { kind == .track }
}

/// Where a listening interaction came from. Never inferred from private
/// device data — only from explicit playback state.
public enum ListeningSource: String, Codable, Hashable, Sendable, CaseIterable {
    case library
    case playlist
    case search
    case radio
    case downloads
    case offline
    case recommendation
    case external
}

/// The listening situation a recommendation request is made in. Only
/// music-related, explicitly available context is represented.
public struct RecommendationContextSnapshot: Hashable, Codable, Sendable {
    public var date: Date
    public var source: ListeningSource
    public var isOffline: Bool
    public var seedItemID: String?
    public var sessionID: UUID?

    public init(
        date: Date = Date(),
        source: ListeningSource = .library,
        isOffline: Bool = false,
        seedItemID: String? = nil,
        sessionID: UUID? = nil
    ) {
        self.date = date
        self.source = source
        self.isOffline = isOffline
        self.seedItemID = seedItemID
        self.sessionID = sessionID
    }

    public var hour: Int { Calendar.current.component(.hour, from: date) }
    public var weekday: Int { Calendar.current.component(.weekday, from: date) }
    public var isWeekend: Bool { weekday == 1 || weekday == 7 }
}

/// What the recommendation is for. Each consumer of the package maps to
/// one objective; the ranking policy follows from it.
public enum RecommendationObjective: String, Codable, Hashable, Sendable, CaseIterable {
    case forYou
    case discovery
    case rediscovery
    case quickPicks
    case dj
    case intelligentShuffle
    case similar
    case offlineMix
    case moodStation
    case search

    public var nativeIdentifier: Int32 {
        switch self {
        case .forYou: return 0
        case .discovery: return 1
        case .rediscovery: return 2
        case .quickPicks: return 3
        case .dj: return 4
        case .intelligentShuffle: return 5
        case .similar: return 6
        case .offlineMix: return 7
        case .moodStation: return 8
        case .search: return 9
        }
    }
}

/// Constraints applied to one recommendation request.
public struct RecommendationPolicy: Hashable, Codable, Sendable {
    public var objective: RecommendationObjective
    public var limit: Int
    /// 0...1 share of exploration (unfamiliar candidates) in the result.
    public var explorationRate: Double
    /// 0...1 strength of the diversity reranking pass.
    public var diversityWeight: Double
    /// Candidates below this confidence are dropped when positive
    /// alternatives exist.
    public var minimumConfidence: Double
    public var requiresDownloaded: Bool
    public var allowUnfamiliar: Bool
    public var avoidRecentlyRecommended: Bool
    /// Whether explicit-flagged catalog items may be recommended.
    public var allowExplicit: Bool

    public init(
        objective: RecommendationObjective,
        limit: Int = 20,
        explorationRate: Double = 0.15,
        diversityWeight: Double = 0.35,
        minimumConfidence: Double = 0,
        requiresDownloaded: Bool = false,
        allowUnfamiliar: Bool = true,
        avoidRecentlyRecommended: Bool = true,
        allowExplicit: Bool = true
    ) {
        self.objective = objective
        self.limit = max(0, limit)
        self.explorationRate = explorationRate.isFinite ? min(max(explorationRate, 0), 1) : 0
        self.diversityWeight = diversityWeight.isFinite ? min(max(diversityWeight, 0), 1) : 0
        self.minimumConfidence = minimumConfidence.isFinite ? min(max(minimumConfidence, 0), 1) : 0
        self.requiresDownloaded = requiresDownloaded
        self.allowUnfamiliar = allowUnfamiliar
        self.avoidRecentlyRecommended = avoidRecentlyRecommended
        self.allowExplicit = allowExplicit
    }
}

/// The consumers of RecommendationKit inside the application. These are
/// engineering identifiers; each maps to a policy, never to new UI.
public enum RecommendationConsumer: String, Codable, Hashable, Sendable, CaseIterable {
    case home
    case quickPicks
    case forYouRightNow
    case frequentlyAccessed
    case dj
    case intelligentShuffle
    case discover
    case rediscover
    case moodStations
    case search
    case relatedArtists
    case relatedAlbums
    case relatedTracks
    case playlistGeneration
    case playlistCompletion
    case intelligentDownloads
    case offlineMix
    case automaticQueue
    case libraryIntelligence
    case musicMemory
    case userMusicChoices
    case predictiveHome

    /// The default policy for this consumer. Consumers differ in
    /// objective and constraints, never in the learning model.
    public var defaultPolicy: RecommendationPolicy {
        switch self {
        case .home, .predictiveHome:
            return RecommendationPolicy(objective: .forYou, limit: 30)
        case .quickPicks, .frequentlyAccessed:
            return RecommendationPolicy(objective: .quickPicks, limit: 12, explorationRate: 0.05)
        case .forYouRightNow:
            return RecommendationPolicy(objective: .forYou, limit: 8, explorationRate: 0.1)
        case .dj, .automaticQueue:
            return RecommendationPolicy(objective: .dj, limit: 5, explorationRate: 0.1, diversityWeight: 0.25)
        case .intelligentShuffle:
            return RecommendationPolicy(objective: .intelligentShuffle, limit: 10, diversityWeight: 0.45)
        case .discover, .moodStations:
            return RecommendationPolicy(objective: .discovery, limit: 25, explorationRate: 0.5)
        case .rediscover, .libraryIntelligence:
            return RecommendationPolicy(objective: .rediscovery, limit: 20, explorationRate: 0.1)
        case .search, .relatedTracks, .playlistCompletion:
            return RecommendationPolicy(objective: .similar, limit: 25, diversityWeight: 0.2)
        case .relatedArtists, .relatedAlbums:
            return RecommendationPolicy(objective: .similar, limit: 15, diversityWeight: 0.3)
        case .playlistGeneration:
            return RecommendationPolicy(objective: .forYou, limit: 50, explorationRate: 0.25, diversityWeight: 0.4)
        case .intelligentDownloads, .offlineMix:
            return RecommendationPolicy(objective: .offlineMix, limit: 20, requiresDownloaded: true)
        case .musicMemory, .userMusicChoices:
            return RecommendationPolicy(objective: .quickPicks, limit: 10)
        }
    }
}

/// The single request shape the orchestrator accepts.
public struct RecommendationRequest: Hashable, Sendable {
    public var consumer: RecommendationConsumer
    public var policy: RecommendationPolicy
    public var context: RecommendationContextSnapshot
    public var seedItem: MusicItem?
    public var excludedItemIDs: Set<String>

    public init(
        consumer: RecommendationConsumer,
        policy: RecommendationPolicy? = nil,
        context: RecommendationContextSnapshot = RecommendationContextSnapshot(),
        seedItem: MusicItem? = nil,
        excludedItemIDs: Set<String> = []
    ) {
        self.consumer = consumer
        self.policy = policy ?? consumer.defaultPolicy
        self.context = context
        self.seedItem = seedItem
        self.excludedItemIDs = excludedItemIDs
    }
}

/// A grounded explanation for one recommendation. The reason is chosen
/// from the signal that actually drove the score; it is never invented
/// after ranking.
public struct RecommendationExplanation: Hashable, Codable, Sendable {
    public enum Reason: Hashable, Codable, Sendable {
        case favoriteArtist(String)
        case favoriteGenre(String)
        case similarTo(String)
        case previouslyEnjoyed(String)
        case listeningContext(String)
        case controlledDiscovery
        case rediscoveredFavorite(String)

        public var text: String {
            switch self {
            case let .favoriteArtist(name): return "You listen to \(name) often"
            case let .favoriteGenre(genre): return "A \(genre) pick that fits your taste"
            case let .similarTo(title): return "Similar to \(title), which you play often"
            case let .previouslyEnjoyed(title): return "A favorite you have played before: \(title)"
            case let .listeningContext(context): return "Fits your \(context) listening"
            case .controlledDiscovery: return "A new direction for your library"
            case let .rediscoveredFavorite(title): return "\(title) is back from your earlier listening"
            }
        }
    }

    public var reason: Reason
    public var text: String

    public init(reason: Reason) {
        self.reason = reason
        self.text = reason.text
    }
}

/// One recommendation, with its score, honest confidence and model
/// provenance. `item` is always a real catalog entity supplied by the
/// application's `RecommendationCatalog`.
public struct RecommendationResult: Hashable, Sendable {
    public var item: MusicItem
    public var score: Double
    public var confidence: Double
    public var explanation: RecommendationExplanation?
    public var recommendationID: String
    public var modelVersion: Int
    public var isExploration: Bool

    public init(
        item: MusicItem,
        score: Double,
        confidence: Double,
        explanation: RecommendationExplanation? = nil,
        recommendationID: String,
        modelVersion: Int,
        isExploration: Bool = false
    ) {
        self.item = item
        self.score = score.isFinite ? score : 0
        self.confidence = confidence.isFinite ? min(max(confidence, 0), 1) : 0
        self.explanation = explanation
        self.recommendationID = recommendationID
        self.modelVersion = modelVersion
        self.isExploration = isExploration
    }
}

/// Why a recommendation request returned fewer results than asked for.
public enum RecommendationEmptyReason: String, Codable, Hashable, Sendable {
    case none
    case noCandidates
    case catalogUnavailable
    case allCandidatesExcluded
    case offlineUnavailable
    case coldStart
}

public struct RecommendationResultBundle: Sendable {
    public var results: [RecommendationResult]
    public var objective: RecommendationObjective
    public var modelVersion: Int
    public var emptyReason: RecommendationEmptyReason
    public var generatedAt: Date
    public var durationSeconds: Double
    public var isColdStart: Bool

    public init(
        results: [RecommendationResult],
        objective: RecommendationObjective,
        modelVersion: Int,
        emptyReason: RecommendationEmptyReason,
        generatedAt: Date = Date(),
        durationSeconds: Double = 0,
        isColdStart: Bool = false
    ) {
        self.results = results
        self.objective = objective
        self.modelVersion = modelVersion
        self.emptyReason = emptyReason
        self.generatedAt = generatedAt
        self.durationSeconds = durationSeconds.isFinite ? durationSeconds : 0
        self.isColdStart = isColdStart
    }

    public var isEmpty: Bool { results.isEmpty }
}

/// The outcome of one recommendation, as observed by the application.
/// Only outcomes the app can actually observe are represented, so learning
/// never guesses what the user did.
public struct RecommendationFeedback: Hashable, Sendable, Codable {
    public enum Outcome: String, Codable, Hashable, Sendable, CaseIterable {
        case displayed
        case selected
        case played
        case completed
        case skippedEarly
        case skipped
        case favorited
        case rejected
        case ignored
    }

    public var recommendationID: String
    public var item: MusicItem
    public var objective: RecommendationObjective
    public var outcome: Outcome
    public var occurredAt: Date
    public var modelVersion: Int

    public init(
        recommendationID: String,
        item: MusicItem,
        objective: RecommendationObjective,
        outcome: Outcome,
        occurredAt: Date = Date(),
        modelVersion: Int
    ) {
        self.recommendationID = recommendationID
        self.item = item
        self.objective = objective
        self.outcome = outcome
        self.occurredAt = occurredAt
        self.modelVersion = modelVersion
    }
}
