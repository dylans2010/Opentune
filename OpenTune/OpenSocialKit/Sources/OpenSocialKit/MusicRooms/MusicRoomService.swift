import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

public enum MusicRoomVisibility: String, Codable, Sendable, Hashable, CaseIterable {
    case `private`
    case friendsOnly
    case `public`

    public var visibilityScope: VisibilityScope {
        switch self {
        case .private:
            return .nobody
        case .friendsOnly:
            return .friendsOnly
        case .public:
            return .everyone
        }
    }

    public init(visibilityScope: VisibilityScope) {
        switch visibilityScope {
        case .nobody:
            self = .private
        case .friendsOnly:
            self = .friendsOnly
        case .everyone:
            self = .public
        }
    }
}

public struct MusicRoomMembershipRequest: Codable, Sendable, Hashable, Identifiable {
    public enum Status: String, Codable, Sendable, Hashable {
        case pending
        case approved
        case declined
    }

    public var id: String { userId }
    public var roomId: String
    public var userId: String
    public var message: String?
    public var status: Status
    public var createdAt: Date

    public init(
        roomId: String,
        userId: String,
        message: String? = nil,
        status: Status = .pending,
        createdAt: Date = Date()
    ) {
        self.roomId = roomId
        self.userId = userId
        self.message = message
        self.status = status
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.roomId = try c.decode(String.self, forKey: .roomId)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.message = try c.decodeIfPresent(String.self, forKey: .message)
        self.status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .pending
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

public struct MusicRoomLiveActivity: Codable, Sendable, Hashable {
    public var roomId: String
    public var activeSessionId: String?
    public var activeDiscoverySessionId: String?
    public var onlineMembers: [String: Bool]
    public var lastActivityMs: Int64

    public var onlineCount: Int {
        onlineMembers.values.filter { $0 }.count
    }

    public init(
        roomId: String,
        activeSessionId: String? = nil,
        activeDiscoverySessionId: String? = nil,
        onlineMembers: [String: Bool] = [:],
        lastActivityMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.roomId = roomId
        self.activeSessionId = activeSessionId
        self.activeDiscoverySessionId = activeDiscoverySessionId
        self.onlineMembers = onlineMembers
        self.lastActivityMs = lastActivityMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.roomId = try c.decodeIfPresent(String.self, forKey: .roomId) ?? ""
        self.activeSessionId = try c.decodeIfPresent(String.self, forKey: .activeSessionId)
        self.activeDiscoverySessionId = try c.decodeIfPresent(String.self, forKey: .activeDiscoverySessionId)
        self.onlineMembers = try c.decodeIfPresent([String: Bool].self, forKey: .onlineMembers) ?? [:]
        self.lastActivityMs = try c.decodeIfPresent(Int64.self, forKey: .lastActivityMs) ?? 0
    }
}

public struct DiscoverableMusicRoom: Sendable, Hashable, Identifiable {
    public var id: String { room.id }
    public var room: MusicRoom
    public var roomVisibility: MusicRoomVisibility
    public var moderationEnabled: Bool

    public init(
        room: MusicRoom,
        roomVisibility: MusicRoomVisibility,
        moderationEnabled: Bool
    ) {
        self.room = room
        self.roomVisibility = roomVisibility
        self.moderationEnabled = moderationEnabled
    }
}

public struct MusicRoomLiveState: Sendable, Hashable {
    public var room: MusicRoom
    public var roomVisibility: MusicRoomVisibility
    public var moderationEnabled: Bool
    public var members: [MusicRoomMember]
    public var messages: [SocialMessage]
    public var liveActivity: MusicRoomLiveActivity

    public init(
        room: MusicRoom,
        roomVisibility: MusicRoomVisibility,
        moderationEnabled: Bool,
        members: [MusicRoomMember] = [],
        messages: [SocialMessage] = [],
        liveActivity: MusicRoomLiveActivity
    ) {
        self.room = room
        self.roomVisibility = roomVisibility
        self.moderationEnabled = moderationEnabled
        self.members = members
        self.messages = messages
        self.liveActivity = liveActivity
    }
}

public actor MusicRoomService {
    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let clockSync: ServerClockSync
    private let sharedPlaylistService: SharedPlaylistService
    private var recommendationBridge: (any SocialRecommendationBridge)?
    private let diagnostics: SocialDiagnostics

    private var observedRooms: [String: MusicRoomLiveState] = [:]
    private var roomContinuations: [String: [UUID: AsyncStream<MusicRoomLiveState>.Continuation]] = [:]

    public init(
        bootstrap: FirebaseBootstrap,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        clockSync: ServerClockSync,
        sharedPlaylistService: SharedPlaylistService,
        recommendationBridge: (any SocialRecommendationBridge)? = nil,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.clockSync = clockSync
        self.sharedPlaylistService = sharedPlaylistService
        self.recommendationBridge = recommendationBridge
        self.diagnostics = diagnostics
    }

    public func updateRecommendationBridge(_ bridge: (any SocialRecommendationBridge)?) {
        self.recommendationBridge = bridge
    }

    @discardableResult
    public func createRoom(
        name: String,
        topic: String? = nil,
        visibility: MusicRoomVisibility = .friendsOnly,
        moderationEnabled: Bool = true,
        artworkURL: URL? = nil
    ) async throws -> MusicRoom {
        if visibility == .public && !moderationEnabled {
            throw SocialError.permissionDenied("Public Music Rooms require moderation to be enabled.")
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw SocialError.invalidPayload("Room name cannot be empty.")
        }

        let user = try await requireUser()
        let firestore = try await requireFirestore()
        let roomId = UUID().uuidString
        let now = Date()

        let ownerMember = MusicRoomMember(userId: user.uid, role: .owner, joinedAt: now)
        let room = MusicRoom(
            id: roomId,
            name: trimmedName,
            topic: topic,
            artworkURL: artworkURL,
            ownerUserId: user.uid,
            visibility: visibility.visibilityScope,
            memberIds: [user.uid],
            members: [ownerMember],
            conversationId: roomId,
            activeSessionId: nil,
            linkedPlaylistIds: [],
            pinnedItems: [],
            createdAt: now,
            updatedAt: now
        )

        let roomRef = firestore.collection("rooms").document(roomId)
        var roomDict = try FirestoreCodableHelpers.encodeToDictionary(room)
        roomDict["roomVisibility"] = visibility.rawValue
        roomDict["moderationEnabled"] = moderationEnabled

        let batch = firestore.batch()
        batch.setData(roomDict, forDocument: roomRef)
        batch.setData(
            try FirestoreCodableHelpers.encodeToDictionary(ownerMember),
            forDocument: roomRef.collection("members").document(user.uid)
        )
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)

        await updateRTDBPresence(roomId: roomId, userId: user.uid, isOnline: true)
        return room
    }

    public func editRoom(
        roomId: String,
        name: String? = nil,
        topic: String? = nil,
        visibility: MusicRoomVisibility? = nil,
        moderationEnabled: Bool? = nil,
        artworkURL: URL? = nil
    ) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role == .owner || role == .moderator else {
            throw SocialError.permissionDenied("Only room owners or moderators can edit room settings.")
        }

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let snap = try await roomRef.getDocument()
        await diagnostics.recordFirestoreRead()
        guard snap.exists, let data = snap.data() else {
            throw SocialError.notFound("Music Room \(roomId) does not exist.")
        }

        let currentVis = (data["roomVisibility"] as? String).flatMap(MusicRoomVisibility.init(rawValue:)) ?? .friendsOnly
        let currentMod = (data["moderationEnabled"] as? Bool) ?? false
        let finalVis = visibility ?? currentVis
        let finalMod = moderationEnabled ?? currentMod

        if finalVis == .public && !finalMod {
            throw SocialError.permissionDenied("Public Music Rooms require moderation to be enabled.")
        }

        var updates: [String: Any] = [
            "updatedAt": Timestamp(date: Date()),
            "roomVisibility": finalVis.rawValue,
            "visibility": finalVis.visibilityScope.rawValue,
            "moderationEnabled": finalMod,
        ]
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updates["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let topic {
            updates["topic"] = topic
        }
        if let artworkURL {
            updates["artworkURL"] = artworkURL.absoluteString
        }

        try await roomRef.updateData(updates)
        await diagnostics.recordFirestoreWrite()
    }

