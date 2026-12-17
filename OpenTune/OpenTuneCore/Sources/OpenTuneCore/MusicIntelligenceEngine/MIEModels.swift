import Foundation

/// How an artist mentioned in a request must relate to the generated tracks.
public enum MIEArtistMode: String, Codable, CaseIterable, Sendable {
    /// Every track must contain the artist as a verified performer (primary, co-primary or featured).
    case requiredArtist
    /// Every track must contain at least one of a group of requested artists; representation is balanced.
    case anyRequestedArtist
    /// Every track must contain all of the requested artists together.
    case allRequestedArtists
    /// The artist must be a primary (non-featured) credited performer.
    case primaryArtistOnly
    /// The artist must be the only credited performer (no features, no collabs).
    case soloArtistOnly
    /// The artist must appear specifically as a featured performer.
    case featuredArtistOnly
    /// Musical similarity to the artist is requested; participation is NOT required.
    case similarToArtist
    /// Inspired-by / "like X but not X" style reference; participation is NOT required.
    case inspiredByArtist
    /// The artist must never appear in any performance credit.
    case excludedArtist
    /// Discover collaborators: tracks where the artist appears alongside other artists.
    case collaboratorDiscovery
}

/// Where inside a track's credits an artist must (or must not) appear.
public enum MIECreditPosition: String, Codable, CaseIterable, Sendable {
    case any
    case primary
    case featured
    case solo
}

/// A single artist constraint extracted from the request.
public struct MIEArtistRequirement: Hashable, Sendable, Codable {
    /// The artist name exactly as the user wrote it.
    public var name: String
    /// Canonical catalogue identity when resolved (YouTube Music browse id).
    public var browseId: String?
    public var mode: MIEArtistMode
    /// For collaboration requests: the artist that must appear as the featured performer.
    public var featuredPartner: String?
    /// For collaboration requests: browse id of the featured partner.
    public var featuredPartnerBrowseId: String?
    /// Grouping key so `anyRequestedArtist`/`allRequestedArtists` requirements apply jointly.
    public var groupID: Int

    public init(
        name: String,
        browseId: String? = nil,
        mode: MIEArtistMode = .requiredArtist,
        featuredPartner: String? = nil,
        featuredPartnerBrowseId: String? = nil,
        groupID: Int = 0
    ) {
        self.name = name
        self.browseId = browseId
        self.mode = mode
        self.featuredPartner = featuredPartner
        self.featuredPartnerBrowseId = featuredPartnerBrowseId
        self.groupID = groupID
    }
}

/// Whether the listener wants explicit content.
public enum MIEExplicitPolicy: String, Codable, Sendable {
    case unspecified
    case allowed
    case cleanOnly
}

/// How much of the listener's history a generation may draw from.
public enum MIEMusicScope: String, Codable, Sendable {
    case catalogAndLibrary
    case catalogOnly
    case libraryOnly
}

/// Discovery posture applied inside the eligible pool only.
public enum MIEDiscoveryPreference: String, Codable, Sendable {
    case balanced
    case favorites
    case deepCuts
    case newDiscovery
    case trending
}

/// A fully structured interpretation of a natural-language music request.
public struct MIEGenerationIntent: Hashable, Sendable, Codable {
    public var rawPrompt: String
    public var artistRequirements: [MIEArtistRequirement]
    public var excludedArtistNames: [String]
    public var excludedSongKeys: [String]
    public var excludedTerms: [String]
    public var referenceCurrentTrack: Bool
    public var requiredAlbum: String?
    public var similarityReferences: [String]
    public var seedSongTitle: String?
    public var moods: [String]
    public var genres: [String]
    public var languages: [String]
    public var activities: [String]
    public var descriptors: [String]
    public var minYear: Int?
    public var maxYear: Int?
    public var explicitPolicy: MIEExplicitPolicy
    public var instrumentalOnly: Bool
    public var targetSongCount: Int?
    public var targetDurationMs: Int64?
    public var scope: MIEMusicScope
    public var unplayedOnly: Bool
    public var playedOnly: Bool
    public var discoveryPreference: MIEDiscoveryPreference
    public var energyArc: MIEEnergyArc?
    public var preserveOrderHint: Bool
    public var usedFoundationModels: Bool
    public var clarifications: [String]

