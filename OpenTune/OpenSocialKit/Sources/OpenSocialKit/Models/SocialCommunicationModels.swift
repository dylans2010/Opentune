import Foundation

/// Member metadata inside a direct or group conversation.
public struct ConversationMember: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Role: String, Codable, Sendable, Hashable {
        case owner
        case admin
        case member
    }

    public var id: String { userId }
    public var userId: String
    public var role: Role
    public var joinedAt: Date
    public var lastReadMessageId: String?
    public var lastReadAt: Date?
    public var isMuted: Bool
    public var schemaVersion: Int

    public init(
        userId: String,
        role: Role = .member,
        joinedAt: Date = Date(),
        lastReadMessageId: String? = nil,
        lastReadAt: Date? = nil,
        isMuted: Bool = false,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.role = role
        self.joinedAt = joinedAt
        self.lastReadMessageId = lastReadMessageId
        self.lastReadAt = lastReadAt
        self.isMuted = isMuted
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.role = try c.decodeIfPresent(Role.self, forKey: .role) ?? .member
        self.joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt) ?? Date()
        self.lastReadMessageId = try c.decodeIfPresent(String.self, forKey: .lastReadMessageId)
        self.lastReadAt = try c.decodeIfPresent(Date.self, forKey: .lastReadAt)
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Direct or group messaging thread.
public struct Conversation: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Kind: String, Codable, Sendable, Hashable {
        case direct
        case group
        case room
    }

    public var id: String
    public var kind: Kind
    public var title: String?
    public var avatarURL: URL?
    public var memberIds: [String]
    public var members: [ConversationMember]
    public var lastMessagePreview: String?
    public var lastMessageAt: Date?
    public var lastMessageSenderId: String?
    public var unreadCount: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        id: String,
        kind: Kind = .direct,
        title: String? = nil,
        avatarURL: URL? = nil,
        memberIds: [String] = [],
        members: [ConversationMember] = [],
        lastMessagePreview: String? = nil,
        lastMessageAt: Date? = nil,
        lastMessageSenderId: String? = nil,
        unreadCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.avatarURL = avatarURL
        self.memberIds = memberIds
        self.members = members
        self.lastMessagePreview = lastMessagePreview
        self.lastMessageAt = lastMessageAt
        self.lastMessageSenderId = lastMessageSenderId
        self.unreadCount = unreadCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .direct
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        self.avatarURL = try c.decodeIfPresent(URL.self, forKey: .avatarURL)
        self.memberIds = try c.decodeIfPresent([String].self, forKey: .memberIds) ?? []
        self.members = try c.decodeIfPresent([ConversationMember].self, forKey: .members) ?? []
        self.lastMessagePreview = try c.decodeIfPresent(String.self, forKey: .lastMessagePreview)
        self.lastMessageAt = try c.decodeIfPresent(Date.self, forKey: .lastMessageAt)
        self.lastMessageSenderId = try c.decodeIfPresent(String.self, forKey: .lastMessageSenderId)
        self.unreadCount = try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Content classification for a chat message.
public enum MessageType: String, Codable, Sendable, Hashable {
    case text
    case trackShare
    case playlistShare
    case sessionInvite
    case blendInvite
    case system
}

