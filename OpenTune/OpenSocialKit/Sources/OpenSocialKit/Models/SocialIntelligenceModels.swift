import Foundation

/// Privacy-preserving summary of a user's music taste used for Blends and Group Discovery.
public struct SocialTasteSummary: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var userId: String
    public var topGenres: [String: Double]
    public var topArtists: [String: Double]
    public var moodWeights: [String: Double]
    public var topTrackIds: [String]
    public var recentTrackRefs: [SocialTrackRef]
    public var averageEnergy: Double?
    public var averageTempoBPM: Double?
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        userId: String,
        topGenres: [String: Double] = [:],
        topArtists: [String: Double] = [:],
        moodWeights: [String: Double] = [:],
        topTrackIds: [String] = [],
        recentTrackRefs: [SocialTrackRef] = [],
        averageEnergy: Double? = nil,
        averageTempoBPM: Double? = nil,
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.topGenres = topGenres
        self.topArtists = topArtists
        self.moodWeights = moodWeights
        self.topTrackIds = topTrackIds
        self.recentTrackRefs = recentTrackRefs
        self.averageEnergy = averageEnergy
        self.averageTempoBPM = averageTempoBPM
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        self.topGenres = try c.decodeIfPresent([String: Double].self, forKey: .topGenres) ?? [:]
        self.topArtists = try c.decodeIfPresent([String: Double].self, forKey: .topArtists) ?? [:]
        self.moodWeights = try c.decodeIfPresent([String: Double].self, forKey: .moodWeights) ?? [:]
        self.topTrackIds = try c.decodeIfPresent([String].self, forKey: .topTrackIds) ?? []
        self.recentTrackRefs = try c.decodeIfPresent([SocialTrackRef].self, forKey: .recentTrackRefs) ?? []
        self.averageEnergy = try c.decodeIfPresent(Double.self, forKey: .averageEnergy)
        self.averageTempoBPM = try c.decodeIfPresent(Double.self, forKey: .averageTempoBPM)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Recommendation produced for a Blend or Group Discovery session.