    public init(
        rawPrompt: String,
        artistRequirements: [MIEArtistRequirement] = [],
        excludedArtistNames: [String] = [],
        excludedSongKeys: [String] = [],
        excludedTerms: [String] = [],
        referenceCurrentTrack: Bool = false,
        requiredAlbum: String? = nil,
        similarityReferences: [String] = [],
        seedSongTitle: String? = nil,
        moods: [String] = [],
        genres: [String] = [],
        languages: [String] = [],
        activities: [String] = [],
        descriptors: [String] = [],
        minYear: Int? = nil,
        maxYear: Int? = nil,
        explicitPolicy: MIEExplicitPolicy = .unspecified,
        instrumentalOnly: Bool = false,
        targetSongCount: Int? = nil,
        targetDurationMs: Int64? = nil,
        scope: MIEMusicScope = .catalogAndLibrary,
        unplayedOnly: Bool = false,
        playedOnly: Bool = false,
        discoveryPreference: MIEDiscoveryPreference = .balanced,
        energyArc: MIEEnergyArc? = nil,
        preserveOrderHint: Bool = false,
        usedFoundationModels: Bool = false,
        clarifications: [String] = []
    ) {
        self.rawPrompt = rawPrompt
        self.artistRequirements = artistRequirements
        self.excludedArtistNames = excludedArtistNames
        self.excludedSongKeys = excludedSongKeys
        self.excludedTerms = excludedTerms
        self.referenceCurrentTrack = referenceCurrentTrack
        self.requiredAlbum = requiredAlbum
        self.similarityReferences = similarityReferences
        self.seedSongTitle = seedSongTitle
        self.moods = moods
        self.genres = genres
        self.languages = languages
        self.activities = activities
        self.descriptors = descriptors
        self.minYear = minYear
        self.maxYear = maxYear
        self.explicitPolicy = explicitPolicy
        self.instrumentalOnly = instrumentalOnly
        self.targetSongCount = targetSongCount
        self.targetDurationMs = targetDurationMs
        self.scope = scope
        self.unplayedOnly = unplayedOnly
        self.playedOnly = playedOnly
        self.discoveryPreference = discoveryPreference
        self.energyArc = energyArc
        self.preserveOrderHint = preserveOrderHint
        self.usedFoundationModels = usedFoundationModels
        self.clarifications = clarifications
    }

    /// Artist names that must appear on every track (any credit position).
    public var requiredArtistNames: [String] {
        artistRequirements.filter { $0.mode == .requiredArtist || $0.mode == .primaryArtistOnly || $0.mode == .soloArtistOnly || $0.mode == .featuredArtistOnly }.map(\.name)
    }

    public var hasArtistConstraints: Bool {
        !artistRequirements.isEmpty || !excludedArtistNames.isEmpty
    }

    public var hasHardConstraints: Bool {
        hasArtistConstraints || requiredAlbum != nil || explicitPolicy == .cleanOnly
            || minYear != nil || maxYear != nil || scope == .libraryOnly
            || unplayedOnly || playedOnly || targetSongCount != nil || targetDurationMs != nil
            || !excludedSongKeys.isEmpty
    }
}

/// Requested energy progression across the playlist (0 = calm, 1 = aggressive).
public struct MIEEnergyArc: Hashable, Sendable, Codable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = min(1, max(0, start))
        self.end = min(1, max(0, end))
    }
}

/// Why a candidate was rejected by mandatory validation.
public enum MIERejection: String, Codable, Hashable, Sendable {
    case missingRequiredArtist
    case missingCollaborationPartner
    case wrongCreditPosition
    case excludedArtistPresent
    case excludedSong
    case explicitContent
    case outsideReleaseRange
    case wrongAlbum
    case libraryOnlyViolation
    case alreadyPlayed
    case neverPlayedViolation
    case duplicateRecording
    case emptyIdentity
    case unverifiableCredits
}

/// A candidate song plus the engine's assessment of it.
public struct MIECandidate: Hashable, Sendable {
    public var song: Song
    public var score: Double
    public var componentScores: [String: Double]
    public var rejectionReasons: [MIERejection]
    public var metadataConfidence: Double
    public var isLocked: Bool

    public init(song: Song, score: Double = 0, componentScores: [String: Double] = [:], rejectionReasons: [MIERejection] = [], metadataConfidence: Double = 0, isLocked: Bool = false) {
        self.song = song
        self.score = score
        self.componentScores = componentScores
        self.rejectionReasons = rejectionReasons
        self.metadataConfidence = metadataConfidence
        self.isLocked = isLocked
    }

    public var isEligible: Bool { rejectionReasons.isEmpty }
}

/// Options controlling a generation run.
public struct MIEGenerateOptions: Hashable, Sendable {
    public var scope: MIEMusicScope
    public var length: PlaylistGenerationRequest.Length
    public var allowExplicit: Bool
    public var maxCandidates: Int
    public var retrievalRounds: Int
    public var allowFoundationModels: Bool

    public init(
        scope: MIEMusicScope = .catalogAndLibrary,
        length: PlaylistGenerationRequest.Length = .automatic,
        allowExplicit: Bool = true,
        maxCandidates: Int = 600,
        retrievalRounds: Int = 3,
        allowFoundationModels: Bool = true
    ) {
        self.scope = scope
        self.length = length
        self.allowExplicit = allowExplicit
        self.maxCandidates = maxCandidates
        self.retrievalRounds = retrievalRounds
        self.allowFoundationModels = allowFoundationModels
    }
}

