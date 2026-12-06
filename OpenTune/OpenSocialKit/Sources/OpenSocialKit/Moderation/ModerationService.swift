import Combine
import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// Manages user blocking (direct Firestore + RTDB cleanup + local cache), moderation reporting
/// (direct Firestore write), and consistent block filtering across all social surfaces.
@MainActor
public final class ModerationService: ObservableObject {
    @Published public private(set) var blockedUsers: [BlockedUserRecord] = []
    @Published public private(set) var blockedUserIds: Set<String> = []

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let cacheManager: SocialCacheManager
    private let diagnostics: SocialDiagnostics

    private static let listenerScope = "moderation:blocks"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        cacheManager: SocialCacheManager,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.cacheManager = cacheManager
        self.diagnostics = diagnostics
    }

    // MARK: - Block Observation & Lookup

    /// Loads cached blocked IDs and starts observing `users/{uid}/blocks`.
    public func observeBlockedUsers() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: true)
        let firestore = try bootstrap.firestore()
        await listenerRegistry.removeScope(Self.listenerScope)

        if let cached = await cacheManager.get([BlockedUserRecord].self, forKey: cacheKey(for: user.uid)) {
            applyBlockedRecords(cached)
        }

        let uid = user.uid
        let query = firestore
            .collection("users")
            .document(uid)
            .collection("blocks")
            .limit(to: SocialQueryLimits.maxFriendsQuery)

        let registration = query.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Blocks listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let documents = snapshot?.documents else { return }
            let records: [BlockedUserRecord] = documents.compactMap { doc in
                if let decoded = try? FirestoreCodableHelpers.decode(BlockedUserRecord.self, from: doc) {
                    return decoded
                }
                return BlockedUserRecord(blockedUserId: doc.documentID)
            }
            let readCount = Int64(max(1, documents.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: readCount)
                self.applyBlockedRecords(records)
                try? await self.cacheManager.set(records, forKey: self.cacheKey(for: uid), ownerUserId: uid)
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: Self.listenerScope, registration: registration)
    }

    /// Stops observing the block list.
    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.listenerScope)
    }

    /// Returns true if `userId` is currently blocked by the active user.
    public func isBlocked(_ userId: String) -> Bool {
        blockedUserIds.contains(userId)
    }

    /// Throws `SocialError.blocked(userId:)` if `userId` is blocked.
    public func assertNotBlocked(_ userId: String) throws {
        if blockedUserIds.contains(userId) {
            throw SocialError.blocked(userId: userId)
        }
    }

    // MARK: - Block / Unblock

    /// Blocks `targetUserId` via a Firestore batch, removes any friendship & RTDB allowedReaders,
    /// purges their cached data, and updates the local block cache.
    public func blockUser(_ targetUserId: String, reason: String? = nil) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard targetUserId != user.uid else {
            throw SocialError.invalidPayload("You cannot block yourself.")
        }

        let firestore = try bootstrap.firestore()
        let now = Date()
        let record = BlockedUserRecord(blockedUserId: targetUserId, blockedAt: now, reason: reason)
        let encodedRecord = try FirestoreCodableHelpers.encodeToDictionary(record)
        let pairId = [user.uid, targetUserId].sorted().joined(separator: "_")

        let batch = firestore.batch()
        batch.setData(
            encodedRecord,
            forDocument: firestore.collection("blocks").document(user.uid).collection("users").document(targetUserId)
        )
        batch.setData(
            encodedRecord,
            forDocument: firestore.collection("users").document(user.uid).collection("blocks").document(targetUserId)
        )
        batch.deleteDocument(firestore.collection("friendships").document(pairId))
        batch.deleteDocument(
            firestore.collection("users").document(user.uid).collection("friends").document(targetUserId)
        )
        batch.deleteDocument(
            firestore.collection("users").document(targetUserId).collection("friends").document(user.uid)
        )

        do {
            try await batch.commit()
            await diagnostics.recordFirestoreWrite(count: 5)

            if let database = try? bootstrap.database() {
                _ = try? await database.reference(withPath: "allowedReaders/\(user.uid)/\(targetUserId)").removeValue()
                _ = try? await database.reference(withPath: "allowedReaders/\(targetUserId)/\(user.uid)").removeValue()
            }

            var updated = blockedUsers.filter { $0.blockedUserId != targetUserId }
            updated.append(record)
            applyBlockedRecords(updated)

            await cacheManager.purgeEntries(forUserId: targetUserId)
            try? await cacheManager.set(updated, forKey: cacheKey(for: user.uid), ownerUserId: user.uid)
        } catch {
            throw mapError(error)
        }
    }

    /// Unblocks `targetUserId` via a Firestore batch and updates the local block cache.
    public func unblockUser(_ targetUserId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()

        let batch = firestore.batch()
        batch.deleteDocument(
            firestore.collection("blocks").document(user.uid).collection("users").document(targetUserId)
        )
        batch.deleteDocument(
            firestore.collection("users").document(user.uid).collection("blocks").document(targetUserId)
        )

        do {
            try await batch.commit()
            await diagnostics.recordFirestoreWrite(count: 2)

            let updated = blockedUsers.filter { $0.blockedUserId != targetUserId }
            applyBlockedRecords(updated)
            try? await cacheManager.set(updated, forKey: cacheKey(for: user.uid), ownerUserId: user.uid)
        } catch {
            throw mapError(error)
        }
    }

    // MARK: - Reporting

    /// Submits an abuse/harassment/spam report directly to Firestore `reports/{reportId}`.
    @discardableResult
    public func submitReport(
        targetType: ModerationReport.TargetType,
        targetId: String,
        reason: ModerationReport.Reason,
        details: String? = nil
    ) async throws -> ModerationReport {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let trimmedTarget = targetId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else {
            throw SocialError.invalidPayload("Report target ID cannot be empty.")
        }

        let firestore = try bootstrap.firestore()
        let reportId = UUID().uuidString
        let now = Date()
        let report = ModerationReport(
            id: reportId,
            reporterUserId: user.uid,
            targetType: targetType,
            targetId: trimmedTarget,
            reason: reason,
            details: details,
            createdAt: now
        )

        var payload: [String: Any] = [
            "id": reportId,
            "reporterID": user.uid,
            "reporterUserId": user.uid,
            "targetType": targetType.rawValue,
            "targetId": trimmedTarget,
            "reason": reason.rawValue,
            "createdAt": Timestamp(date: now),
            "schemaVersion": ModerationReport.currentSchemaVersion,
        ]
        if let details, !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["details"] = details
        }

        do {
            try await firestore.collection("reports").document(reportId).setData(payload)
            await diagnostics.recordFirestoreWrite()
            return report
        } catch {
            throw mapError(error)
        }
    }

    // MARK: - Cross-Surface Block Filtering Helpers

    public func filterProfiles(_ profiles: [SocialUserProfile]) -> [SocialUserProfile] {
        guard !blockedUserIds.isEmpty else { return profiles }
        return profiles.filter { !blockedUserIds.contains($0.id) }
    }

    public func filterMessages(_ messages: [SocialMessage]) -> [SocialMessage] {
        guard !blockedUserIds.isEmpty else { return messages }
        return messages.filter { !blockedUserIds.contains($0.senderId) }
    }

    public func filterSessionParticipants(_ participants: [SessionParticipant]) -> [SessionParticipant] {
        guard !blockedUserIds.isEmpty else { return participants }
        return participants.filter { !blockedUserIds.contains($0.userId) }
    }

    public func filterRoomMembers(_ members: [MusicRoomMember]) -> [MusicRoomMember] {
        guard !blockedUserIds.isEmpty else { return members }
        return members.filter { !blockedUserIds.contains($0.userId) }
    }

    public func filterNearbyPeers(_ peers: [NearbyPeer]) -> [NearbyPeer] {
        guard !blockedUserIds.isEmpty else { return peers }
        return peers.filter { peer in
            guard let userId = peer.userId else { return true }
            return !blockedUserIds.contains(userId)
        }
    }

    public func filterInvitations(_ invitations: [SocialInvitation]) -> [SocialInvitation] {
        guard !blockedUserIds.isEmpty else { return invitations }
        return invitations.filter { !blockedUserIds.contains($0.inviterUserId) }
    }

    // MARK: - Private

    internal func applyBlockedRecords(_ records: [BlockedUserRecord]) {
        self.blockedUsers = records.sorted { $0.blockedAt > $1.blockedAt }
        self.blockedUserIds = Set(records.map(\.blockedUserId))
    }

    private func cacheKey(for uid: String) -> String {
        "moderation.blocks.\(uid)"
    }

    private func mapError(_ error: Error) -> SocialError {
        if let social = error as? SocialError { return social }
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain,
           let code = FirestoreErrorCode.Code(rawValue: nsError.code) {
            switch code {
            case .permissionDenied:
                return .permissionDenied(nsError.localizedDescription)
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
