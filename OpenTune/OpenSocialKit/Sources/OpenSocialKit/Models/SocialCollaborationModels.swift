import Foundation

/// Role of a collaborator on a collaborative playlist.
public enum CollaboratorRole: String, Codable, Sendable, Hashable {
    case owner
    case editor
    case viewer
}

/// Collaborator membership record on a playlist.
public struct CollaboratorRecord: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { userId }
    public var userId: String
    public var role: CollaboratorRole
    public var addedByUserId: String
    public var joinedAt: Date
    public var schemaVersion: Int

    public init(
        userId: String,
        role: CollaboratorRole = .editor,
        addedByUserId: String,
        joinedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.role = role
        self.addedByUserId = addedByUserId
        self.joinedAt = joinedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.role = try c.decodeIfPresent(CollaboratorRole.self, forKey: .role) ?? .viewer
        self.addedByUserId = try c.decodeIfPresent(String.self, forKey: .addedByUserId) ?? ""
        self.joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Track entry in a collaborative playlist using fractional indexing for conflict-free reordering.
public struct CollaborativeTrackEntry: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var track: SocialTrackRef
    public var orderKey: String
    public var addedByUserId: String
    public var addedAt: Date
    public var note: String?
    public var isRemoved: Bool
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        track: SocialTrackRef,
        orderKey: String,
        addedByUserId: String,
        addedAt: Date = Date(),
        note: String? = nil,
        isRemoved: Bool = false,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.track = track
        self.orderKey = orderKey
        self.addedByUserId = addedByUserId
        self.addedAt = addedAt
        self.note = note
        self.isRemoved = isRemoved
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.track = try c.decode(SocialTrackRef.self, forKey: .track)
        self.orderKey = try c.decodeIfPresent(String.self, forKey: .orderKey) ?? "a0"
        self.addedByUserId = try c.decodeIfPresent(String.self, forKey: .addedByUserId) ?? ""
        self.addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.isRemoved = try c.decodeIfPresent(Bool.self, forKey: .isRemoved) ?? false
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Collaborative playlist document.
public struct CollaborativePlaylist: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var title: String
    public var description: String?
    public var artworkURL: URL?
    public var ownerUserId: String
    public var visibility: VisibilityScope
    public var collaboratorIds: [String]
    public var collaborators: [CollaboratorRecord]
    public var trackCount: Int
    public var revisionNumber: Int64
    public var createdAt: Date
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        description: String? = nil,
        artworkURL: URL? = nil,
        ownerUserId: String,
        visibility: VisibilityScope = .friendsOnly,
        collaboratorIds: [String] = [],
        collaborators: [CollaboratorRecord] = [],
        trackCount: Int = 0,
        revisionNumber: Int64 = 1,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.artworkURL = artworkURL
        self.ownerUserId = ownerUserId
        self.visibility = visibility
        self.collaboratorIds = collaboratorIds
        self.collaborators = collaborators
        self.trackCount = trackCount
        self.revisionNumber = revisionNumber
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description)
        self.artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        self.ownerUserId = try c.decode(String.self, forKey: .ownerUserId)
        self.visibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .visibility) ?? .friendsOnly
        self.collaboratorIds = try c.decodeIfPresent([String].self, forKey: .collaboratorIds) ?? []
        self.collaborators = try c.decodeIfPresent([CollaboratorRecord].self, forKey: .collaborators) ?? []
        self.trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        self.revisionNumber = try c.decodeIfPresent(Int64.self, forKey: .revisionNumber) ?? 1
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Immutable audit entry recording a change to a collaborative playlist.
public struct PlaylistRevision: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Action: String, Codable, Sendable, Hashable {
        case created
        case addedTrack
        case removedTrack
        case reorderedTrack
        case updatedMetadata
        case addedCollaborator
        case removedCollaborator
    }

    public var id: String
    public var playlistId: String
    public var revisionNumber: Int64
    public var actorUserId: String
    public var action: Action
    public var summary: String
    public var createdAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        playlistId: String,
        revisionNumber: Int64,
        actorUserId: String,
        action: Action,
        summary: String,
        createdAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.playlistId = playlistId
        self.revisionNumber = revisionNumber
        self.actorUserId = actorUserId
        self.action = action
        self.summary = summary
        self.createdAt = createdAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.playlistId = try c.decode(String.self, forKey: .playlistId)
        self.revisionNumber = try c.decodeIfPresent(Int64.self, forKey: .revisionNumber) ?? 0
        self.actorUserId = try c.decodeIfPresent(String.self, forKey: .actorUserId) ?? ""
        self.action = try c.decodeIfPresent(Action.self, forKey: .action) ?? .updatedMetadata
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Offline-queued mutation waiting to be replayed against a collaborative playlist.
public struct PendingPlaylistOperation: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum OperationKind: String, Codable, Sendable, Hashable {
        case addTrack
        case removeTrack
        case reorderTrack
        case updateMetadata
    }

    public var id: String
    public var playlistId: String
    public var kind: OperationKind
    public var entryId: String?
    public var track: SocialTrackRef?
    public var newOrderKey: String?
    public var updatedTitle: String?
    public var updatedDescription: String?
    public var createdAt: Date
    public var retryCount: Int
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        playlistId: String,
        kind: OperationKind,
        entryId: String? = nil,
        track: SocialTrackRef? = nil,
        newOrderKey: String? = nil,
        updatedTitle: String? = nil,
        updatedDescription: String? = nil,
        createdAt: Date = Date(),
        retryCount: Int = 0,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.playlistId = playlistId
        self.kind = kind
        self.entryId = entryId
        self.track = track
        self.newOrderKey = newOrderKey
        self.updatedTitle = updatedTitle
        self.updatedDescription = updatedDescription
        self.createdAt = createdAt
        self.retryCount = retryCount
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.playlistId = try c.decode(String.self, forKey: .playlistId)
        self.kind = try c.decodeIfPresent(OperationKind.self, forKey: .kind) ?? .updateMetadata
        self.entryId = try c.decodeIfPresent(String.self, forKey: .entryId)
        self.track = try c.decodeIfPresent(SocialTrackRef.self, forKey: .track)
        self.newOrderKey = try c.decodeIfPresent(String.self, forKey: .newOrderKey)
        self.updatedTitle = try c.decodeIfPresent(String.self, forKey: .updatedTitle)
        self.updatedDescription = try c.decodeIfPresent(String.self, forKey: .updatedDescription)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.retryCount = try c.decodeIfPresent(Int.self, forKey: .retryCount) ?? 0
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Role inside a persistent music room.
public enum MusicRoomRole: String, Codable, Sendable, Hashable {
    case owner
    case moderator
    case member
}