/// Typed rich attachment carried on a `SocialMessage`.
public struct MessageAttachment: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var track: SocialTrackRef?
    public var playlistId: String?
    public var playlistTitle: String?
    public var invitationId: String?
    public var deepLinkURL: URL?
    public var schemaVersion: Int

    public init(
        track: SocialTrackRef? = nil,
        playlistId: String? = nil,
        playlistTitle: String? = nil,
        invitationId: String? = nil,
        deepLinkURL: URL? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.track = track
        self.playlistId = playlistId
        self.playlistTitle = playlistTitle
        self.invitationId = invitationId
        self.deepLinkURL = deepLinkURL
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.track = try c.decodeIfPresent(SocialTrackRef.self, forKey: .track)
        self.playlistId = try c.decodeIfPresent(String.self, forKey: .playlistId)
        self.playlistTitle = try c.decodeIfPresent(String.self, forKey: .playlistTitle)
        self.invitationId = try c.decodeIfPresent(String.self, forKey: .invitationId)
        self.deepLinkURL = try c.decodeIfPresent(URL.self, forKey: .deepLinkURL)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Individual message inside a `Conversation`.
public struct SocialMessage: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum DeliveryState: String, Codable, Sendable, Hashable {
        case pending
        case sent
        case failed
    }

    public var id: String
    public var conversationId: String
    public var senderId: String
    public var type: MessageType
    public var text: String?
    public var attachment: MessageAttachment?
    public var replyToMessageId: String?
    public var reactions: [String: [String]]
    public var createdAt: Date
    public var editedAt: Date?
    public var deletedAt: Date?
    public var deliveryState: DeliveryState
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        conversationId: String,
        senderId: String,
        type: MessageType = .text,
        text: String? = nil,
        attachment: MessageAttachment? = nil,
        replyToMessageId: String? = nil,
        reactions: [String: [String]] = [:],
        createdAt: Date = Date(),
        editedAt: Date? = nil,
        deletedAt: Date? = nil,
        deliveryState: DeliveryState = .sent,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.conversationId = conversationId
        self.senderId = senderId
        self.type = type
        self.text = text
        self.attachment = attachment
        self.replyToMessageId = replyToMessageId
        self.reactions = reactions
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.deletedAt = deletedAt
        self.deliveryState = deliveryState
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.conversationId = try c.decode(String.self, forKey: .conversationId)
        self.senderId = try c.decode(String.self, forKey: .senderId)
        self.type = try c.decodeIfPresent(MessageType.self, forKey: .type) ?? .text
        self.text = try c.decodeIfPresent(String.self, forKey: .text)
        self.attachment = try c.decodeIfPresent(MessageAttachment.self, forKey: .attachment)
        self.replyToMessageId = try c.decodeIfPresent(String.self, forKey: .replyToMessageId)
        self.reactions = try c.decodeIfPresent([String: [String]].self, forKey: .reactions) ?? [:]
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.editedAt = try c.decodeIfPresent(Date.self, forKey: .editedAt)
        self.deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        self.deliveryState = try c.decodeIfPresent(DeliveryState.self, forKey: .deliveryState) ?? .sent
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Kind of social invitation.
public enum InvitationKind: String, Codable, Sendable, Hashable {
    case listeningSession
    case collaborativePlaylist
    case musicRoom
    case blend
    case groupDiscovery
}

/// Lifecycle state of an invitation.
public enum InvitationStatus: String, Codable, Sendable, Hashable {
    case pending
    case accepted
    case declined
    case expired
    case revoked
}

/// Invitation to join a listening session, playlist, room, blend, or discovery session.
public struct SocialInvitation: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var kind: InvitationKind
    public var targetId: String
    public var targetTitle: String
    public var inviterUserId: String
    public var inviteeUserId: String?
    public var token: String?
    public var status: InvitationStatus
    public var createdAt: Date
    public var expiresAt: Date?
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        kind: InvitationKind,
        targetId: String,
        targetTitle: String,
        inviterUserId: String,
        inviteeUserId: String? = nil,
        token: String? = nil,
        status: InvitationStatus = .pending,
        createdAt: Date = Date(),
        expiresAt: Date? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.kind = kind
        self.targetId = targetId
        self.targetTitle = targetTitle
        self.inviterUserId = inviterUserId
        self.inviteeUserId = inviteeUserId
        self.token = token
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.kind = try c.decodeIfPresent(InvitationKind.self, forKey: .kind) ?? .listeningSession
        self.targetId = try c.decode(String.self, forKey: .targetId)
        self.targetTitle = try c.decodeIfPresent(String.self, forKey: .targetTitle) ?? ""
        self.inviterUserId = try c.decode(String.self, forKey: .inviterUserId)
        self.inviteeUserId = try c.decodeIfPresent(String.self, forKey: .inviteeUserId)
        self.token = try c.decodeIfPresent(String.self, forKey: .token)
        self.status = try c.decodeIfPresent(InvitationStatus.self, forKey: .status) ?? .pending
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// In-app social notification item.
public struct SocialNotificationItem: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum Category: String, Codable, Sendable, Hashable {
        case friendRequest
        case friendAccepted
        case message
        case invitation
        case playlistUpdated
        case blendReady
        case system
    }

    public var id: String
    public var recipientUserId: String
    public var actorUserId: String?
    public var category: Category
    public var title: String
    public var body: String
    public var targetId: String?
    public var isRead: Bool
    public var createdAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        recipientUserId: String,
        actorUserId: String? = nil,
        category: Category,
        title: String,
        body: String,
        targetId: String? = nil,
        isRead: Bool = false,
        createdAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.recipientUserId = recipientUserId
        self.actorUserId = actorUserId
        self.category = category
        self.title = title
        self.body = body
        self.targetId = targetId
        self.isRead = isRead
        self.createdAt = createdAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.recipientUserId = try c.decode(String.self, forKey: .recipientUserId)
        self.actorUserId = try c.decodeIfPresent(String.self, forKey: .actorUserId)
        self.category = try c.decodeIfPresent(Category.self, forKey: .category) ?? .system
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        self.targetId = try c.decodeIfPresent(String.self, forKey: .targetId)
        self.isRead = try c.decodeIfPresent(Bool.self, forKey: .isRead) ?? false
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
