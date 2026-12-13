import Foundation

public enum PlaybackOriginKind: String, Codable, Hashable, Sendable, CaseIterable {
    case search
    case library
    case album
    case artist
    case playlist
    case favorites
    case recentlyPlayed
    case quickPicks
    case discover
    case home
    case dj
    case smartShuffle
    case radio
    case rediscover
    case sharedPlaylist
    case manualQueue
    case automaticRecommendation
    case restoredSession
    case siri
    case external
    case unknown
}

public struct PlaybackOriginMetadata: Hashable, Codable, Sendable {
    public var kind: PlaybackOriginKind
    public var identifier: String?
    public var title: String?
    public var searchQuery: String?
    public var artistID: String?
    public var albumID: String?
    public var playlistID: String?
    public var sessionID: UUID?
    public var isUserInitiated: Bool
    public var timestamp: Date
    public var recommendationPolicy: RecommendationObjective?

    public init(
        kind: PlaybackOriginKind,
        identifier: String? = nil,
        title: String? = nil,
        searchQuery: String? = nil,
        artistID: String? = nil,
        albumID: String? = nil,
        playlistID: String? = nil,
        sessionID: UUID? = nil,
        isUserInitiated: Bool = true,
        timestamp: Date = Date(),
        recommendationPolicy: RecommendationObjective? = nil
    ) {
        self.kind = kind
        self.identifier = identifier
        self.title = title
        self.searchQuery = searchQuery
        self.artistID = artistID
        self.albumID = albumID
        self.playlistID = playlistID
        self.sessionID = sessionID
        self.isUserInitiated = isUserInitiated
        self.timestamp = timestamp
        self.recommendationPolicy = recommendationPolicy
    }

    public static func search(
        track: MusicItem,
        query: String?,
        sessionID: UUID = UUID(),
        timestamp: Date = Date()
    ) -> PlaybackOriginMetadata {
        PlaybackOriginMetadata(
            kind: .search,
            identifier: track.id,
            title: "Search",
            searchQuery: query?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            artistID: track.artistID,
            albumID: track.albumID,
            sessionID: sessionID,
            isUserInitiated: true,
            timestamp: timestamp,
            recommendationPolicy: .search
        )
    }
}

public struct SearchSessionAnchor: Hashable, Codable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var item: MusicItem
    public var origin: PlaybackOriginMetadata
    public var sessionID: UUID
    public var generation: UInt64
    public var establishedAt: Date
    /// Meaningful early skips of session-generated recommendations. Drives the
    /// staged blend toward the listener's established taste and, past the
    /// de-anchor threshold, ends the anchored session.
    public var rejectionCount: Int

    /// Rejections at or above which the anchored search context is abandoned
    /// in favour of personalized recommendations.
    public static let deAnchorThreshold = 3

    public init(
        item: MusicItem,
        origin: PlaybackOriginMetadata,
        sessionID: UUID,
        generation: UInt64,
        establishedAt: Date = Date(),
        rejectionCount: Int = 0,
        schemaVersion: Int = SearchSessionAnchor.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.item = item
        self.origin = origin
        self.sessionID = sessionID
        self.generation = generation
        self.establishedAt = establishedAt
        self.rejectionCount = rejectionCount
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, item, origin, sessionID, generation, establishedAt, rejectionCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        item = try container.decode(MusicItem.self, forKey: .item)
        origin = try container.decode(PlaybackOriginMetadata.self, forKey: .origin)
        sessionID = try container.decode(UUID.self, forKey: .sessionID)
        generation = try container.decode(UInt64.self, forKey: .generation)
        establishedAt = try container.decodeIfPresent(Date.self, forKey: .establishedAt) ?? Date(timeIntervalSince1970: 0)
        rejectionCount = try container.decodeIfPresent(Int.self, forKey: .rejectionCount) ?? 0
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