/// Member record for a persistent music room.
public struct MusicRoomMember: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { userId }
    public var userId: String
    public var role: MusicRoomRole
    public var joinedAt: Date
    public var schemaVersion: Int

    public init(
        userId: String,
        role: MusicRoomRole = .member,
        joinedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.role = role
        self.joinedAt = joinedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.role = try c.decodeIfPresent(MusicRoomRole.self, forKey: .role) ?? .member
        self.joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Pinned highlight inside a music room (track, playlist, or announcement).
public struct PinnedRoomItem: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Kind: String, Codable, Sendable, Hashable {
        case track
        case playlist
        case announcement
    }

    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var track: SocialTrackRef?
    public var playlistId: String?
    public var pinnedByUserId: String
    public var pinnedAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        kind: Kind,
        title: String,
        subtitle: String? = nil,
        track: SocialTrackRef? = nil,
        playlistId: String? = nil,
        pinnedByUserId: String,
        pinnedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.track = track
        self.playlistId = playlistId
        self.pinnedByUserId = pinnedByUserId
        self.pinnedAt = pinnedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .announcement
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        self.track = try c.decodeIfPresent(SocialTrackRef.self, forKey: .track)
        self.playlistId = try c.decodeIfPresent(String.self, forKey: .playlistId)
        self.pinnedByUserId = try c.decodeIfPresent(String.self, forKey: .pinnedByUserId) ?? ""
        self.pinnedAt = try c.decodeIfPresent(Date.self, forKey: .pinnedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Persistent social music space combining chat, playlists, and live sessions.
public struct MusicRoom: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var name: String
    public var topic: String?
    public var artworkURL: URL?
    public var ownerUserId: String
    public var visibility: VisibilityScope
    public var memberIds: [String]
    public var members: [MusicRoomMember]
    public var conversationId: String?
    public var activeSessionId: String?
    public var linkedPlaylistIds: [String]
    public var pinnedItems: [PinnedRoomItem]
    public var createdAt: Date
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        name: String,
        topic: String? = nil,
        artworkURL: URL? = nil,
        ownerUserId: String,
        visibility: VisibilityScope = .friendsOnly,
        memberIds: [String] = [],
        members: [MusicRoomMember] = [],
        conversationId: String? = nil,
        activeSessionId: String? = nil,
        linkedPlaylistIds: [String] = [],
        pinnedItems: [PinnedRoomItem] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.name = name
        self.topic = topic
        self.artworkURL = artworkURL
        self.ownerUserId = ownerUserId
        self.visibility = visibility
        self.memberIds = memberIds
        self.members = members
        self.conversationId = conversationId
        self.activeSessionId = activeSessionId
        self.linkedPlaylistIds = linkedPlaylistIds
        self.pinnedItems = pinnedItems
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.topic = try c.decodeIfPresent(String.self, forKey: .topic)
        self.artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        self.ownerUserId = try c.decode(String.self, forKey: .ownerUserId)
        self.visibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .visibility) ?? .friendsOnly
        self.memberIds = try c.decodeIfPresent([String].self, forKey: .memberIds) ?? []
        self.members = try c.decodeIfPresent([MusicRoomMember].self, forKey: .members) ?? []
        self.conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId)
        self.activeSessionId = try c.decodeIfPresent(String.self, forKey: .activeSessionId)
        self.linkedPlaylistIds = try c.decodeIfPresent([String].self, forKey: .linkedPlaylistIds) ?? []
        self.pinnedItems = try c.decodeIfPresent([PinnedRoomItem].self, forKey: .pinnedItems) ?? []
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
