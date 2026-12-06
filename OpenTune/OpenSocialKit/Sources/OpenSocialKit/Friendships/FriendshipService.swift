import Combine
import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// Manages bidirectional friendships, incoming/outgoing friend requests, mutual-friend lookup,
/// and block enforcement using scoped Firestore listeners and atomic Firestore transactions.
@MainActor
public final class FriendshipService: ObservableObject {
    @Published public private(set) var friendships: [Friendship] = []
    @Published public private(set) var incomingRequests: [FriendRequest] = []
    @Published public private(set) var outgoingRequests: [FriendRequest] = []

    /// O(1) lookup set of accepted friend UIDs.
    public var friendIds: Set<String> {
        Set(friendships.map(\.friendUserId))
    }

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let cacheManager: SocialCacheManager
    private let diagnostics: SocialDiagnostics
    private let moderationService: ModerationService?

    private static let friendshipsScope = "friendships:accepted"
    private static let incomingRequestsScope = "friendships:incoming"
    private static let outgoingRequestsScope = "friendships:outgoing"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        cacheManager: SocialCacheManager,
        diagnostics: SocialDiagnostics = .shared,
        moderationService: ModerationService? = nil
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.cacheManager = cacheManager
        self.diagnostics = diagnostics
        self.moderationService = moderationService
    }

    // MARK: - Scoped Observation

    /// Starts observing accepted friendships as well as pending incoming and outgoing friend requests.
    public func startObserving() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        await stopObserving()

        let uid = user.uid
        if let cached = await cacheManager.get([Friendship].self, forKey: friendsCacheKey(for: uid)) {
            self.friendships = filterBlockedFriendships(cached)
        }

        // 1. Accepted friendships under users/{uid}/friends
        let friendsQuery = firestore
            .collection("users")
            .document(uid)
            .collection("friends")
            .limit(to: SocialQueryLimits.maxFriendsQuery)

        let friendsReg = friendsQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Friendships listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let decoded: [Friendship] = docs.compactMap { doc in
                try? FirestoreCodableHelpers.decode(Friendship.self, from: doc)
            }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                let filtered = self.filterBlockedFriendships(decoded).sorted { $0.createdAt > $1.createdAt }
                self.friendships = filtered
                try? await self.cacheManager.set(filtered, forKey: self.friendsCacheKey(for: uid), ownerUserId: uid)
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.friendshipsScope, registration: friendsReg)

        // 2. Incoming pending friend requests
        let incomingQuery = firestore
            .collection("friendRequests")
            .whereField("toUserId", isEqualTo: uid)
            .whereField("status", isEqualTo: FriendRequestStatus.pending.rawValue)
            .limit(to: SocialQueryLimits.maxPageSize)

        let incomingReg = incomingQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Incoming friend requests listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let decoded: [FriendRequest] = docs.compactMap { try? FirestoreCodableHelpers.decode(FriendRequest.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                self.incomingRequests = self.filterBlockedRequests(decoded).sorted { $0.createdAt > $1.createdAt }
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.incomingRequestsScope, registration: incomingReg)

        // 3. Outgoing pending friend requests
        let outgoingQuery = firestore
            .collection("friendRequests")
            .whereField("fromUserId", isEqualTo: uid)
            .whereField("status", isEqualTo: FriendRequestStatus.pending.rawValue)
            .limit(to: SocialQueryLimits.maxPageSize)

        let outgoingReg = outgoingQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Outgoing friend requests listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let decoded: [FriendRequest] = docs.compactMap { try? FirestoreCodableHelpers.decode(FriendRequest.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                self.outgoingRequests = self.filterBlockedRequests(decoded).sorted { $0.createdAt > $1.createdAt }
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.outgoingRequestsScope, registration: outgoingReg)
    }

    /// Tears down all friendship and friend-request listeners.
    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.friendshipsScope)
        await listenerRegistry.removeScope(Self.incomingRequestsScope)
        await listenerRegistry.removeScope(Self.outgoingRequestsScope)
    }

    // MARK: - Friend Requests

    /// Sends a friend request to `targetUserId` after enforcing self-check, existing friendship, and blocks.
    @discardableResult
    public func sendFriendRequest(to targetUserId: String, message: String? = nil) async throws -> FriendRequest {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard targetUserId != user.uid else {
            throw SocialError.invalidPayload("You cannot send a friend request to yourself.")
        }
        try moderationService?.assertNotBlocked(targetUserId)

        if friendIds.contains(targetUserId) {
            throw SocialError.alreadyExists("You are already friends with this user.")
        }
        if outgoingRequests.contains(where: { $0.toUserId == targetUserId && $0.status == .pending }) {
            throw SocialError.alreadyExists("A pending friend request already exists.")
        }

        let firestore = try bootstrap.firestore()
        let requestId = Self.canonicalRequestId(from: user.uid, to: targetUserId)
        let now = Date()
        let request = FriendRequest(
            id: requestId,
            fromUserId: user.uid,
            toUserId: targetUserId,
            message: message?.trimmingCharacters(in: .whitespacesAndNewlines),
            status: .pending,
            createdAt: now,
            updatedAt: now
        )

        let encoded = try FirestoreCodableHelpers.encodeToDictionary(request)
        do {
            try await firestore.collection("friendRequests").document(requestId).setData(encoded, merge: false)
            await diagnostics.recordFirestoreWrite()
            return request
        } catch {
            throw mapError(error)
        }
    }

    /// Cancels an outgoing pending friend request.
    public func cancelFriendRequest(requestId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("friendRequests").document(requestId)

        do {
            let snapshot = try await ref.getDocument()
            await diagnostics.recordFirestoreRead()
            let existing = try FirestoreCodableHelpers.decode(FriendRequest.self, from: snapshot)
            guard existing.fromUserId == user.uid else {
                throw SocialError.permissionDenied("Only the sender can cancel this friend request.")
            }
            try await ref.updateData([
                "status": FriendRequestStatus.cancelled.rawValue,
                "updatedAt": FieldValue.serverTimestamp(),
            ])
            await diagnostics.recordFirestoreWrite()
        } catch {
            throw mapError(error)
        }
    }

    /// Accepts an incoming friend request atomically via a Firestore transaction.
    public func acceptFriendRequest(requestId: String) async throws {
        try await respondToFriendRequest(requestId: requestId, decision: .accepted)
    }

    /// Declines an incoming friend request atomically via a Firestore transaction.
    public func declineFriendRequest(requestId: String) async throws {
        try await respondToFriendRequest(requestId: requestId, decision: .declined)
    }

    // MARK: - Friendship Management

    /// Removes a bidirectional friendship with `friendUserId` directly in Firestore and RTDB.
    public func removeFriendship(with friendUserId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let pairId = Self.canonicalPairId(user.uid, friendUserId)

        let batch = firestore.batch()
        batch.deleteDocument(firestore.collection("friendships").document(pairId))
        batch.deleteDocument(
            firestore.collection("users").document(user.uid).collection("friends").document(friendUserId)
        )
        batch.deleteDocument(
            firestore.collection("users").document(friendUserId).collection("friends").document(user.uid)
        )

        do {
            try await batch.commit()
            await diagnostics.recordFirestoreWrite(count: 3)

            if let database = try? bootstrap.database() {
                _ = try? await database.reference(withPath: "allowedReaders/\(user.uid)/\(friendUserId)").removeValue()
                _ = try? await database.reference(withPath: "allowedReaders/\(friendUserId)/\(user.uid)").removeValue()
            }

            friendships.removeAll { $0.friendUserId == friendUserId }
            try? await cacheManager.set(friendships, forKey: friendsCacheKey(for: user.uid), ownerUserId: user.uid)
        } catch {
            throw mapError(error)
        }
    }

    /// Updates favorite flag or nickname on the current user's local friendship edge.
    public func updateFriendshipMetadata(
        friendUserId: String,
        isFavorite: Bool? = nil,
        nickname: String? = nil
    ) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()

        var updates: [String: Any] = [:]
        if let isFavorite {
            updates["isFavorite"] = isFavorite
        }
        if let nickname {
            updates["nickname"] = nickname
        }
        guard !updates.isEmpty else { return }

        do {
            try await firestore
                .collection("users")
                .document(user.uid)
                .collection("friends")
                .document(friendUserId)
                .updateData(updates)
            await diagnostics.recordFirestoreWrite()
        } catch {
            throw mapError(error)
        }
    }

    /// Computes mutual friend UIDs between the current user and `otherUserId`.
    public func mutualFriendIds(with otherUserId: String) async throws -> [String] {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        try moderationService?.assertNotBlocked(otherUserId)

        let myFriendIds = friendIds
        guard !myFriendIds.isEmpty else { return [] }

        let firestore = try bootstrap.firestore()
        do {
            let snapshot = try await firestore
                .collection("users")
                .document(otherUserId)
                .collection("friends")
                .limit(to: SocialQueryLimits.maxFriendsQuery)
                .getDocuments()
            await diagnostics.recordFirestoreRead(count: Int64(max(1, snapshot.documents.count)))

            let otherFriendIds = Set(snapshot.documents.map(\.documentID))
            let blocked = moderationService?.blockedUserIds ?? []
            return Array(myFriendIds.intersection(otherFriendIds).subtracting(blocked)).sorted()
        } catch {
            throw mapError(error)
        }
    }

    /// Returns true if `userId` is in the current user's accepted friend set.
    public func isFriend(_ userId: String) -> Bool {
        friendIds.contains(userId)
    }

    // MARK: - Private

    private func respondToFriendRequest(requestId: String, decision: FriendRequestStatus) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        if let request = incomingRequests.first(where: { $0.id == requestId }) {
            try moderationService?.assertNotBlocked(request.fromUserId)
        }

        let firestore = try bootstrap.firestore()
        let uid = user.uid
        let now = Date()

        do {
            let senderUserId = try await Self.runFriendRequestTransaction(
                firestore: firestore,
                requestId: requestId,
                uid: uid,
                decision: decision,
                now: now
            )

            await diagnostics.recordFirestoreWrite(count: decision == .accepted ? 4 : 1)

            if decision == .accepted, let fromUserId = senderUserId, !fromUserId.isEmpty {
                if let database = try? bootstrap.database() {
                    _ = try? await database.reference(withPath: "allowedReaders/\(uid)/\(fromUserId)").setValue(true)
                    _ = try? await database.reference(withPath: "allowedReaders/\(fromUserId)/\(uid)").setValue(true)
                }

                let notification = SocialNotificationItem(
                    recipientUserId: fromUserId,
                    actorUserId: uid,
                    category: .friendAccepted,
                    title: "Friend Request Accepted",
                    body: "\(user.displayName ?? "Someone") accepted your friend request.",
                    targetId: uid,
                    createdAt: now
                )
                if let encoded = try? FirestoreCodableHelpers.encodeToDictionary(notification) {
                    try? await firestore
                        .collection("notifications")
                        .document(fromUserId)
                        .collection("items")
                        .document(notification.id)
                        .setData(encoded)
                }
            }
        } catch {
            let nsError = error as NSError
            if nsError.domain == "OpenSocialKit.FriendRequest" {
                switch nsError.code {
                case 404:
                    throw SocialError.notFound(nsError.localizedDescription)
                case 403:
                    throw SocialError.permissionDenied(nsError.localizedDescription)
                case 409:
                    throw SocialError.alreadyExists(nsError.localizedDescription)
                default:
                    break
                }
            }
            throw mapError(error)
        }
    }

    private func filterBlockedFriendships(_ list: [Friendship]) -> [Friendship] {
        guard let blocked = moderationService?.blockedUserIds, !blocked.isEmpty else { return list }
        return list.filter { !blocked.contains($0.friendUserId) }
    }

    private func filterBlockedRequests(_ list: [FriendRequest]) -> [FriendRequest] {
        guard let blocked = moderationService?.blockedUserIds, !blocked.isEmpty else { return list }
        return list.filter { !blocked.contains($0.fromUserId) && !blocked.contains($0.toUserId) }
    }

    private static func canonicalRequestId(from fromUserId: String, to toUserId: String) -> String {
        "\(fromUserId)__\(toUserId)"
    }

    nonisolated private static func canonicalPairId(_ a: String, _ b: String) -> String {
        [a, b].sorted().joined(separator: "_")
    }

    nonisolated private static func runFriendRequestTransaction(
        firestore: Firestore,
        requestId: String,
        uid: String,
        decision: FriendRequestStatus,
        now: Date
    ) async throws -> String? {
        let requestRef = firestore.collection("friendRequests").document(requestId)
        let result = try await firestore.runTransaction { transaction, errorPointer -> Any? in
            do {
                let snap = try transaction.getDocument(requestRef)
                guard snap.exists, let data = snap.data() else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.FriendRequest",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Friend request not found."]
                    )
                    return nil
                }
                let fromUserId = data["fromUserId"] as? String ?? ""
                let toUserId = data["toUserId"] as? String ?? ""
                let statusRaw = data["status"] as? String ?? ""

                guard toUserId == uid else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.FriendRequest",
                        code: 403,
                        userInfo: [NSLocalizedDescriptionKey: "Only the recipient can respond to this friend request."]
                    )
                    return nil
                }
                guard statusRaw == FriendRequestStatus.pending.rawValue else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.FriendRequest",
                        code: 409,
                        userInfo: [NSLocalizedDescriptionKey: "Friend request is no longer pending."]
                    )
                    return nil
                }

                transaction.updateData([
                    "status": decision.rawValue,
                    "updatedAt": FieldValue.serverTimestamp(),
                ], forDocument: requestRef)

                if decision == .accepted, !fromUserId.isEmpty {
                    let pairId = Self.canonicalPairId(uid, fromUserId)
                    let sortedUsers = [uid, fromUserId].sorted()
                    let timestamp = Timestamp(date: now)

                    transaction.setData([
                        "id": pairId,
                        "users": sortedUsers,
                        "createdAt": timestamp,
                        "schemaVersion": Friendship.currentSchemaVersion,
                    ], forDocument: firestore.collection("friendships").document(pairId))

                    let myEdgeRef = firestore.collection("users").document(uid)
                        .collection("friends").document(fromUserId)
                    transaction.setData([
                        "id": fromUserId,
                        "userId": uid,
                        "friendUserId": fromUserId,
                        "createdAt": timestamp,
                        "isFavorite": false,
                        "schemaVersion": Friendship.currentSchemaVersion,
                    ], forDocument: myEdgeRef)

                    let theirEdgeRef = firestore.collection("users").document(fromUserId)
                        .collection("friends").document(uid)
                    transaction.setData([
                        "id": uid,
                        "userId": fromUserId,
                        "friendUserId": uid,
                        "createdAt": timestamp,
                        "isFavorite": false,
                        "schemaVersion": Friendship.currentSchemaVersion,
                    ], forDocument: theirEdgeRef)
                }

                return fromUserId
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
        }
        return result as? String
    }

    private func friendsCacheKey(for uid: String) -> String {
        "friendships.accepted.\(uid)"
    }

    private func mapError(_ error: Error) -> SocialError {
        if let social = error as? SocialError { return social }
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain,
           let code = FirestoreErrorCode.Code(rawValue: nsError.code) {
            switch code {
            case .permissionDenied:
                return .permissionDenied(nsError.localizedDescription)
            case .notFound:
                return .notFound(nsError.localizedDescription)
            case .alreadyExists:
                return .alreadyExists(nsError.localizedDescription)
            case .resourceExhausted:
                return .rateLimited(retryAfterSeconds: nil)
            case .unavailable, .deadlineExceeded:
                return .networkUnavailable
            default:
                break
            }
        }
        return .backendError(code: String(nsError.code), message: SocialLogger.redact(text: nsError.localizedDescription))
    }
}
