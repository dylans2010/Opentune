import Foundation

/// Discoverability setting for nearby peer-to-peer MusicDrop transfers.
public enum MusicDropDiscoverability: String, Codable, Sendable, Hashable, CaseIterable {
    case off
    case friendsOnly
    case everyoneNearby
}

/// Nearby device/user discovered over MultipeerConnectivity / Bonjour.
public struct NearbyPeer: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var displayName: String
    public var userId: String?
    public var username: String?
    public var lastSeenAt: Date
    public var schemaVersion: Int

    public init(
        id: String,
        displayName: String,
        userId: String? = nil,
        username: String? = nil,
        lastSeenAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.displayName = displayName
        self.userId = userId
        self.username = username
        self.lastSeenAt = lastSeenAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.userId = try c.decodeIfPresent(String.self, forKey: .userId)
        self.username = try c.decodeIfPresent(String.self, forKey: .username)
        self.lastSeenAt = try c.decodeIfPresent(Date.self, forKey: .lastSeenAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Payload exchanged in a nearby MusicDrop transfer.
public struct MusicDropPayload: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public enum Kind: String, Codable, Sendable, Hashable {
        case track
        case playlist
        case sessionInvite
    }

    public var kind: Kind
    public var senderDisplayName: String
    public var senderUserId: String?
    public var track: SocialTrackRef?
    public var tracks: [SocialTrackRef]
    public var playlistTitle: String?
    public var sessionId: String?
    public var sessionJoinCode: String?
    public var note: String?
    public var schemaVersion: Int

    public init(
        kind: Kind,
        senderDisplayName: String,
        senderUserId: String? = nil,
        track: SocialTrackRef? = nil,
        tracks: [SocialTrackRef] = [],
        playlistTitle: String? = nil,
        sessionId: String? = nil,
        sessionJoinCode: String? = nil,
        note: String? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.kind = kind
        self.senderDisplayName = senderDisplayName
        self.senderUserId = senderUserId
        self.track = track
        self.tracks = tracks
        self.playlistTitle = playlistTitle
        self.sessionId = sessionId
        self.sessionJoinCode = sessionJoinCode
        self.note = note
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .track
        self.senderDisplayName = try c.decodeIfPresent(String.self, forKey: .senderDisplayName) ?? ""
        self.senderUserId = try c.decodeIfPresent(String.self, forKey: .senderUserId)
        self.track = try c.decodeIfPresent(SocialTrackRef.self, forKey: .track)
        self.tracks = try c.decodeIfPresent([SocialTrackRef].self, forKey: .tracks) ?? []
        self.playlistTitle = try c.decodeIfPresent(String.self, forKey: .playlistTitle)
        self.sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
        self.sessionJoinCode = try c.decodeIfPresent(String.self, forKey: .sessionJoinCode)
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Active or completed MusicDrop transfer state.
public struct MusicDropTransfer: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Direction: String, Codable, Sendable, Hashable {
        case outgoing
        case incoming
    }

    public enum State: String, Codable, Sendable, Hashable {
        case awaitingAcceptance
        case transferring
        case completed
        case declined
        case failed
    }

    public var id: String
    public var peer: NearbyPeer
    public var direction: Direction
    public var payload: MusicDropPayload
    public var state: State
    public var progress: Double
    public var createdAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        peer: NearbyPeer,
        direction: Direction,
        payload: MusicDropPayload,
        state: State = .awaitingAcceptance,
        progress: Double = 0,
        createdAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.peer = peer
        self.direction = direction
        self.payload = payload
        self.state = state
        self.progress = progress
        self.createdAt = createdAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.peer = try c.decode(NearbyPeer.self, forKey: .peer)
        self.direction = try c.decodeIfPresent(Direction.self, forKey: .direction) ?? .incoming
        self.payload = try c.decode(MusicDropPayload.self, forKey: .payload)
        self.state = try c.decodeIfPresent(State.self, forKey: .state) ?? .awaitingAcceptance
        self.progress = try c.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Lightweight SharePlay / GroupActivities session state mirror.
public struct SharePlaySessionState: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public enum Status: String, Codable, Sendable, Hashable {
        case inactive
        case waiting
        case joined
        case invalidated
    }

    public var status: Status
    public var activityId: String?
    public var linkedSocialSessionId: String?
    public var participantCount: Int
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        status: Status = .inactive,
        activityId: String? = nil,
        linkedSocialSessionId: String? = nil,
        participantCount: Int = 0,
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.status = status
        self.activityId = activityId
        self.linkedSocialSessionId = linkedSocialSessionId
        self.participantCount = participantCount
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .inactive
        self.activityId = try c.decodeIfPresent(String.self, forKey: .activityId)
        self.linkedSocialSessionId = try c.decodeIfPresent(String.self, forKey: .linkedSocialSessionId)
        self.participantCount = try c.decodeIfPresent(Int.self, forKey: .participantCount) ?? 0
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
