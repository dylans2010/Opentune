import Foundation
@preconcurrency import FirebaseFirestore

@MainActor
public final class UserDiscoveryService {
    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let diagnostics: SocialDiagnostics
    private let moderationService: ModerationService?
    private let friendshipService: FriendshipService?

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        diagnostics: SocialDiagnostics = .shared,
        moderationService: ModerationService? = nil,
        friendshipService: FriendshipService? = nil
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.diagnostics = diagnostics
        self.moderationService = moderationService
        self.friendshipService = friendshipService
    }

    public func searchUsers(
        query rawQuery: String,
        limit: Int = SocialQueryLimits.maxSearchResults
    ) async throws -> [SocialUserProfile] {
        let normalized = UsernameValidator.normalize(rawQuery)
        guard !normalized.isEmpty else { return [] }

        let boundedLimit = max(1, min(limit, SocialQueryLimits.maxSearchResults))
        let firestore = try bootstrap.firestore()
        let endBound = normalized + "\u{f8ff}"

        let usernameSnapshot = try await firestore
            .collection("usernames")
            .whereField(FieldPath.documentID(), isGreaterThanOrEqualTo: normalized)
            .whereField(FieldPath.documentID(), isLessThanOrEqualTo: endBound)
            .limit(to: boundedLimit)
            .getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(max(1, usernameSnapshot.documents.count)))

        let viewerId = authService.currentUser?.uid
        let friendIds = friendshipService?.friendIds ?? []
        let blockedIds = moderationService?.blockedUserIds ?? []

        let candidateUserIds: [String] = usernameSnapshot.documents.compactMap { doc in
            guard let uid = Self.uid(in: doc.data()), !uid.isEmpty else { return nil }
            if blockedIds.contains(uid) { return nil }
            return uid
        }

        if !candidateUserIds.isEmpty {
            return try await fetchPermittedProfiles(
                userIds: candidateUserIds,
                viewerId: viewerId,
                friendIds: friendIds,
                blockedIds: blockedIds,
                firestore: firestore
            )
        }

        let usersSnapshot = try await firestore
            .collection("users")
            .whereField("username", isGreaterThanOrEqualTo: normalized)
            .whereField("username", isLessThanOrEqualTo: endBound)
            .limit(to: boundedLimit)
            .getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(max(1, usersSnapshot.documents.count)))

        return usersSnapshot.documents.compactMap { doc -> SocialUserProfile? in
            guard let profile = try? FirestoreCodableHelpers.decode(SocialUserProfile.self, from: doc) else {
                return nil
            }
            let isFriend = friendIds.contains(profile.id)
            let isBlocked = blockedIds.contains(profile.id)
            guard PrivacyService.canViewProfile(target: profile, viewerId: viewerId, isFriend: isFriend, isBlocked: isBlocked) else {
                return nil
            }
            return profile
        }
    }

    public func lookupExactUsername(_ rawUsername: String) async throws -> SocialUserProfile? {
        let normalized = UsernameValidator.normalize(rawUsername)
        guard !normalized.isEmpty else { return nil }

        let firestore = try bootstrap.firestore()
        let viewerId = authService.currentUser?.uid
        let friendIds = friendshipService?.friendIds ?? []
        let blockedIds = moderationService?.blockedUserIds ?? []

        let usernameDoc = try await firestore.collection("usernames").document(normalized).getDocument()
        await diagnostics.recordFirestoreRead()

        let resolvedUid: String?
        if usernameDoc.exists, let uid = usernameDoc.data().flatMap(Self.uid(in:)), !uid.isEmpty {
            resolvedUid = uid
        } else {
            let querySnap = try await firestore
                .collection("users")
                .whereField("username", isEqualTo: normalized)
                .limit(to: 1)
                .getDocuments()
            await diagnostics.recordFirestoreRead()
            resolvedUid = querySnap.documents.first?.documentID
        }

        guard let targetUid = resolvedUid else { return nil }
        if viewerId != targetUid, blockedIds.contains(targetUid) {
            return nil
        }

        let userSnap = try await firestore.collection("users").document(targetUid).getDocument()
        await diagnostics.recordFirestoreRead()
        guard userSnap.exists,
              let profile = try? FirestoreCodableHelpers.decode(SocialUserProfile.self, from: userSnap) else {
            return nil
        }

        let isFriend = friendIds.contains(profile.id)
        let isBlocked = (viewerId != profile.id) && blockedIds.contains(profile.id)
        guard PrivacyService.canViewProfile(target: profile, viewerId: viewerId, isFriend: isFriend, isBlocked: isBlocked) else {
            return nil
        }
        return profile
    }

    private nonisolated static func uid(in data: [String: Any]) -> String? {
        (data["uid"] as? String) ?? (data["userId"] as? String)
    }

    private func fetchPermittedProfiles(
        userIds: [String],
        viewerId: String?,
        friendIds: Set<String>,
        blockedIds: Set<String>,
        firestore: Firestore
    ) async throws -> [SocialUserProfile] {
        var profiles: [SocialUserProfile] = []
        for chunk in FirestoreCodableHelpers.chunkedForInQuery(Array(Set(userIds))) {
            let snapshot = try await firestore
                .collection("users")
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()
            await diagnostics.recordFirestoreRead(count: Int64(max(1, snapshot.documents.count)))

            for doc in snapshot.documents {
                guard let profile = try? FirestoreCodableHelpers.decode(SocialUserProfile.self, from: doc) else {
                    continue
                }
                let isFriend = friendIds.contains(profile.id)
                let isBlocked = (viewerId != profile.id) && blockedIds.contains(profile.id)
                if PrivacyService.canViewProfile(target: profile, viewerId: viewerId, isFriend: isFriend, isBlocked: isBlocked) {
                    profiles.append(profile)
                }
            }
        }
        return profiles.sorted { $0.username < $1.username }
    }
}
