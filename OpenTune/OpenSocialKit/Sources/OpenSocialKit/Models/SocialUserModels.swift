import Foundation

/// Controls who can view a user's profile attributes, presence, or social activity.
public enum VisibilityScope: String, Codable, Sendable, Hashable, CaseIterable {
    case everyone
    case friendsOnly
    case nobody
}

/// User-configurable privacy preferences synced with their social profile.
public struct SocialPrivacySettings: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var profileVisibility: VisibilityScope
    public var listeningActivityVisibility: VisibilityScope
    public var presenceVisibility: VisibilityScope
    public var allowFriendRequestsFrom: VisibilityScope
    public var allowDirectMessagesFrom: VisibilityScope
    public var allowSessionInvitesFrom: VisibilityScope
    public var allowTasteBlending: Bool
    public var allowNearbyDiscovery: Bool
    public var schemaVersion: Int

    public init(
        profileVisibility: VisibilityScope = .friendsOnly,
        listeningActivityVisibility: VisibilityScope = .friendsOnly,
        presenceVisibility: VisibilityScope = .friendsOnly,
        allowFriendRequestsFrom: VisibilityScope = .everyone,
        allowDirectMessagesFrom: VisibilityScope = .friendsOnly,
        allowSessionInvitesFrom: VisibilityScope = .friendsOnly,
        allowTasteBlending: Bool = true,
        allowNearbyDiscovery: Bool = false,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.profileVisibility = profileVisibility
        self.listeningActivityVisibility = listeningActivityVisibility
        self.presenceVisibility = presenceVisibility
        self.allowFriendRequestsFrom = allowFriendRequestsFrom
        self.allowDirectMessagesFrom = allowDirectMessagesFrom
        self.allowSessionInvitesFrom = allowSessionInvitesFrom
        self.allowTasteBlending = allowTasteBlending
        self.allowNearbyDiscovery = allowNearbyDiscovery
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.profileVisibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .profileVisibility) ?? .friendsOnly
        self.listeningActivityVisibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .listeningActivityVisibility) ?? .friendsOnly
        self.presenceVisibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .presenceVisibility) ?? .friendsOnly
        self.allowFriendRequestsFrom = try c.decodeIfPresent(VisibilityScope.self, forKey: .allowFriendRequestsFrom) ?? .everyone
        self.allowDirectMessagesFrom = try c.decodeIfPresent(VisibilityScope.self, forKey: .allowDirectMessagesFrom) ?? .friendsOnly
        self.allowSessionInvitesFrom = try c.decodeIfPresent(VisibilityScope.self, forKey: .allowSessionInvitesFrom) ?? .friendsOnly
        self.allowTasteBlending = try c.decodeIfPresent(Bool.self, forKey: .allowTasteBlending) ?? true
        self.allowNearbyDiscovery = try c.decodeIfPresent(Bool.self, forKey: .allowNearbyDiscovery) ?? false
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Public/shared user profile stored in Firestore.
public struct SocialUserProfile: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var username: String
    public var displayName: String
    public var bio: String?
    public var avatarURL: URL?
    public var favoriteGenres: [String]
    public var isAnonymous: Bool
    public var privacy: SocialPrivacySettings
    public var createdAt: Date
    public var updatedAt: Date
    public var schemaVersion: Int

    /// Top-level visibility fields the security rules store on `users/{uid}`.
    private enum VisibilityKeys: String, CodingKey {
        case profileVisibility
        case listeningVisibility
        case messagingPreference
        case friendshipPreference
    }

    public init(
        id: String,
        username: String,
        displayName: String,
        bio: String? = nil,
        avatarURL: URL? = nil,
        favoriteGenres: [String] = [],
        isAnonymous: Bool = false,
        privacy: SocialPrivacySettings = SocialPrivacySettings(),
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.bio = bio
        self.avatarURL = avatarURL
        self.favoriteGenres = favoriteGenres
        self.isAnonymous = isAnonymous
        self.privacy = privacy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.bio = try c.decodeIfPresent(String.self, forKey: .bio)
        self.avatarURL = try c.decodeIfPresent(URL.self, forKey: .avatarURL)
        self.favoriteGenres = try c.decodeIfPresent([String].self, forKey: .favoriteGenres) ?? []
        self.isAnonymous = try c.decodeIfPresent(Bool.self, forKey: .isAnonymous) ?? false
        var privacy = try c.decodeIfPresent(SocialPrivacySettings.self, forKey: .privacy) ?? SocialPrivacySettings()
        // Stored profiles keep visibility as top-level rule-shaped fields; mirror them back into
        // the privacy struct so reads reflect what the security rules actually expose.
        if let visibility = try? decoder.container(keyedBy: VisibilityKeys.self) {
            if let scope = try? visibility.decodeIfPresent(VisibilityScope.self, forKey: .profileVisibility) {
                privacy.profileVisibility = scope
            }
            if let scope = try? visibility.decodeIfPresent(VisibilityScope.self, forKey: .listeningVisibility) {
                privacy.listeningActivityVisibility = scope
            }
            if let scope = try? visibility.decodeIfPresent(VisibilityScope.self, forKey: .messagingPreference) {
                privacy.allowDirectMessagesFrom = scope
            }
            if let scope = try? visibility.decodeIfPresent(VisibilityScope.self, forKey: .friendshipPreference) {
                privacy.allowFriendRequestsFrom = scope
            }
        }
        self.privacy = privacy
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Represents a bidirectional friendship between two users.
public struct Friendship: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var userId: String
    public var friendUserId: String
    public var createdAt: Date
    public var isFavorite: Bool
    public var nickname: String?
    public var schemaVersion: Int

    public init(
        id: String,
        userId: String,
        friendUserId: String,
        createdAt: Date = Date(),
        isFavorite: Bool = false,
        nickname: String? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.userId = userId
        self.friendUserId = friendUserId
        self.createdAt = createdAt
        self.isFavorite = isFavorite
        self.nickname = nickname
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.friendUserId = try c.decode(String.self, forKey: .friendUserId)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.nickname = try c.decodeIfPresent(String.self, forKey: .nickname)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Lifecycle state of a friend request.
public enum FriendRequestStatus: String, Codable, Sendable, Hashable {
    case pending
    case accepted
    case declined
    case cancelled
}

/// Represents a pending or resolved friend request between two users.
public struct FriendRequest: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var fromUserId: String
    public var toUserId: String
    public var message: String?
    public var status: FriendRequestStatus
    public var createdAt: Date
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        id: String,
        fromUserId: String,
        toUserId: String,
        message: String? = nil,
        status: FriendRequestStatus = .pending,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.fromUserId = fromUserId
        self.toUserId = toUserId
        self.message = message
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.fromUserId = try c.decode(String.self, forKey: .fromUserId)
        self.toUserId = try c.decode(String.self, forKey: .toUserId)
        self.message = try c.decodeIfPresent(String.self, forKey: .message)
        self.status = try c.decodeIfPresent(FriendRequestStatus.self, forKey: .status) ?? .pending
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Snapshot of what a user is currently listening to.
public struct ListeningStatusSnapshot: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var track: SocialTrackRef?
    public var isPlaying: Bool
    public var positionSeconds: Double
    public var updatedAtMs: Int64
    public var activeSessionId: String?
    public var schemaVersion: Int

    public init(
        track: SocialTrackRef? = nil,
        isPlaying: Bool = false,
        positionSeconds: Double = 0,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        activeSessionId: String? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.track = track
        self.isPlaying = isPlaying
        self.positionSeconds = positionSeconds
        self.updatedAtMs = updatedAtMs
        self.activeSessionId = activeSessionId
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.track = try c.decodeIfPresent(SocialTrackRef.self, forKey: .track)
        self.isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        self.positionSeconds = try c.decodeIfPresent(Double.self, forKey: .positionSeconds) ?? 0
        self.updatedAtMs = try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0
        self.activeSessionId = try c.decodeIfPresent(String.self, forKey: .activeSessionId)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Real-time presence record backed by RTDB.
public struct UserPresence: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum OnlineState: String, Codable, Sendable, Hashable {
        case online
        case away
        case offline
    }

    public var id: String { userId }
    public var userId: String
    public var state: OnlineState
    public var lastSeenAtMs: Int64
    public var listeningStatus: ListeningStatusSnapshot?
    public var schemaVersion: Int

    public init(
        userId: String,
        state: OnlineState = .offline,
        lastSeenAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        listeningStatus: ListeningStatusSnapshot? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.userId = userId
        self.state = state
        self.lastSeenAtMs = lastSeenAtMs
        self.listeningStatus = listeningStatus
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.state = try c.decodeIfPresent(OnlineState.self, forKey: .state) ?? .offline
        self.lastSeenAtMs = try c.decodeIfPresent(Int64.self, forKey: .lastSeenAtMs) ?? 0
        self.listeningStatus = try c.decodeIfPresent(ListeningStatusSnapshot.self, forKey: .listeningStatus)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Record indicating that the current user has blocked another user.
public struct BlockedUserRecord: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { blockedUserId }
    public var blockedUserId: String
    public var blockedAt: Date
    public var reason: String?
    public var schemaVersion: Int

    public init(
        blockedUserId: String,
        blockedAt: Date = Date(),
        reason: String? = nil,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.blockedUserId = blockedUserId
        self.blockedAt = blockedAt
        self.reason = reason
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.blockedUserId = try c.decode(String.self, forKey: .blockedUserId)
        self.blockedAt = try c.decodeIfPresent(Date.self, forKey: .blockedAt) ?? Date()
        self.reason = try c.decodeIfPresent(String.self, forKey: .reason)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// User-submitted moderation report for abuse, harassment, or spam.
public struct ModerationReport: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public enum TargetType: String, Codable, Sendable, Hashable {
        case user
        case message
        case playlist
        case room
        case session
    }

    public enum Reason: String, Codable, Sendable, Hashable, CaseIterable {
        case spam
        case harassment
        case inappropriateContent
        case impersonation
        case other
    }

    public var id: String
    public var reporterUserId: String
    public var targetType: TargetType
    public var targetId: String
    public var reason: Reason
    public var details: String?
    public var createdAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        reporterUserId: String,
        targetType: TargetType,
        targetId: String,
        reason: Reason,
        details: String? = nil,
        createdAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.reporterUserId = reporterUserId
        self.targetType = targetType
        self.targetId = targetId
        self.reason = reason
        self.details = details
        self.createdAt = createdAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.reporterUserId = try c.decode(String.self, forKey: .reporterUserId)
        self.targetType = try c.decodeIfPresent(TargetType.self, forKey: .targetType) ?? .user
        self.targetId = try c.decode(String.self, forKey: .targetId)
        self.reason = try c.decodeIfPresent(Reason.self, forKey: .reason) ?? .other
        self.details = try c.decodeIfPresent(String.self, forKey: .details)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
