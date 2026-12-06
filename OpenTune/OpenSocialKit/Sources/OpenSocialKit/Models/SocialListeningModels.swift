import Foundation

/// Role of a participant in a live shared listening session.
public enum SessionRole: String, Codable, Sendable, Hashable {
    case host
    case coHost
    case contributor
    case listener
}

/// Governs how playback controls behave across participants.
public enum SessionPlaybackMode: String, Codable, Sendable, Hashable {
    case hostControlled
    case collaborative
    case democratic
}

/// Authoritative synchronized playback state anchored to server time.
public struct AuthoritativePlaybackState: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var currentEntryId: String?
    public var currentTrack: SocialTrackRef?
    public var isPlaying: Bool
    public var positionSeconds: Double
    public var playbackRate: Double
    public var serverTimestampMs: Int64
    public var sequenceNumber: Int64
    public var updatedByUserId: String
    public var schemaVersion: Int

    public init(
        currentEntryId: String? = nil,
        currentTrack: SocialTrackRef? = nil,
        isPlaying: Bool = false,
        positionSeconds: Double = 0,
        playbackRate: Double = 1.0,
        serverTimestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        sequenceNumber: Int64 = 0,
        updatedByUserId: String = "",
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.currentEntryId = currentEntryId
        self.currentTrack = currentTrack
        self.isPlaying = isPlaying
        self.positionSeconds = positionSeconds
        self.playbackRate = playbackRate
        self.serverTimestampMs = serverTimestampMs
        self.sequenceNumber = sequenceNumber
        self.updatedByUserId = updatedByUserId
        self.schemaVersion = schemaVersion
    }

    /// Projects the expected playback position at a given estimated server timestamp.
    public func projectedPositionSeconds(atServerTimeMs nowMs: Int64) -> Double {
        guard isPlaying else { return max(0, positionSeconds) }
        let elapsedSeconds = max(0, Double(nowMs - serverTimestampMs) / 1000.0)
        return max(0, positionSeconds + elapsedSeconds * playbackRate)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.currentEntryId = try c.decodeIfPresent(String.self, forKey: .currentEntryId)
        self.currentTrack = try c.decodeIfPresent(SocialTrackRef.self, forKey: .currentTrack)
        self.isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        self.positionSeconds = try c.decodeIfPresent(Double.self, forKey: .positionSeconds) ?? 0
        self.playbackRate = try c.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1.0
        self.serverTimestampMs = try c.decodeIfPresent(Int64.self, forKey: .serverTimestampMs) ?? 0
        self.sequenceNumber = try c.decodeIfPresent(Int64.self, forKey: .sequenceNumber) ?? 0
        self.updatedByUserId = try c.decodeIfPresent(String.self, forKey: .updatedByUserId) ?? ""
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// A participant inside a live listening session.
public struct SessionParticipant: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { userId }
    public var userId: String
    public var displayName: String
    public var avatarURL: URL?
    public var role: SessionRole
    public var isConnected: Bool
    public var joinedAt: Date
    public var lastHeartbeatMs: Int64
    public var schemaVersion: Int

    public init(
        userId: String,
        displayName: String,
        avatarURL: URL? = nil,
        role: SessionRole = .listener,
        isConnected: Bool = true,
        joinedAt: Date = Date(),
        lastHeartbeatMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.role = role
        self.isConnected = isConnected
        self.joinedAt = joinedAt
        self.lastHeartbeatMs = lastHeartbeatMs
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.avatarURL = try c.decodeIfPresent(URL.self, forKey: .avatarURL)
        self.role = try c.decodeIfPresent(SessionRole.self, forKey: .role) ?? .listener
        self.isConnected = try c.decodeIfPresent(Bool.self, forKey: .isConnected) ?? false
        self.joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt) ?? Date()
        self.lastHeartbeatMs = try c.decodeIfPresent(Int64.self, forKey: .lastHeartbeatMs) ?? 0
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Queue entry in a shared listening session, ordered via fractional index.
public struct SharedQueueEntry: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var track: SocialTrackRef
    public var addedByUserId: String
    public var orderKey: String
    public var addedAt: Date
    public var upvoterIds: [String]
    public var isPlayed: Bool
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        track: SocialTrackRef,
        addedByUserId: String,
        orderKey: String,
        addedAt: Date = Date(),
        upvoterIds: [String] = [],
        isPlayed: Bool = false,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.track = track
        self.addedByUserId = addedByUserId
        self.orderKey = orderKey
        self.addedAt = addedAt
        self.upvoterIds = upvoterIds
        self.isPlayed = isPlayed
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.track = try c.decode(SocialTrackRef.self, forKey: .track)
        self.addedByUserId = try c.decodeIfPresent(String.self, forKey: .addedByUserId) ?? ""
        self.orderKey = try c.decodeIfPresent(String.self, forKey: .orderKey) ?? "a0"
        self.addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        self.upvoterIds = try c.decodeIfPresent([String].self, forKey: .upvoterIds) ?? []
        self.isPlayed = try c.decodeIfPresent(Bool.self, forKey: .isPlayed) ?? false
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Ephemeral emoji/pulse reaction emitted during a listening session.
public struct SessionReaction: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var userId: String
    public var emoji: String
    public var trackId: String?
    public var createdAtMs: Int64
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        userId: String,
        emoji: String,
        trackId: String? = nil,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.userId = userId
        self.emoji = emoji
        self.trackId = trackId
        self.createdAtMs = createdAtMs
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.emoji = try c.decodeIfPresent(String.self, forKey: .emoji) ?? ""
        self.trackId = try c.decodeIfPresent(String.self, forKey: .trackId)
        self.createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Historical record of a track played during a session.
public struct SessionHistoryEntry: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var track: SocialTrackRef
    public var addedByUserId: String
    public var playedAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        track: SocialTrackRef,
        addedByUserId: String,
        playedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.track = track
        self.addedByUserId = addedByUserId
        self.playedAt = playedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.track = try c.decode(SocialTrackRef.self, forKey: .track)
        self.addedByUserId = try c.decodeIfPresent(String.self, forKey: .addedByUserId) ?? ""
        self.playedAt = try c.decodeIfPresent(Date.self, forKey: .playedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Root metadata for a live shared listening session.
public struct SharedPlaylistSession: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var title: String
    public var hostUserId: String
    public var joinCode: String
    public var playbackMode: SessionPlaybackMode
    public var isActive: Bool
    public var playbackState: AuthoritativePlaybackState
    public var participants: [SessionParticipant]
    public var queue: [SharedQueueEntry]
    public var createdAt: Date
    public var expiresAt: Date?
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        hostUserId: String,
        joinCode: String,
        playbackMode: SessionPlaybackMode = .collaborative,
        isActive: Bool = true,
        playbackState: AuthoritativePlaybackState = AuthoritativePlaybackState(),
        participants: [SessionParticipant] = [],
        queue: [SharedQueueEntry] = [],
        createdAt: Date = Date(),
        expiresAt: Date? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.title = title
        self.hostUserId = hostUserId
        self.joinCode = joinCode
        self.playbackMode = playbackMode
        self.isActive = isActive
        self.playbackState = playbackState
        self.participants = participants
        self.queue = queue
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.hostUserId = try c.decode(String.self, forKey: .hostUserId)
        self.joinCode = try c.decodeIfPresent(String.self, forKey: .joinCode) ?? ""
        self.playbackMode = try c.decodeIfPresent(SessionPlaybackMode.self, forKey: .playbackMode) ?? .collaborative
        self.isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        self.playbackState = try c.decodeIfPresent(AuthoritativePlaybackState.self, forKey: .playbackState) ?? AuthoritativePlaybackState()
        self.participants = try c.decodeIfPresent([SessionParticipant].self, forKey: .participants) ?? []
        self.queue = try c.decodeIfPresent([SharedQueueEntry].self, forKey: .queue) ?? []
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