    public func deleteRoom(roomId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role == .owner else {
            throw SocialError.permissionDenied("Only the room owner can delete this room.")
        }

        let firestore = try await requireFirestore()
        try await firestore.collection("rooms").document(roomId).delete()
        await diagnostics.recordFirestoreWrite()

        if let database = try? await requireDatabase() {
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)").removeValue()
            await diagnostics.recordRTDBWrite()
        }
        await stopObservingRoom(roomId: roomId)
    }

    public func joinRoom(roomId: String) async throws {
        let user = try await requireUser()
        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)

        let banSnap = try await roomRef.collection("bans").document(user.uid).getDocument()
        await diagnostics.recordFirestoreRead()
        if banSnap.exists {
            throw SocialError.blocked(userId: user.uid)
        }

        let roomSnap = try await roomRef.getDocument()
        await diagnostics.recordFirestoreRead()
        guard roomSnap.exists else {
            throw SocialError.notFound("Music Room \(roomId) does not exist.")
        }

        let member = MusicRoomMember(userId: user.uid, role: .member, joinedAt: Date())
        let batch = firestore.batch()
        batch.setData(
            try FirestoreCodableHelpers.encodeToDictionary(member),
            forDocument: roomRef.collection("members").document(user.uid),
            merge: true
        )
        batch.updateData([
            "memberIds": FieldValue.arrayUnion([user.uid]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: roomRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)

        await updateRTDBPresence(roomId: roomId, userId: user.uid, isOnline: true)
    }

    public func leaveRoom(roomId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role != .owner else {
            throw SocialError.permissionDenied("Owners must transfer ownership or delete the room before leaving.")
        }

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let batch = firestore.batch()
        batch.deleteDocument(roomRef.collection("members").document(user.uid))
        batch.updateData([
            "memberIds": FieldValue.arrayRemove([user.uid]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: roomRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)

        await updateRTDBPresence(roomId: roomId, userId: user.uid, isOnline: false)
        await stopObservingRoom(roomId: roomId)
    }

    public func requestMembership(roomId: String, message: String? = nil) async throws {
        let user = try await requireUser()
        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)

        let banSnap = try await roomRef.collection("bans").document(user.uid).getDocument()
        await diagnostics.recordFirestoreRead()
        if banSnap.exists {
            throw SocialError.blocked(userId: user.uid)
        }

        let request = MusicRoomMembershipRequest(
            roomId: roomId,
            userId: user.uid,
            message: message,
            status: .pending,
            createdAt: Date()
        )
        try await roomRef.collection("membershipRequests").document(user.uid)
            .setData(FirestoreCodableHelpers.encodeToDictionary(request))
        await diagnostics.recordFirestoreWrite()
    }

    public func approveMembershipRequest(roomId: String, userId targetUserId: String) async throws {
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(roomId: roomId, userId: actor.uid)
        guard actorRole == .owner || actorRole == .moderator else {
            throw SocialError.permissionDenied("Only owners or moderators can approve membership requests.")
        }

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let member = MusicRoomMember(userId: targetUserId, role: .member, joinedAt: Date())

        let batch = firestore.batch()
        batch.updateData(
            ["status": MusicRoomMembershipRequest.Status.approved.rawValue],
            forDocument: roomRef.collection("membershipRequests").document(targetUserId)
        )
        batch.setData(
            try FirestoreCodableHelpers.encodeToDictionary(member),
            forDocument: roomRef.collection("members").document(targetUserId)
        )
        batch.updateData([
            "memberIds": FieldValue.arrayUnion([targetUserId]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: roomRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 3)
    }

    public func declineMembershipRequest(roomId: String, userId targetUserId: String) async throws {
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(roomId: roomId, userId: actor.uid)
        guard actorRole == .owner || actorRole == .moderator else {
            throw SocialError.permissionDenied("Only owners or moderators can decline membership requests.")
        }

        let firestore = try await requireFirestore()
        try await firestore.collection("rooms").document(roomId)
            .collection("membershipRequests").document(targetUserId)
            .updateData(["status": MusicRoomMembershipRequest.Status.declined.rawValue])
        await diagnostics.recordFirestoreWrite()
    }

    public func discoverPublicRooms(
        limit: Int = SocialQueryLimits.defaultPageSize
    ) async throws -> [DiscoverableMusicRoom] {
        let firestore = try await requireFirestore()
        let cappedLimit = max(1, min(limit, SocialQueryLimits.maxPageSize))

        let querySnap = try await firestore.collection("rooms")
            .whereField("roomVisibility", isEqualTo: MusicRoomVisibility.public.rawValue)
            .whereField("moderationEnabled", isEqualTo: true)
            .order(by: "updatedAt", descending: true)
            .limit(to: cappedLimit)
            .getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(querySnap.documents.count))

        return querySnap.documents.compactMap { doc -> DiscoverableMusicRoom? in
            guard let room = try? FirestoreCodableHelpers.decode(MusicRoom.self, from: doc) else {
                return nil
            }
            let modEnabled = (doc.data()["moderationEnabled"] as? Bool) ?? false
            guard modEnabled else { return nil }
            return DiscoverableMusicRoom(
                room: room,
                roomVisibility: .public,
                moderationEnabled: true
            )
        }
    }

    @discardableResult
    public func sendMessage(
        roomId: String,
        text: String?,
        type: MessageType = .text,
        attachment: MessageAttachment? = nil,
        replyToMessageId: String? = nil
    ) async throws -> SocialMessage {
        let user = try await requireUser()
        _ = try await fetchMemberRole(roomId: roomId, userId: user.uid)

        let message = SocialMessage(
            conversationId: roomId,
            senderId: user.uid,
            type: type,
            text: text,
            attachment: attachment,
            replyToMessageId: replyToMessageId,
            createdAt: Date(),
            deliveryState: .sent
        )

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        try await roomRef.collection("messages").document(message.id)
            .setData(FirestoreCodableHelpers.encodeToDictionary(message))
        await diagnostics.recordFirestoreWrite()
        await touchRTDBActivity(roomId: roomId)
        return message
    }

    public func pinItem(roomId: String, item: PinnedRoomItem) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role == .owner || role == .moderator else {
            throw SocialError.permissionDenied("Only owners or moderators can pin content.")
        }

        let firestore = try await requireFirestore()
        let encoded = try FirestoreCodableHelpers.encodeToDictionary(item)
        try await firestore.collection("rooms").document(roomId).updateData([
            "pinnedItems": FieldValue.arrayUnion([encoded]),
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    public func unpinItem(roomId: String, itemId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role == .owner || role == .moderator else {
            throw SocialError.permissionDenied("Only owners or moderators can unpin content.")
        }

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let snap = try await roomRef.getDocument()
        await diagnostics.recordFirestoreRead()
        let room = try FirestoreCodableHelpers.decode(MusicRoom.self, from: snap)

        let remaining = room.pinnedItems.filter { $0.id != itemId }
        let encodedRemaining = try remaining.map { try FirestoreCodableHelpers.encodeToDictionary($0) }
        try await roomRef.updateData([
            "pinnedItems": encodedRemaining,
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    @discardableResult
    public func postAnnouncement(
        roomId: String,
        title: String,
        body: String
    ) async throws -> PinnedRoomItem {
        let user = try await requireUser()
        let item = PinnedRoomItem(
            kind: .announcement,
            title: title,
            subtitle: body,
            pinnedByUserId: user.uid,
            pinnedAt: Date()
        )
        try await pinItem(roomId: roomId, item: item)
        _ = try await sendMessage(roomId: roomId, text: "\(title): \(body)", type: .system)
        return item
    }

    public func linkPlaylist(roomId: String, playlistId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role == .owner || role == .moderator else {
            throw SocialError.permissionDenied("Only owners or moderators can link playlists.")
        }

        let firestore = try await requireFirestore()
        try await firestore.collection("rooms").document(roomId).updateData([
            "linkedPlaylistIds": FieldValue.arrayUnion([playlistId]),
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    public func unlinkPlaylist(roomId: String, playlistId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: user.uid)
        guard role == .owner || role == .moderator else {
            throw SocialError.permissionDenied("Only owners or moderators can unlink playlists.")
        }

        let firestore = try await requireFirestore()
        try await firestore.collection("rooms").document(roomId).updateData([
            "linkedPlaylistIds": FieldValue.arrayRemove([playlistId]),
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    @discardableResult
    public func startSharedPlaylistSession(
        inRoomId roomId: String,
        options: SharedPlaylistSessionOptions,
        initialTrack: SocialTrackRef? = nil,
        initialQueue: [SocialTrackRef] = []
    ) async throws -> SharedPlaylistSession {
        let user = try await requireUser()
        _ = try await fetchMemberRole(roomId: roomId, userId: user.uid)

        let session = try await sharedPlaylistService.createSession(
            options: options,
            initialTrack: initialTrack,
            initialQueue: initialQueue
        )

        let firestore = try await requireFirestore()
        try await firestore.collection("rooms").document(roomId).updateData([
            "activeSessionId": session.id,
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()

        if let database = try? await requireDatabase() {
            let nowMs = await clockSync.estimatedServerTimeMs()
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)").updateChildValues([
                "roomId": roomId,
                "activeSessionId": session.id,
                "lastActivityMs": nowMs,
            ])
            await diagnostics.recordRTDBWrite()
        }
        return session
    }

    @discardableResult
    public func joinActiveRoomSession(
        roomId: String,
        role: SessionRole = .contributor
    ) async throws -> SharedPlaylistSession {
        let firestore = try await requireFirestore()
        let snap = try await firestore.collection("rooms").document(roomId).getDocument()
        await diagnostics.recordFirestoreRead()
        let room = try FirestoreCodableHelpers.decode(MusicRoom.self, from: snap)

        guard let sessionId = room.activeSessionId, !sessionId.isEmpty else {
            throw SocialError.sessionNotFound("No active Shared Playlist session in this room.")
        }
        return try await sharedPlaylistService.joinSession(sessionId: sessionId, role: role)
    }

    public func endActiveRoomSession(roomId: String) async throws {
        try await sharedPlaylistService.endSession()

        let firestore = try await requireFirestore()
        try await firestore.collection("rooms").document(roomId).updateData([
            "activeSessionId": FieldValue.delete(),
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()

        if let database = try? await requireDatabase() {
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)/activeSessionId").removeValue()
            await diagnostics.recordRTDBWrite()
        }
    }

    @discardableResult
    public func startGroupDiscovery(
        inRoomId roomId: String,
        title: String,
        discoveryIntensity: Double = 0.5,
        familiarityBalance: Double = 0.5,
        limit: Int = 20
    ) async throws -> GroupDiscoverySession {
        let user = try await requireUser()
        _ = try await fetchMemberRole(roomId: roomId, userId: user.uid)

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let roomSnap = try await roomRef.getDocument()
        await diagnostics.recordFirestoreRead()
        let room = try FirestoreCodableHelpers.decode(MusicRoom.self, from: roomSnap)

        var discoveryTracks: [GroupDiscoveryTrack] = []
        if let recommendationBridge {
            let localTaste = await recommendationBridge.localTasteProfile()
            let recommended = try await recommendationBridge.recommendTracks(
                for: [localTaste],
                excluding: [],
                discoveryIntensity: discoveryIntensity,
                familiarityBalance: familiarityBalance,
                limit: max(1, limit)
            )
            discoveryTracks = recommended.map { GroupDiscoveryTrack(recommendation: $0) }
        }

        let discoverySession = GroupDiscoverySession(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(room.name) Discovery" : title,
            hostUserId: user.uid,
            participantIds: room.memberIds,
            discoveryIntensity: discoveryIntensity,
            familiarityBalance: familiarityBalance,
            tracks: discoveryTracks,
            isActive: true,
            createdAt: Date()
        )

        try await roomRef.collection("discoverySessions").document(discoverySession.id)
            .setData(FirestoreCodableHelpers.encodeToDictionary(discoverySession))
        await diagnostics.recordFirestoreWrite()

        if let database = try? await requireDatabase() {
            let nowMs = await clockSync.estimatedServerTimeMs()
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)").updateChildValues([
                "roomId": roomId,
                "activeDiscoverySessionId": discoverySession.id,
                "lastActivityMs": nowMs,
            ])
            await diagnostics.recordRTDBWrite()
        }

        return discoverySession
    }

    public func banMember(
        roomId: String,
        userId targetUserId: String,
        reason: String? = nil
    ) async throws {
        let actor = try await requireUser()
        let role = try await fetchMemberRole(roomId: roomId, userId: actor.uid)
        guard role == .owner || role == .moderator else {
            throw SocialError.permissionDenied("Only room owners or moderators can ban members.")
        }
        if let targetRole = try? await fetchMemberRole(roomId: roomId, userId: targetUserId),
           targetRole == .owner {
            throw SocialError.permissionDenied("Cannot ban the room owner.")
        }

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let now = Timestamp(date: Date())

        var banData: [String: Any] = [
            "userId": targetUserId,
            "bannedByUserId": actor.uid,
            "bannedAt": now,
        ]
        if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            banData["reason"] = reason
        }

        let batch = firestore.batch()
        batch.setData(banData, forDocument: roomRef.collection("bans").document(targetUserId))
        batch.deleteDocument(roomRef.collection("members").document(targetUserId))
        batch.updateData([
            "memberIds": FieldValue.arrayRemove([targetUserId]),
            "updatedAt": now,
        ], forDocument: roomRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 3)

        if let database = try? await requireDatabase() {
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)/members/\(targetUserId)").removeValue()
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)/onlineMembers/\(targetUserId)").removeValue()
            await diagnostics.recordRTDBWrite()
        }
    }

    public func removeMember(roomId: String, userId targetUserId: String) async throws {
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(roomId: roomId, userId: actor.uid)
        guard actorRole == .owner || actorRole == .moderator else {
            throw SocialError.permissionDenied("Only room owners or moderators can remove members.")
        }

        let targetRole = try await fetchMemberRole(roomId: roomId, userId: targetUserId)
        guard targetRole != .owner else {
            throw SocialError.permissionDenied("Cannot remove the room owner.")
        }

        let firestore = try await requireFirestore()
        let roomRef = firestore.collection("rooms").document(roomId)
        let batch = firestore.batch()
        batch.deleteDocument(roomRef.collection("members").document(targetUserId))
        batch.updateData([
            "memberIds": FieldValue.arrayRemove([targetUserId]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: roomRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)
    }

    @discardableResult
    public func reportRoom(
        roomId: String,
        reason: ModerationReport.Reason,
        details: String? = nil
    ) async throws -> ModerationReport {
        let user = try await requireUser()
        let report = ModerationReport(
            reporterUserId: user.uid,
            targetType: .room,
            targetId: roomId,
            reason: reason,
            details: details,
            createdAt: Date()
        )
        let firestore = try await requireFirestore()
        try await firestore.collection("moderationReports").document(report.id)
            .setData(FirestoreCodableHelpers.encodeToDictionary(report))
        await diagnostics.recordFirestoreWrite()
        return report
    }

    public func transferOwnership(roomId: String, to newOwnerUserId: String) async throws {
        let actor = try await requireUser()
        guard newOwnerUserId != actor.uid else {
            throw SocialError.invalidPayload("New owner must be a different user.")
        }
        let role = try await fetchMemberRole(roomId: roomId, userId: actor.uid)
        guard role == .owner else {
            throw SocialError.permissionDenied("Only the current room owner can transfer ownership.")
        }

        let firestore = try await requireFirestore()
        let actorUid = actor.uid

        do {
            try await Self.runTransferOwnershipTransaction(
                firestore: firestore,
                roomId: roomId,
                actorUid: actorUid,
                newOwnerUserId: newOwnerUserId
            )
            await diagnostics.recordFirestoreWrite(count: 3)
        } catch {
            let nsError = error as NSError
            if nsError.domain == "OpenSocialKit.RoomTransfer" {
                if nsError.code == 404 {
                    throw SocialError.notFound(nsError.localizedDescription)
                }
                if nsError.code == 403 {
                    throw SocialError.permissionDenied(nsError.localizedDescription)
                }
            }
            throw error
        }
    }

    nonisolated private static func runTransferOwnershipTransaction(
        firestore: Firestore,
        roomId: String,
        actorUid: String,
        newOwnerUserId: String
    ) async throws {
        let roomRef = firestore.collection("rooms").document(roomId)
        let newOwnerRef = roomRef.collection("members").document(newOwnerUserId)
        let oldOwnerRef = roomRef.collection("members").document(actorUid)
        let now = Timestamp(date: Date())

        _ = try await firestore.runTransaction { transaction, errorPointer in
            do {
                let snap = try transaction.getDocument(roomRef)
                guard snap.exists, let data = snap.data() else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.RoomTransfer",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Music Room not found."]
                    )
                    return nil
                }
                let currentOwner = (data["ownerUserId"] as? String) ?? (data["ownerID"] as? String) ?? ""
                guard currentOwner == actorUid else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.RoomTransfer",
                        code: 403,
                        userInfo: [NSLocalizedDescriptionKey: "Only the current room owner can transfer ownership."]
                    )
                    return nil
                }

                transaction.updateData([
                    "ownerUserId": newOwnerUserId,
                    "memberIds": FieldValue.arrayUnion([newOwnerUserId]),
                    "updatedAt": now,
                ], forDocument: roomRef)

                transaction.setData([
                    "userId": newOwnerUserId,
                    "role": MusicRoomRole.owner.rawValue,
                    "joinedAt": now,
                    "schemaVersion": MusicRoomMember.currentSchemaVersion,
                ], forDocument: newOwnerRef, merge: true)

                transaction.setData([
                    "userId": actorUid,
                    "role": MusicRoomRole.moderator.rawValue,
                    "schemaVersion": MusicRoomMember.currentSchemaVersion,
                ], forDocument: oldOwnerRef, merge: true)
                return true
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
        }
    }

    public func observeRoom(
        roomId: String,
        messageLimit: Int = SocialQueryLimits.maxConversationMessagesPage
    ) async throws -> AsyncStream<MusicRoomLiveState> {
        let firestore = try await requireFirestore()
        let scope = Self.listenerScope(for: roomId)
        await listenerRegistry.removeScope(scope)

        let roomRef = firestore.collection("rooms").document(roomId)

        let roomReg = roomRef.addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot, snapshot.exists else { return }
            guard let decoded = try? FirestoreCodableHelpers.decode(MusicRoom.self, from: snapshot) else { return }
            let rawVis = (snapshot.data()?["roomVisibility"] as? String)
                .flatMap(MusicRoomVisibility.init(rawValue:)) ?? MusicRoomVisibility(visibilityScope: decoded.visibility)
            let modEnabled = (snapshot.data()?["moderationEnabled"] as? Bool) ?? false
            Task { [weak self] in
                await self?.handleRoomDocUpdate(roomId: roomId, room: decoded, visibility: rawVis, moderationEnabled: modEnabled)
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: scope, registration: roomReg)

        let membersReg = roomRef.collection("members").addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            let members = snapshot.documents.compactMap {
                try? FirestoreCodableHelpers.decode(MusicRoomMember.self, from: $0)
            }
            Task { [weak self] in
                await self?.handleRoomMembersUpdate(roomId: roomId, members: members)
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: scope, registration: membersReg)

        let cappedMessages = max(1, min(messageLimit, SocialQueryLimits.maxConversationMessagesPage))
        let messagesReg = roomRef.collection("messages")
            .order(by: "createdAt", descending: true)
            .limit(to: cappedMessages)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                let messages = snapshot.documents.compactMap {
                    try? FirestoreCodableHelpers.decode(SocialMessage.self, from: $0)
                }.reversed()
                Task { [weak self] in
                    await self?.handleRoomMessagesUpdate(roomId: roomId, messages: Array(messages))
                }
            }
        await listenerRegistry.registerFirestoreListener(scope: scope, registration: messagesReg)

        if let database = try? await requireDatabase() {
            let activeRef = database.reference(withPath: "activeRooms/\(roomId)")
            let handle = activeRef.observe(.value) { [weak self] snapshot in
                let decoded = RTDBCodec.decode(MusicRoomLiveActivity.self, from: snapshot)
                    ?? MusicRoomLiveActivity(roomId: roomId)
                Task { [weak self] in
                    await self?.handleLiveActivityUpdate(roomId: roomId, activity: decoded)
                }
            }
            await listenerRegistry.registerDatabaseObserver(scope: scope, reference: activeRef, handle: handle)
        }

        let streamId = UUID()
        let existing = observedRooms[roomId]
        return AsyncStream { continuation in
            if let existing {
                continuation.yield(existing)
            }
            self.roomContinuations[roomId, default: [:]][streamId] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeRoomContinuation(roomId: roomId, streamId: streamId)
                }
            }
        }
    }

    public func stopObservingRoom(roomId: String) async {
        await listenerRegistry.removeScope(Self.listenerScope(for: roomId))
        observedRooms.removeValue(forKey: roomId)
        if let continuations = roomContinuations.removeValue(forKey: roomId) {
            for continuation in continuations.values {
                continuation.finish()
            }
        }
    }

    private func fetchMemberRole(roomId: String, userId: String) async throws -> MusicRoomRole {
        let firestore = try await requireFirestore()
        let snap = try await firestore.collection("rooms").document(roomId)
            .collection("members").document(userId).getDocument()
        await diagnostics.recordFirestoreRead()
        guard snap.exists else {
            throw SocialError.permissionDenied("You are not a member of this Music Room.")
        }
        let member = try FirestoreCodableHelpers.decode(MusicRoomMember.self, from: snap)
        return member.role
    }

    private func updateRTDBPresence(roomId: String, userId: String, isOnline: Bool) async {
        guard let database = try? await requireDatabase() else { return }
        let memberRef = database.reference(withPath: "activeRooms/\(roomId)/onlineMembers/\(userId)")
        if isOnline {
            let nowMs = await clockSync.estimatedServerTimeMs()
            _ = try? await database.reference(withPath: "activeRooms/\(roomId)").updateChildValues([
                "roomId": roomId,
                "lastActivityMs": nowMs,
            ])
            _ = try? await memberRef.setValue(true)
            _ = try? await memberRef.onDisconnectRemoveValue()
            await diagnostics.recordRTDBWrite(count: 2)
        } else {
            _ = try? await memberRef.cancelDisconnectOperations()
            _ = try? await memberRef.removeValue()
            await diagnostics.recordRTDBWrite()
        }
    }

    private func touchRTDBActivity(roomId: String) async {
        guard let database = try? await requireDatabase() else { return }
        let nowMs = await clockSync.estimatedServerTimeMs()
        _ = try? await database.reference(withPath: "activeRooms/\(roomId)/lastActivityMs").setValue(nowMs)
        await diagnostics.recordRTDBWrite()
    }

    private func handleRoomDocUpdate(
        roomId: String,
        room: MusicRoom,
        visibility: MusicRoomVisibility,
        moderationEnabled: Bool
    ) async {
        await diagnostics.recordFirestoreRead()
        var state = observedRooms[roomId] ?? MusicRoomLiveState(
            room: room,
            roomVisibility: visibility,
            moderationEnabled: moderationEnabled,
            members: room.members,
            messages: [],
            liveActivity: MusicRoomLiveActivity(roomId: roomId, activeSessionId: room.activeSessionId)
        )
        state.room = room
        state.roomVisibility = visibility
        state.moderationEnabled = moderationEnabled
        observedRooms[roomId] = state
        emitRoomState(roomId: roomId, state: state)
    }

    private func handleRoomMembersUpdate(roomId: String, members: [MusicRoomMember]) async {
        await diagnostics.recordFirestoreRead(count: Int64(members.count))
        guard var state = observedRooms[roomId] else { return }
        state.members = members
        observedRooms[roomId] = state
        emitRoomState(roomId: roomId, state: state)
    }

    private func handleRoomMessagesUpdate(roomId: String, messages: [SocialMessage]) async {
        await diagnostics.recordFirestoreRead(count: Int64(messages.count))
        guard var state = observedRooms[roomId] else { return }
        state.messages = messages
        observedRooms[roomId] = state
        emitRoomState(roomId: roomId, state: state)
    }

    private func handleLiveActivityUpdate(roomId: String, activity: MusicRoomLiveActivity) async {
        await diagnostics.recordRTDBRead()
        guard var state = observedRooms[roomId] else { return }
        state.liveActivity = activity
        observedRooms[roomId] = state
        emitRoomState(roomId: roomId, state: state)
    }

    private func emitRoomState(roomId: String, state: MusicRoomLiveState) {
        guard let continuations = roomContinuations[roomId] else { return }
        for continuation in continuations.values {
            continuation.yield(state)
        }
    }

    private func removeRoomContinuation(roomId: String, streamId: UUID) {
        roomContinuations[roomId]?.removeValue(forKey: streamId)
    }

    private func requireUser() async throws -> SocialAuthUser {
        try await MainActor.run {
            try authService.requireAuthenticatedUser(allowAnonymous: false)
        }
    }

    private func requireFirestore() async throws -> Firestore {
        try await MainActor.run {
            try bootstrap.firestore()
        }
    }

    private func requireDatabase() async throws -> Database {
        try await MainActor.run {
            try bootstrap.database()
        }
    }

    private static func listenerScope(for roomId: String) -> String {
        "room:\(roomId)"
    }
}
