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

public enum AutomaticQueueOwnershipPolicy: String, Codable, Hashable, Sendable {
    case anchoredContextual
    case playlistContinuation
    case djDirected
    case radioContinuation
    case disabled
}

public struct PlaybackOriginSnapshot: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var kind: PlaybackOriginKind
    public var selectedTrackID: String?
    public var originID: String?
    public var query: String?
    public var artistID: String?
    public var albumID: String?
    public var playlistID: String?
    public var sessionID: UUID
    public var isUserInitiated: Bool
    public var timestamp: Date
    public var metadata: [String: String]
    public var queueOwnershipPolicy: AutomaticQueueOwnershipPolicy
    public var recommendationPolicy: String?

    public init(
        kind: PlaybackOriginKind,
        selectedTrackID: String? = nil,
        originID: String? = nil,
        query: String? = nil,
        artistID: String? = nil,
        albumID: String? = nil,
        playlistID: String? = nil,
        sessionID: UUID = UUID(),
        isUserInitiated: Bool = true,
        timestamp: Date = Date(),
        metadata: [String: String] = [:],
        queueOwnershipPolicy: AutomaticQueueOwnershipPolicy = .playlistContinuation,
        recommendationPolicy: String? = nil,
        schemaVersion: Int = PlaybackOriginSnapshot.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.selectedTrackID = selectedTrackID
        self.originID = originID
        self.query = query
        self.artistID = artistID
        self.albumID = albumID
        self.playlistID = playlistID
        self.sessionID = sessionID
        self.isUserInitiated = isUserInitiated
        self.timestamp = timestamp
        self.metadata = metadata
        self.queueOwnershipPolicy = queueOwnershipPolicy
        self.recommendationPolicy = recommendationPolicy
    }

    public static func trackMetadata(for track: Song) -> [String: String] {
        var metadata = [
            "selectedTrackTitle": track.title,
            "selectedTrackArtist": track.artist,
        ]
        if let album = track.albumName?.nonEmpty { metadata["selectedTrackAlbum"] = album }
        if let genre = track.genre?.nonEmpty { metadata["selectedTrackGenre"] = genre }
        if let duration = track.durationText?.nonEmpty { metadata["selectedTrackDuration"] = duration }
        if let explicit = track.isExplicit { metadata["selectedTrackExplicit"] = explicit ? "1" : "0" }
        return metadata
    }

    public static func search(
        selectedTrack: Song,
        query: String?,
        sessionID: UUID = UUID(),
        timestamp: Date = Date()
    ) -> PlaybackOriginSnapshot {
        PlaybackOriginSnapshot(
            kind: .search,
            selectedTrackID: selectedTrack.videoId,
            originID: selectedTrack.videoId,
            query: query?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
            artistID: selectedTrack.artistId,
            albumID: selectedTrack.albumId,
            sessionID: sessionID,
            isUserInitiated: true,
            timestamp: timestamp,
            metadata: trackMetadata(for: selectedTrack),
            queueOwnershipPolicy: .anchoredContextual,
            recommendationPolicy: "search"
        )
    }

    public static func siriSearch(
        selectedTrack: Song,
        query: String?,
        sessionID: UUID = UUID(),
        timestamp: Date = Date()
    ) -> PlaybackOriginSnapshot {
        PlaybackOriginSnapshot(
            kind: .siri,
            selectedTrackID: selectedTrack.videoId,
            originID: selectedTrack.videoId,
            query: query?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
            artistID: selectedTrack.artistId,
            albumID: selectedTrack.albumId,
            sessionID: sessionID,
            isUserInitiated: true,
            timestamp: timestamp,
            metadata: trackMetadata(for: selectedTrack),
            queueOwnershipPolicy: .anchoredContextual,
            recommendationPolicy: "search"
        )
    }

    public var isAnchoredSearchSession: Bool {
        (kind == .search || kind == .siri)
            && queueOwnershipPolicy == .anchoredContextual
            && recommendationPolicy == "search"
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, kind, selectedTrackID, originID, query, artistID, albumID, playlistID
        case sessionID, isUserInitiated, timestamp, metadata, queueOwnershipPolicy, recommendationPolicy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        guard version <= Self.currentSchemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription: "Unsupported playback-origin schema version \(version)"
            )
        }
        schemaVersion = version
        kind = try container.decodeIfPresent(PlaybackOriginKind.self, forKey: .kind) ?? .unknown
        selectedTrackID = try container.decodeIfPresent(String.self, forKey: .selectedTrackID)
        originID = try container.decodeIfPresent(String.self, forKey: .originID)
        query = try container.decodeIfPresent(String.self, forKey: .query)
        artistID = try container.decodeIfPresent(String.self, forKey: .artistID)
        albumID = try container.decodeIfPresent(String.self, forKey: .albumID)
        playlistID = try container.decodeIfPresent(String.self, forKey: .playlistID)
        sessionID = try container.decodeIfPresent(UUID.self, forKey: .sessionID) ?? UUID()
        isUserInitiated = try container.decodeIfPresent(Bool.self, forKey: .isUserInitiated) ?? true
        timestamp = try container.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date(timeIntervalSince1970: 0)
        metadata = try container.decodeIfPresent([String: String].self, forKey: .metadata) ?? [:]
        queueOwnershipPolicy = try container.decodeIfPresent(AutomaticQueueOwnershipPolicy.self, forKey: .queueOwnershipPolicy) ?? .playlistContinuation
        recommendationPolicy = try container.decodeIfPresent(String.self, forKey: .recommendationPolicy)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
