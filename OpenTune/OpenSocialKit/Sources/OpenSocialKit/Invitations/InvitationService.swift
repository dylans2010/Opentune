import Combine
import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// Result returned when an invitation is successfully redeemed via `redeemInvitation`.
public struct RedeemedInvitationResult: Sendable, Hashable {
    public var invitationId: String
    public var kind: InvitationKind
    public var targetId: String
    public var targetTitle: String

    public init(invitationId: String, kind: InvitationKind, targetId: String, targetTitle: String) {
        self.invitationId = invitationId
        self.kind = kind
        self.targetId = targetId
        self.targetTitle = targetTitle
    }
}

/// Manages creating, redeeming, revoking, declining, and observing social invitations across
/// Shared Playlists, Blends, Music Rooms, Collaborative Playlists, and Group Discovery.
@MainActor
public final class InvitationService: ObservableObject {
    @Published public private(set) var incomingInvitations: [SocialInvitation] = []
    @Published public private(set) var outgoingInvitations: [SocialInvitation] = []

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let localStore: SocialLocalStore
    private let diagnostics: SocialDiagnostics
    private let moderationService: ModerationService?
    private let deepLinkParser: SocialDeepLinkParser

    private static let incomingScope = "invitations:incoming"
    private static let outgoingScope = "invitations:outgoing"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        localStore: SocialLocalStore,
        diagnostics: SocialDiagnostics = .shared,
        moderationService: ModerationService? = nil,
        deepLinkParser: SocialDeepLinkParser = SocialDeepLinkParser()
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.localStore = localStore
        self.diagnostics = diagnostics
        self.moderationService = moderationService
        self.deepLinkParser = deepLinkParser
    }

    // MARK: - Observe Invitations

    /// Observes pending incoming and outgoing invitations, filtering out expired and blocked items.
    public func observeInvitations() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        await stopObserving()

        let uid = user.uid
        if let cached = try? await localStore.loadPendingInvitations(for: uid) {
            self.incomingInvitations = filterActive(cached)
        }

        let incomingQuery = firestore
            .collection("invitations")
            .whereField("inviteeUserId", isEqualTo: uid)
            .whereField("status", isEqualTo: InvitationStatus.pending.rawValue)
            .order(by: "createdAt", descending: true)
            .limit(to: SocialQueryLimits.maxPageSize)

        let incomingReg = incomingQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Incoming invitations listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let decoded = docs.compactMap { try? FirestoreCodableHelpers.decode(SocialInvitation.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                let active = self.filterActive(decoded)
                self.incomingInvitations = active
                try? await self.localStore.savePendingInvitations(active, for: uid)
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.incomingScope, registration: incomingReg)

        let outgoingQuery = firestore
            .collection("invitations")
            .whereField("inviterUserId", isEqualTo: uid)
            .whereField("status", isEqualTo: InvitationStatus.pending.rawValue)
            .order(by: "createdAt", descending: true)
            .limit(to: SocialQueryLimits.maxPageSize)

        let outgoingReg = outgoingQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Outgoing invitations listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let decoded = docs.compactMap { try? FirestoreCodableHelpers.decode(SocialInvitation.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                self.outgoingInvitations = self.filterActive(decoded)
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.outgoingScope, registration: outgoingReg)
    }

    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.incomingScope)
        await listenerRegistry.removeScope(Self.outgoingScope)
    }

    // MARK: - Create / Redeem / Revoke / Decline

    /// Creates a new invitation directly in Firestore (`invitations/{token}`).
    /// Pass `inviteeUserId: nil` to generate a shareable link-based invitation.
    @discardableResult
    public func createInvitation(
        kind: InvitationKind,
        targetId: String,
        targetTitle: String,
        inviteeUserId: String? = nil,
        expiresInSeconds: TimeInterval = 7 * 86_400
    ) async throws -> SocialInvitation {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        if let inviteeUserId {
            try moderationService?.assertNotBlocked(inviteeUserId)
        }

        let firestore = try bootstrap.firestore()
        let now = Date()
        let expiresAt = now.addingTimeInterval(max(60, expiresInSeconds))
        let token = UsernameValidator.generateOpaqueToken()

        let invitation = SocialInvitation(
            id: token,
            kind: kind,
            targetId: targetId,
            targetTitle: targetTitle,
            inviterUserId: user.uid,
            inviteeUserId: inviteeUserId,
            token: token,
            status: .pending,
            createdAt: now,
            expiresAt: expiresAt
        )

        let encoded = try FirestoreCodableHelpers.encodeToDictionary(invitation)
        do {
            try await firestore.collection("invitations").document(token).setData(encoded)
            await diagnostics.recordFirestoreWrite()

            if let inviteeUserId, !inviteeUserId.isEmpty {
                let notification = SocialNotificationItem(
                    recipientUserId: inviteeUserId,
                    actorUserId: user.uid,
                    category: .invitation,
                    title: "New Invitation",
                    body: "\(user.displayName ?? "Someone") invited you to \(targetTitle).",
                    targetId: targetId,
                    createdAt: now
                )
                if let notifData = try? FirestoreCodableHelpers.encodeToDictionary(notification) {
                    try? await firestore
                        .collection("notifications")
                        .document(inviteeUserId)
                        .collection("items")
                        .document(notification.id)
                        .setData(notifData)
                }
            }

            return invitation
        } catch {
            throw mapError(error)
        }
    }

    /// Redeems an invitation by ID or opaque token directly in Firestore/RTDB (Spark plan).
    @discardableResult
    public func redeemInvitation(
        invitationId: String? = nil,
        token: String? = nil
    ) async throws -> RedeemedInvitationResult {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let lookupId: String
        if let token, !token.isEmpty {
            lookupId = token
        } else if let invitationId, !invitationId.isEmpty {
            lookupId = invitationId
        } else {
            throw SocialError.invalidPayload("Either invitationId or token must be provided.")
        }

        let firestore = try bootstrap.firestore()
        let now = Date()

        do {
            var docRef = firestore.collection("invitations").document(lookupId)
            var snap = try await docRef.getDocument()
            await diagnostics.recordFirestoreRead()

            if !snap.exists, let token, !token.isEmpty {
                let querySnap = try await firestore
                    .collection("invitations")
                    .whereField("token", isEqualTo: token)
                    .limit(to: 1)
                    .getDocuments()
                await diagnostics.recordFirestoreRead()
                if let found = querySnap.documents.first {
                    docRef = found.reference
                    snap = found
                }
            }

            guard snap.exists else {
                throw SocialError.notFound("Invitation was not found.")
            }

            let invitation = try FirestoreCodableHelpers.decode(SocialInvitation.self, from: snap)
            let rawStatus = snap.data()?["status"] as? String ?? invitation.status.rawValue
            guard rawStatus == InvitationStatus.pending.rawValue else {
                throw SocialError.sessionExpired("This invitation is expired or no longer valid.")
            }
            if let expiresAt = invitation.expiresAt, expiresAt <= now {
                throw SocialError.sessionExpired("This invitation has expired.")
            }
            if let invitee = invitation.inviteeUserId, !invitee.isEmpty, invitee != user.uid {
                throw SocialError.permissionDenied("This invitation was issued for another user.")
            }

            try await docRef.updateData([
                "status": "redeemed",
                "redeemedByUserId": user.uid,
                "redeemedAt": FieldValue.serverTimestamp(),
            ])
            await diagnostics.recordFirestoreWrite()

            try await grantMembership(for: invitation, to: user.uid, firestore: firestore, now: now)

            return RedeemedInvitationResult(
                invitationId: invitation.id,
                kind: invitation.kind,
                targetId: invitation.targetId,
                targetTitle: invitation.targetTitle
            )
        } catch {
            throw mapError(error)
        }
    }

    /// Revokes an outgoing invitation directly in Firestore.
    public func revokeInvitation(invitationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("invitations").document(invitationId)

        do {
            let snap = try await ref.getDocument()
            await diagnostics.recordFirestoreRead()
            guard snap.exists else {
                throw SocialError.notFound("Invitation was not found.")
            }
            let existing = try FirestoreCodableHelpers.decode(SocialInvitation.self, from: snap)
            guard existing.inviterUserId == user.uid else {
                throw SocialError.permissionDenied("Only the inviter can revoke this invitation.")
            }

            try await ref.updateData([
                "status": InvitationStatus.revoked.rawValue,
            ])
            await diagnostics.recordFirestoreWrite()
            outgoingInvitations.removeAll { $0.id == invitationId }
        } catch {
            throw mapError(error)
        }
    }

    /// Declines an incoming invitation targeted at the signed-in user.
    public func declineInvitation(invitationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("invitations").document(invitationId)

        let snap = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        let existing = try FirestoreCodableHelpers.decode(SocialInvitation.self, from: snap)
        guard existing.inviteeUserId == user.uid else {
            throw SocialError.permissionDenied("Only the invited user can decline this invitation.")
        }

        try await ref.updateData([
            "status": InvitationStatus.declined.rawValue,
        ])
        await diagnostics.recordFirestoreWrite()
        incomingInvitations.removeAll { $0.id == invitationId }
    }

    /// Builds a Universal Link URL for an invitation carrying an opaque token.
    public func universalLink(for invitation: SocialInvitation) -> URL? {
        guard let token = invitation.token, !token.isEmpty else { return nil }
        return deepLinkParser.universalLink(for: .invitation(token: token))
    }

    /// Removes expired or non-pending invitations and blocked inviters from a list.
    public func filterActive(_ invitations: [SocialInvitation], now: Date = Date()) -> [SocialInvitation] {
        let notBlocked = moderationService?.filterInvitations(invitations) ?? invitations
        return notBlocked.filter { invitation in
            guard invitation.status == .pending else { return false }
            if let expiresAt = invitation.expiresAt, expiresAt <= now {
                return false
            }
            return true
        }
    }

    // MARK: - Private

    private func grantMembership(
        for invitation: SocialInvitation,
        to uid: String,
        firestore: Firestore,
        now: Date
    ) async throws {
        let timestamp = Timestamp(date: now)
        switch invitation.kind {
        case .collaborativePlaylist:
            let playlistRef = firestore.collection("playlists").document(invitation.targetId)
            let batch = firestore.batch()
            batch.setData([
                "userId": uid,
                "role": CollaboratorRole.editor.rawValue,
                "addedByUserId": invitation.inviterUserId,
                "joinedAt": timestamp,
                "schemaVersion": CollaboratorRecord.currentSchemaVersion,
            ], forDocument: playlistRef.collection("collaborators").document(uid), merge: true)
            batch.setData([
                "collaboratorIds": FieldValue.arrayUnion([uid]),
                "updatedAt": timestamp,
            ], forDocument: playlistRef, merge: true)
            try await batch.commit()
            await diagnostics.recordFirestoreWrite(count: 2)

        case .musicRoom:
            let roomRef = firestore.collection("rooms").document(invitation.targetId)
            let batch = firestore.batch()
            batch.setData([
                "userId": uid,
                "role": MusicRoomRole.member.rawValue,
                "joinedAt": timestamp,
                "schemaVersion": MusicRoomMember.currentSchemaVersion,
            ], forDocument: roomRef.collection("members").document(uid), merge: true)
            batch.setData([
                "memberIds": FieldValue.arrayUnion([uid]),
                "updatedAt": timestamp,
            ], forDocument: roomRef, merge: true)
            try await batch.commit()
            await diagnostics.recordFirestoreWrite(count: 2)

        case .blend:
            let blendRef = firestore.collection("blends").document(invitation.targetId)
            try await blendRef.setData([
                "participantIds": FieldValue.arrayUnion([uid]),
                "updatedAt": timestamp,
            ], merge: true)
            await diagnostics.recordFirestoreWrite()

        case .listeningSession, .groupDiscovery:
            if let database = try? bootstrap.database() {
                let participantRef = database.reference(
                    withPath: "sessions/\(invitation.targetId)/participants/\(uid)"
                )
                try await participantRef.setValue([
                    "userId": uid,
                    "joinedAtMs": Int64(now.timeIntervalSince1970 * 1000),
                    "isConnected": true,
                ])
                await diagnostics.recordRTDBWrite()
            }
        }
    }

    private func mapError(_ error: Error) -> SocialError {
        if let social = error as? SocialError { return social }
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain,
           let code = FirestoreErrorCode.Code(rawValue: nsError.code) {
            switch code {
            case .notFound:
                return .notFound("Invitation was not found.")
            case .failedPrecondition:
                return .sessionExpired("This invitation is expired or no longer valid.")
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
