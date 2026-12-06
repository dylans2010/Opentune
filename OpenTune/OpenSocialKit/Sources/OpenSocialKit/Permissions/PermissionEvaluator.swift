import Foundation

// MARK: - Collaborative Playlist RBAC

/// Granular RBAC role for a collaborative playlist.
public enum CollaborativePlaylistRole: String, Codable, Sendable, Hashable, CaseIterable, Comparable {
    case viewer
    case contributor
    case editor
    case administrator
    case owner

    private var rank: Int {
        switch self {
        case .viewer: return 0
        case .contributor: return 1
        case .editor: return 2
        case .administrator: return 3
        case .owner: return 4
        }
    }

    public static func < (lhs: CollaborativePlaylistRole, rhs: CollaborativePlaylistRole) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Maps a Phase A `CollaboratorRole` into the granular RBAC hierarchy.
    public init(from role: CollaboratorRole) {
        switch role {
        case .owner: self = .owner
        case .editor: self = .editor
        case .viewer: self = .viewer
        }
    }
}

/// Actions evaluated against a collaborative playlist.
public enum CollaborativePlaylistAction: String, Sendable, Hashable, CaseIterable {
    case viewPlaylist
    case addTrack
    case removeOwnTrack
    case removeAnyTrack
    case reorderTracks
    case editMetadata
    case inviteCollaborator
    case removeCollaborator
    case changeCollaboratorRole
    case viewRevisions
    case revertRevision
    case deletePlaylist
    case transferOwnership
}

// MARK: - Music Room RBAC

/// Granular RBAC role for a persistent Music Room.
public enum MusicRoomPermissionRole: String, Codable, Sendable, Hashable, CaseIterable, Comparable {
    case member
    case moderator
    case administrator
    case owner

    private var rank: Int {
        switch self {
        case .member: return 0
        case .moderator: return 1
        case .administrator: return 2
        case .owner: return 3
        }
    }

    public static func < (lhs: MusicRoomPermissionRole, rhs: MusicRoomPermissionRole) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Maps a Phase A `MusicRoomRole` into the granular RBAC hierarchy.
    public init(from role: MusicRoomRole) {
        switch role {
        case .owner: self = .owner
        case .moderator: self = .moderator
        case .member: self = .member
        }
    }
}

/// Actions evaluated against a persistent Music Room.
public enum MusicRoomAction: String, Sendable, Hashable, CaseIterable {
    case viewRoom
    case sendMessage
    case deleteOwnMessage
    case deleteAnyMessage
    case pinItem
    case unpinItem
    case linkPlaylist
    case startListeningSession
    case inviteMember
    case kickMember
    case muteMember
    case manageModerators
    case manageAdministrators
    case editRoomSettings
    case deleteRoom
    case transferOwnership
}

// MARK: - Shared Playlist / Listening Session RBAC

/// Granular RBAC role for a live Shared Playlist session.
public enum SharedPlaylistRole: String, Codable, Sendable, Hashable, CaseIterable, Comparable {
    case listener
    case participant
    case coHost
    case host

    private var rank: Int {
        switch self {
        case .listener: return 0
        case .participant: return 1
        case .coHost: return 2
        case .host: return 3
        }
    }

    public static func < (lhs: SharedPlaylistRole, rhs: SharedPlaylistRole) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Maps a Phase A `SessionRole` into the granular RBAC hierarchy.
    public init(from role: SessionRole) {
        switch role {
        case .host: self = .host
        case .coHost: self = .coHost
        case .contributor: self = .participant
        case .listener: self = .listener
        }
    }
}

/// Actions evaluated against a live Shared Playlist session.
public enum SharedPlaylistAction: String, Sendable, Hashable, CaseIterable {
    case listen
    case react
    case voteQueue
    case addToQueue
    case removeOwnQueueItem
    case removeAnyQueueItem
    case reorderQueue
    case controlPlayback
    case skipTrack
    case inviteParticipant
    case removeParticipant
    case promoteCoHost
    case changePlaybackMode
    case endSession
    case transferHost
}