/// Live progress of a generation, mapped to real pipeline stages.
public enum MIEStage: String, Codable, Sendable, CaseIterable {
    case interpreting
    case resolvingEntities
    case retrievingLibrary
    case retrievingCatalog
    case enriching
    case validating
    case personalizing
    case ranking
    case composing
    case optimizing
    case finalizing

    public var progress: Double {
        switch self {
        case .interpreting: return 0.04
        case .resolvingEntities: return 0.12
        case .retrievingLibrary: return 0.24
        case .retrievingCatalog: return 0.42
        case .enriching: return 0.55
        case .validating: return 0.66
        case .personalizing: return 0.76
        case .ranking: return 0.84
        case .composing: return 0.9
        case .optimizing: return 0.95
        case .finalizing: return 0.99
        }
    }

    public var title: String {
        switch self {
        case .interpreting: return String(localized: "Understanding your request…")
        case .resolvingEntities: return String(localized: "Resolving artists and albums…")
        case .retrievingLibrary: return String(localized: "Searching your library…")
        case .retrievingCatalog: return String(localized: "Searching the catalogue…")
        case .enriching: return String(localized: "Verifying credits and details…")
        case .validating: return String(localized: "Checking every requirement…")
        case .personalizing: return String(localized: "Personalising the picks…")
        case .ranking: return String(localized: "Ranking the best matches…")
        case .composing: return String(localized: "Composing the playlist…")
        case .optimizing: return String(localized: "Ordering the tracks…")
        case .finalizing: return String(localized: "Finalising…")
        }
    }
}

/// Measured quality of a finished generation.
public struct MIEQualityReport: Hashable, Sendable, Codable {
    public var trackCount: Int
    public var verifiedTrackCount: Int
    public var hardConstraintViolations: Int
    public var duplicateGroupsRemoved: Int
    public var rejectedCandidateCount: Int
    public var averageMetadataConfidence: Double
    public var catalogResolutionRate: Double

    public init(
        trackCount: Int = 0,
        verifiedTrackCount: Int = 0,
        hardConstraintViolations: Int = 0,
        duplicateGroupsRemoved: Int = 0,
        rejectedCandidateCount: Int = 0,
        averageMetadataConfidence: Double = 0,
        catalogResolutionRate: Double = 0
    ) {
        self.trackCount = trackCount
        self.verifiedTrackCount = verifiedTrackCount
        self.hardConstraintViolations = hardConstraintViolations
        self.duplicateGroupsRemoved = duplicateGroupsRemoved
        self.rejectedCandidateCount = rejectedCandidateCount
        self.averageMetadataConfidence = averageMetadataConfidence
        self.catalogResolutionRate = catalogResolutionRate
    }
}

/// The finished product of a generation run.
public struct MIEGenerationResult: Hashable, Sendable {
    public var title: String
    public var summary: String
    public var explanation: String
    public var songs: [Song]
    public var intent: MIEGenerationIntent
    public var sessionID: String
    public var usedFoundationModels: Bool
    public var quality: MIEQualityReport
    public var note: String?
    public var clarifications: [String]

    public init(
        title: String,
        summary: String,
        explanation: String,
        songs: [Song],
        intent: MIEGenerationIntent,
        sessionID: String,
        usedFoundationModels: Bool = false,
        quality: MIEQualityReport = MIEQualityReport(),
        note: String? = nil,
        clarifications: [String] = []
    ) {
        self.title = title
        self.summary = summary
        self.explanation = explanation
        self.songs = songs
        self.intent = intent
        self.sessionID = sessionID
        self.usedFoundationModels = usedFoundationModels
        self.quality = quality
        self.note = note
        self.clarifications = clarifications
    }

    /// Bridge into the existing playlist-saving/playback types.
    public var generatedPlaylist: GeneratedPlaylist {
        GeneratedPlaylist(
            title: title,
            summary: summary,
            songs: songs,
            usedFoundationModels: usedFoundationModels,
            note: note
        )
    }
}

/// Everything the engine needs from the host app. All closures are Sendable so
/// the engine can run on any actor.
public struct MIEEnvironment: Sendable {
    public var store: LibraryStore
    public var source: RecommendationCatalogSource
    public var memory: @Sendable () async -> MusicMemorySnapshot
    public var now: @Sendable () -> Date

    public init(
        store: LibraryStore,
        source: RecommendationCatalogSource = InnertubeRecommendationSource(),
        memory: @escaping @Sendable () async -> MusicMemorySnapshot = { MusicMemoryStore.shared.snapshot() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.source = source
        self.memory = memory
        self.now = now
    }
}