public struct SocialRecommendedTrack: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { track.id }
    public var track: SocialTrackRef
    public var score: Double
    public var contributorUserIds: [String]
    public var reason: String?
    public var isDiscovery: Bool
    public var schemaVersion: Int

    public init(
        track: SocialTrackRef,
        score: Double,
        contributorUserIds: [String] = [],
        reason: String? = nil,
        isDiscovery: Bool = false,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.track = track
        self.score = score
        self.contributorUserIds = contributorUserIds
        self.reason = reason
        self.isDiscovery = isDiscovery
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.track = try c.decode(SocialTrackRef.self, forKey: .track)
        self.score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
        self.contributorUserIds = try c.decodeIfPresent([String].self, forKey: .contributorUserIds) ?? []
        self.reason = try c.decodeIfPresent(String.self, forKey: .reason)
        self.isDiscovery = try c.decodeIfPresent(Bool.self, forKey: .isDiscovery) ?? false
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// A member's taste contribution to a Blend session.
public struct BlendMemberContribution: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { userId }
    public var userId: String
    public var tasteSummary: SocialTasteSummary
    public var contributedTrackIds: [String]
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        userId: String,
        tasteSummary: SocialTasteSummary,
        contributedTrackIds: [String] = [],
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.tasteSummary = tasteSummary
        self.contributedTrackIds = contributedTrackIds
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.tasteSummary = try c.decode(SocialTasteSummary.self, forKey: .tasteSummary)
        self.contributedTrackIds = try c.decodeIfPresent([String].self, forKey: .contributedTrackIds) ?? []
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Computed musical compatibility summary across Blend members.
public struct BlendCompatibilityReport: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    /// Normalized score in 0.0...1.0.
    public var score: Double
    public var sharedGenres: [String]
    public var sharedArtists: [String]
    public var sharedTrackIds: [String]
    public var summaryText: String
    public var computedAt: Date
    public var schemaVersion: Int

    public init(
        score: Double,
        sharedGenres: [String] = [],
        sharedArtists: [String] = [],
        sharedTrackIds: [String] = [],
        summaryText: String = "",
        computedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.score = min(1.0, max(0.0, score))
        self.sharedGenres = sharedGenres
        self.sharedArtists = sharedArtists
        self.sharedTrackIds = sharedTrackIds
        self.summaryText = summaryText
        self.computedAt = computedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
        self.sharedGenres = try c.decodeIfPresent([String].self, forKey: .sharedGenres) ?? []
        self.sharedArtists = try c.decodeIfPresent([String].self, forKey: .sharedArtists) ?? []
        self.sharedTrackIds = try c.decodeIfPresent([String].self, forKey: .sharedTrackIds) ?? []
        self.summaryText = try c.decodeIfPresent(String.self, forKey: .summaryText) ?? ""
        self.computedAt = try c.decodeIfPresent(Date.self, forKey: .computedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Multi-user taste-blended playlist session.
public struct BlendSession: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var title: String
    public var creatorUserId: String
    public var memberIds: [String]
    public var contributions: [BlendMemberContribution]
    public var compatibility: BlendCompatibilityReport?
    public var tracks: [SocialRecommendedTrack]
    public var createdAt: Date
    public var refreshedAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        creatorUserId: String,
        memberIds: [String],
        contributions: [BlendMemberContribution] = [],
        compatibility: BlendCompatibilityReport? = nil,
        tracks: [SocialRecommendedTrack] = [],
        createdAt: Date = Date(),
        refreshedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.title = title
        self.creatorUserId = creatorUserId
        self.memberIds = memberIds
        self.contributions = contributions
        self.compatibility = compatibility
        self.tracks = tracks
        self.createdAt = createdAt
        self.refreshedAt = refreshedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.creatorUserId = try c.decode(String.self, forKey: .creatorUserId)
        self.memberIds = try c.decodeIfPresent([String].self, forKey: .memberIds) ?? []
        self.contributions = try c.decodeIfPresent([BlendMemberContribution].self, forKey: .contributions) ?? []
        self.compatibility = try c.decodeIfPresent(BlendCompatibilityReport.self, forKey: .compatibility)
        self.tracks = try c.decodeIfPresent([SocialRecommendedTrack].self, forKey: .tracks) ?? []
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.refreshedAt = try c.decodeIfPresent(Date.self, forKey: .refreshedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// A track candidate inside a Group Discovery session with per-member votes.
public struct GroupDiscoveryTrack: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Vote: String, Codable, Sendable, Hashable {
        case like
        case pass
        case save
    }

    public var id: String
    public var recommendation: SocialRecommendedTrack
    public var votes: [String: Vote]
    public var playedAt: Date?
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        recommendation: SocialRecommendedTrack,
        votes: [String: Vote] = [:],
        playedAt: Date? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.recommendation = recommendation
        self.votes = votes
        self.playedAt = playedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.recommendation = try c.decode(SocialRecommendedTrack.self, forKey: .recommendation)
        self.votes = try c.decodeIfPresent([String: Vote].self, forKey: .votes) ?? [:]
        self.playedAt = try c.decodeIfPresent(Date.self, forKey: .playedAt)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Post-session summary of a Group Discovery session.
public struct GroupDiscoveryRecap: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var sessionId: String
    public var topVotedTracks: [SocialTrackRef]
    public var totalTracksExplored: Int
    public var totalSaves: Int
    public var generatedAt: Date
    public var schemaVersion: Int

    public init(
        sessionId: String,
        topVotedTracks: [SocialTrackRef] = [],
        totalTracksExplored: Int = 0,
        totalSaves: Int = 0,
        generatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.sessionId = sessionId
        self.topVotedTracks = topVotedTracks
        self.totalTracksExplored = totalTracksExplored
        self.totalSaves = totalSaves
        self.generatedAt = generatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionId = try c.decode(String.self, forKey: .sessionId)
        self.topVotedTracks = try c.decodeIfPresent([SocialTrackRef].self, forKey: .topVotedTracks) ?? []
        self.totalTracksExplored = try c.decodeIfPresent(Int.self, forKey: .totalTracksExplored) ?? 0
        self.totalSaves = try c.decodeIfPresent(Int.self, forKey: .totalSaves) ?? 0
        self.generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Interactive group music discovery session.
public struct GroupDiscoverySession: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var title: String
    public var hostUserId: String
    public var participantIds: [String]
    public var discoveryIntensity: Double
    public var familiarityBalance: Double
    public var tracks: [GroupDiscoveryTrack]
    public var isActive: Bool
    public var recap: GroupDiscoveryRecap?
    public var createdAt: Date
    public var endedAt: Date?
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        hostUserId: String,
        participantIds: [String],
        discoveryIntensity: Double = 0.5,
        familiarityBalance: Double = 0.5,
        tracks: [GroupDiscoveryTrack] = [],
        isActive: Bool = true,
        recap: GroupDiscoveryRecap? = nil,
        createdAt: Date = Date(),
        endedAt: Date? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.title = title
        self.hostUserId = hostUserId
        self.participantIds = participantIds
        self.discoveryIntensity = min(1.0, max(0.0, discoveryIntensity))
        self.familiarityBalance = min(1.0, max(0.0, familiarityBalance))
        self.tracks = tracks
        self.isActive = isActive
        self.recap = recap
        self.createdAt = createdAt
        self.endedAt = endedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.hostUserId = try c.decode(String.self, forKey: .hostUserId)
        self.participantIds = try c.decodeIfPresent([String].self, forKey: .participantIds) ?? []
        self.discoveryIntensity = try c.decodeIfPresent(Double.self, forKey: .discoveryIntensity) ?? 0.5
        self.familiarityBalance = try c.decodeIfPresent(Double.self, forKey: .familiarityBalance) ?? 0.5
        self.tracks = try c.decodeIfPresent([GroupDiscoveryTrack].self, forKey: .tracks) ?? []
        self.isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        self.recap = try c.decodeIfPresent(GroupDiscoveryRecap.self, forKey: .recap)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