// MARK: - Permission Evaluator

/// Pure, deterministic, side-effect-free RBAC evaluator for Collaborative Playlists,
/// Music Rooms, and Shared Playlist sessions.
public enum PermissionEvaluator {

    // MARK: - Collaborative Playlists

    /// Evaluates whether `role` is permitted to perform `action` on a collaborative playlist.
    /// For `.changeCollaboratorRole` or `.removeCollaborator`, pass `targetRole` to enforce hierarchy.
    public static func canPerform(
        _ action: CollaborativePlaylistAction,
        as role: CollaborativePlaylistRole,
        targetRole: CollaborativePlaylistRole? = nil
    ) -> Bool {
        switch action {
        case .viewPlaylist, .viewRevisions:
            return true
        case .addTrack, .removeOwnTrack:
            return role >= .contributor
        case .removeAnyTrack, .reorderTracks, .editMetadata:
            return role >= .editor
        case .inviteCollaborator, .revertRevision:
            return role >= .administrator
        case .removeCollaborator:
            guard role >= .administrator else { return false }
            if let targetRole {
                return role > targetRole
            }
            return true
        case .changeCollaboratorRole:
            guard role >= .administrator else { return false }
            if let targetRole {
                return role > targetRole
            }
            return true
        case .deletePlaylist, .transferOwnership:
            return role == .owner
        }
    }

    /// Convenience overload accepting Phase A `CollaboratorRole`.
    public static func canPerform(
        _ action: CollaborativePlaylistAction,
        as role: CollaboratorRole,
        targetRole: CollaboratorRole? = nil
    ) -> Bool {
        canPerform(
            action,
            as: CollaborativePlaylistRole(from: role),
            targetRole: targetRole.map(CollaborativePlaylistRole.init(from:))
        )
    }

    /// Evaluates permission for `userId` directly against a `CollaborativePlaylist` model.
    public static func canPerform(
        _ action: CollaborativePlaylistAction,
        userId: String,
        in playlist: CollaborativePlaylist,
        targetUserId: String? = nil
    ) -> Bool {
        let actorRole: CollaborativePlaylistRole
        if playlist.ownerUserId == userId {
            actorRole = .owner
        } else if let record = playlist.collaborators.first(where: { $0.userId == userId }) {
            actorRole = CollaborativePlaylistRole(from: record.role)
        } else {
            return false
        }

        let targetRole: CollaborativePlaylistRole? = targetUserId.flatMap { targetId in
            if playlist.ownerUserId == targetId {
                return .owner
            }
            return playlist.collaborators
                .first(where: { $0.userId == targetId })
                .map { CollaborativePlaylistRole(from: $0.role) }
        }

        return canPerform(action, as: actorRole, targetRole: targetRole)
    }

    // MARK: - Music Rooms

    /// Evaluates whether `role` is permitted to perform `action` in a Music Room.
    public static func canPerform(
        _ action: MusicRoomAction,
        as role: MusicRoomPermissionRole,
        targetRole: MusicRoomPermissionRole? = nil
    ) -> Bool {
        switch action {
        case .viewRoom, .sendMessage, .deleteOwnMessage:
            return true
        case .deleteAnyMessage, .pinItem, .unpinItem, .muteMember:
            return role >= .moderator
        case .kickMember:
            guard role >= .moderator else { return false }
            if let targetRole {
                return role > targetRole
            }
            return true
        case .linkPlaylist, .startListeningSession, .inviteMember, .manageModerators, .editRoomSettings:
            return role >= .administrator
        case .manageAdministrators, .deleteRoom, .transferOwnership:
            return role == .owner
        }
    }

    /// Convenience overload accepting Phase A `MusicRoomRole`.
    public static func canPerform(
        _ action: MusicRoomAction,
        as role: MusicRoomRole,
        targetRole: MusicRoomRole? = nil
    ) -> Bool {
        canPerform(
            action,
            as: MusicRoomPermissionRole(from: role),
            targetRole: targetRole.map(MusicRoomPermissionRole.init(from:))
        )
    }

    /// Evaluates permission for `userId` directly against a `MusicRoom` model.
    public static func canPerform(
        _ action: MusicRoomAction,
        userId: String,
        in room: MusicRoom,
        targetUserId: String? = nil
    ) -> Bool {
        let actorRole: MusicRoomPermissionRole
        if room.ownerUserId == userId {
            actorRole = .owner
        } else if let member = room.members.first(where: { $0.userId == userId }) {
            actorRole = MusicRoomPermissionRole(from: member.role)
        } else {
            return false
        }

        let targetRole: MusicRoomPermissionRole? = targetUserId.flatMap { targetId in
            if room.ownerUserId == targetId {
                return .owner
            }
            return room.members
                .first(where: { $0.userId == targetId })
                .map { MusicRoomPermissionRole(from: $0.role) }
        }

        return canPerform(action, as: actorRole, targetRole: targetRole)
    }

    // MARK: - Shared Playlists / Listening Sessions

    /// Evaluates whether `role` is permitted to perform `action` in a live Shared Playlist session,
    /// taking the session's `SessionPlaybackMode` into account.
    public static func canPerform(
        _ action: SharedPlaylistAction,
        as role: SharedPlaylistRole,
        playbackMode: SessionPlaybackMode = .collaborative,
        targetRole: SharedPlaylistRole? = nil
    ) -> Bool {
        switch action {
        case .listen, .react:
            return true
        case .voteQueue:
            return role >= .participant || playbackMode == .democratic
        case .addToQueue, .removeOwnQueueItem:
            switch playbackMode {
            case .hostControlled:
                return role >= .coHost
            case .collaborative, .democratic:
                return role >= .participant
            }
        case .removeAnyQueueItem, .reorderQueue:
            switch playbackMode {
            case .hostControlled:
                return role >= .coHost
            case .collaborative:
                return role >= .coHost
            case .democratic:
                return role >= .coHost
            }
        case .controlPlayback, .skipTrack:
            switch playbackMode {
            case .hostControlled:
                return role >= .coHost
            case .collaborative:
                return role >= .participant
            case .democratic:
                return role >= .coHost
            }
        case .inviteParticipant:
            return role >= .participant
        case .removeParticipant:
            guard role >= .coHost else { return false }
            if let targetRole {
                return role > targetRole
            }
            return true
        case .promoteCoHost, .changePlaybackMode, .endSession, .transferHost:
            return role == .host
        }
    }

    /// Convenience overload accepting Phase A `SessionRole`.
    public static func canPerform(
        _ action: SharedPlaylistAction,
        as role: SessionRole,
        playbackMode: SessionPlaybackMode = .collaborative,
        targetRole: SessionRole? = nil
    ) -> Bool {
        canPerform(
            action,
            as: SharedPlaylistRole(from: role),
            playbackMode: playbackMode,
            targetRole: targetRole.map(SharedPlaylistRole.init(from:))
        )
    }

    /// Evaluates permission for `userId` directly against a `SharedPlaylistSession` model.
    public static func canPerform(
        _ action: SharedPlaylistAction,
        userId: String,
        in session: SharedPlaylistSession,
        targetUserId: String? = nil
    ) -> Bool {
        let actorRole: SharedPlaylistRole
        if session.hostUserId == userId {
            actorRole = .host
        } else if let participant = session.participants.first(where: { $0.userId == userId }) {
            actorRole = SharedPlaylistRole(from: participant.role)
        } else {
            return false
        }

        let targetRole: SharedPlaylistRole? = targetUserId.flatMap { targetId in
            if session.hostUserId == targetId {
                return .host
            }
            return session.participants
                .first(where: { $0.userId == targetId })
                .map { SharedPlaylistRole(from: $0.role) }
        }

        return canPerform(
            action,
            as: actorRole,
            playbackMode: session.playbackMode,
            targetRole: targetRole
        )
    }
}
