import Combine
import Foundation
@preconcurrency import FirebaseFirestore

/// Visibility levels for shared playlists stored in Firestore.
public enum PlaylistShareVisibility: String, Codable, Sendable, Hashable, CaseIterable {
    case `public`
    case friendsOnly
    case unlisted
    case `private`
}

/// Opaque revocable and optionally expiring share token for a shared playlist.
public struct PlaylistShareToken: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { token }
    public var token: String
    public var playlistId: String
    public var createdByUserId: String
    public var createdAt: Date
    public var expiresAt: Date?
    public var isRevoked: Bool
    public var schemaVersion: Int

    public init(
        token: String = UsernameValidator.generateOpaqueToken(),
        playlistId: String,
        createdByUserId: String,
        createdAt: Date = Date(),
        expiresAt: Date? = nil,
        isRevoked: Bool = false,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.token = token
        self.playlistId = playlistId
        self.createdByUserId = createdByUserId
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isRevoked = isRevoked
        self.schemaVersion = schemaVersion
    }

    public var isValidNow: Bool {
        if isRevoked { return false }
        if let expiresAt, expiresAt <= Date() { return false }
        return true
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.token = try c.decode(String.self, forKey: .token)
        self.playlistId = try c.decode(String.self, forKey: .playlistId)
        self.createdByUserId = try c.decodeIfPresent(String.self, forKey: .createdByUserId) ?? ""
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        self.isRevoked = try c.decodeIfPresent(Bool.self, forKey: .isRevoked) ?? false
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Shared playlist document persisted in Firestore (`sharedPlaylists/{playlistId}`).
public struct SharedPlaylistRecord: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String
    public var ownerUserId: String
    public var sourceLocalPlaylistId: String?
    public var title: String
    public var description: String?
    public var artworkURL: URL?
    public var visibility: PlaylistShareVisibility
    public var tracks: [SocialTrackRef]
    public var followerIds: [String]
    public var activeShareToken: String?
    public var shareTokenExpiresAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        ownerUserId: String,
        sourceLocalPlaylistId: String? = nil,
        title: String,
        description: String? = nil,
        artworkURL: URL? = nil,
        visibility: PlaylistShareVisibility = .friendsOnly,
        tracks: [SocialTrackRef] = [],
        followerIds: [String] = [],
        activeShareToken: String? = nil,
        shareTokenExpiresAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.ownerUserId = ownerUserId
        self.sourceLocalPlaylistId = sourceLocalPlaylistId
        self.title = title
        self.description = description
        self.artworkURL = artworkURL
        self.visibility = visibility
        self.tracks = tracks
        self.followerIds = followerIds
        self.activeShareToken = activeShareToken
        self.shareTokenExpiresAt = shareTokenExpiresAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.ownerUserId = try c.decode(String.self, forKey: .ownerUserId)
        self.sourceLocalPlaylistId = try c.decodeIfPresent(String.self, forKey: .sourceLocalPlaylistId)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description)
        self.artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        self.visibility = try c.decodeIfPresent(PlaylistShareVisibility.self, forKey: .visibility) ?? .friendsOnly
        self.tracks = try c.decodeIfPresent([SocialTrackRef].self, forKey: .tracks) ?? []
        self.followerIds = try c.decodeIfPresent([String].self, forKey: .followerIds) ?? []
        self.activeShareToken = try c.decodeIfPresent(String.self, forKey: .activeShareToken)
        self.shareTokenExpiresAt = try c.decodeIfPresent(Date.self, forKey: .shareTokenExpiresAt)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Lightweight preview metadata returned before a user follows or copies a shared playlist.
public struct SharedPlaylistPreview: Sendable, Hashable, Identifiable {
    public var id: String
    public var ownerUserId: String
    public var title: String
    public var description: String?
    public var artworkURL: URL?
    public var visibility: PlaylistShareVisibility
    public var trackCount: Int
    public var followerCount: Int
    public var previewTracks: [SocialTrackRef]

    public init(from record: SharedPlaylistRecord, previewTrackLimit: Int = 5) {
        self.id = record.id
        self.ownerUserId = record.ownerUserId
        self.title = record.title
        self.description = record.description
        self.artworkURL = record.artworkURL
        self.visibility = record.visibility
        self.trackCount = record.tracks.count
        self.followerCount = record.followerIds.count
        self.previewTracks = Array(record.tracks.prefix(max(0, previewTrackLimit)))
    }
}

/// Manages sharing local playlists to Firestore with visibility controls, opaque revocable/expiring
/// share tokens, previews, following, copying into the local library via `SocialLibraryBridge`,
/// and Universal Link / custom scheme URL generation.
@MainActor
public final class PlaylistSharingService: ObservableObject {
    @Published public private(set) var mySharedPlaylists: [SharedPlaylistRecord] = []
    @Published public private(set) var followedPlaylists: [SharedPlaylistRecord] = []

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let diagnostics: SocialDiagnostics
    private var libraryBridge: (any SocialLibraryBridge)?
    private let moderationService: ModerationService?
    private let deepLinkParser: SocialDeepLinkParser

    private static let ownedScope = "playlistSharing:owned"
    private static let followedScope = "playlistSharing:followed"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        diagnostics: SocialDiagnostics = .shared,
        libraryBridge: (any SocialLibraryBridge)? = nil,
        moderationService: ModerationService? = nil,
        deepLinkParser: SocialDeepLinkParser = SocialDeepLinkParser()
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.diagnostics = diagnostics
        self.libraryBridge = libraryBridge
        self.moderationService = moderationService
        self.deepLinkParser = deepLinkParser
    }

    /// Updates the host library bridge if initialized lazily.
    public func updateLibraryBridge(_ bridge: (any SocialLibraryBridge)?) {
        self.libraryBridge = bridge
    }

    // MARK: - Share Local Playlist

    /// Publishes a host-app local playlist to Firestore using `SocialLibraryBridge`.
    @discardableResult
    public func shareLocalPlaylist(
        localPlaylistId: String,
        visibility: PlaylistShareVisibility = .friendsOnly,
        tokenExpiresIn: TimeInterval? = nil
    ) async throws -> SharedPlaylistRecord {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not attached.")
        }
        let summaries = await libraryBridge.localPlaylists()
        guard let summary = summaries.first(where: { $0.id == localPlaylistId }) else {
            throw SocialError.notFound("Local playlist \(localPlaylistId) was not found.")
        }
        let tracks = await libraryBridge.songsInPlaylist(id: localPlaylistId)
        return try await sharePlaylist(
            title: summary.title,
            description: summary.description,
            artworkURL: summary.artworkURL,
            tracks: tracks,
            sourceLocalPlaylistId: localPlaylistId,
            visibility: visibility,
            tokenExpiresIn: tokenExpiresIn
        )
    }

    /// Publishes an explicit track list as a shared playlist in Firestore with an opaque share token.
    @discardableResult
    public func sharePlaylist(
        title: String,
        description: String? = nil,
        artworkURL: URL? = nil,
        tracks: [SocialTrackRef],
        sourceLocalPlaylistId: String? = nil,
        visibility: PlaylistShareVisibility = .friendsOnly,
        tokenExpiresIn: TimeInterval? = nil
    ) async throws -> SharedPlaylistRecord {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw SocialError.invalidPayload("Playlist title cannot be empty.")
        }

        let firestore = try bootstrap.firestore()
        let playlistId = UUID().uuidString
        let now = Date()
        let token = PlaylistShareToken(
            playlistId: playlistId,
            createdByUserId: user.uid,
            createdAt: now,
            expiresAt: tokenExpiresIn.map { now.addingTimeInterval($0) }
        )

        let record = SharedPlaylistRecord(
            id: playlistId,
            ownerUserId: user.uid,
            sourceLocalPlaylistId: sourceLocalPlaylistId,
            title: trimmedTitle,
            description: description,
            artworkURL: artworkURL,
            visibility: visibility,
            tracks: tracks,
            followerIds: [],
            activeShareToken: token.token,
            shareTokenExpiresAt: token.expiresAt,
            createdAt: now,
            updatedAt: now
        )

        let batch = firestore.batch()
        let playlistRef = firestore.collection("sharedPlaylists").document(playlistId)
        let tokenRef = playlistRef.collection("shareTokens").document(token.token)

        batch.setData(try FirestoreCodableHelpers.encodeToDictionary(record), forDocument: playlistRef, merge: false)
        batch.setData(try FirestoreCodableHelpers.encodeToDictionary(token), forDocument: tokenRef, merge: false)

        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)
        return record
    }

    // MARK: - Token Rotation & Revocation

    /// Generates a new opaque share token (optionally expiring) for a shared playlist owned by the current user.
    @discardableResult
    public func createShareToken(
        for playlistId: String,
        expiresIn: TimeInterval? = nil
    ) async throws -> PlaylistShareToken {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let playlistRef = firestore.collection("sharedPlaylists").document(playlistId)

        let snap = try await playlistRef.getDocument()
        await diagnostics.recordFirestoreRead()
        let record = try FirestoreCodableHelpers.decode(SharedPlaylistRecord.self, from: snap)
        guard record.ownerUserId == user.uid else {
            throw SocialError.permissionDenied("Only the playlist owner can issue share tokens.")
        }

        let now = Date()
        let token = PlaylistShareToken(
            playlistId: playlistId,
            createdByUserId: user.uid,
            createdAt: now,
            expiresAt: expiresIn.map { now.addingTimeInterval($0) }
        )

        let batch = firestore.batch()
        batch.setData(
            try FirestoreCodableHelpers.encodeToDictionary(token),
            forDocument: playlistRef.collection("shareTokens").document(token.token),
            merge: false
        )
        var playlistUpdates: [String: Any] = [
            "activeShareToken": token.token,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        if let expiresAt = token.expiresAt {
            playlistUpdates["shareTokenExpiresAt"] = expiresAt
        } else {
            playlistUpdates["shareTokenExpiresAt"] = FieldValue.delete()
        }
        batch.updateData(playlistUpdates, forDocument: playlistRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)
        return token
    }

    /// Revokes an existing share token so links carrying it can no longer resolve the playlist.
    public func revokeShareToken(_ tokenString: String, for playlistId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let playlistRef = firestore.collection("sharedPlaylists").document(playlistId)

        let snap = try await playlistRef.getDocument()
        await diagnostics.recordFirestoreRead()
        let record = try FirestoreCodableHelpers.decode(SharedPlaylistRecord.self, from: snap)
        guard record.ownerUserId == user.uid else {
            throw SocialError.permissionDenied("Only the playlist owner can revoke share tokens.")
        }

        let batch = firestore.batch()
        batch.updateData(
            ["isRevoked": true],
            forDocument: playlistRef.collection("shareTokens").document(tokenString)
        )
        if record.activeShareToken == tokenString {
            batch.updateData(
                [
                    "activeShareToken": FieldValue.delete(),
                    "shareTokenExpiresAt": FieldValue.delete(),
                    "updatedAt": FieldValue.serverTimestamp(),
                ],
                forDocument: playlistRef
            )
        }
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)
    }

    /// Updates visibility of a shared playlist owned by the current user.
    public func updateVisibility(
        _ visibility: PlaylistShareVisibility,
        for playlistId: String
    ) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("sharedPlaylists").document(playlistId)

        let snap = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        let record = try FirestoreCodableHelpers.decode(SharedPlaylistRecord.self, from: snap)
        guard record.ownerUserId == user.uid else {
            throw SocialError.permissionDenied("Only the playlist owner can change visibility.")
        }

        try await ref.updateData([
            "visibility": visibility.rawValue,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    // MARK: - Preview, Fetch, Follow & Copy to Local Library

    /// Fetches a shared playlist, validating visibility, blocks, and optional share token validity/expiration.
    public func fetchSharedPlaylist(
        playlistId: String,
        shareToken: String? = nil,
        isFriendOfOwner: Bool = false
    ) async throws -> SharedPlaylistRecord {
        let firestore = try bootstrap.firestore()
        let playlistRef = firestore.collection("sharedPlaylists").document(playlistId)
        let snapshot = try await playlistRef.getDocument()
        await diagnostics.recordFirestoreRead()

        let record = try FirestoreCodableHelpers.decode(SharedPlaylistRecord.self, from: snapshot)
        let viewerId = authService.currentUser?.uid

        if viewerId != record.ownerUserId, moderationService?.isBlocked(record.ownerUserId) == true {
            throw SocialError.blocked(userId: record.ownerUserId)
        }

        if viewerId != record.ownerUserId {
            switch record.visibility {
            case .public:
                break
            case .friendsOnly:
                if !isFriendOfOwner {
                    try await validateShareToken(shareToken, for: playlistRef)
                }
            case .unlisted:
                try await validateShareToken(shareToken, for: playlistRef)
            case .private:
                throw SocialError.permissionDenied("This playlist is private.")
            }
        }

        return record
    }

    /// Returns lightweight preview metadata for a shared playlist.
    public func previewSharedPlaylist(
        playlistId: String,
        shareToken: String? = nil,
        isFriendOfOwner: Bool = false
    ) async throws -> SharedPlaylistPreview {
        let record = try await fetchSharedPlaylist(
            playlistId: playlistId,
            shareToken: shareToken,
            isFriendOfOwner: isFriendOfOwner
        )
        return SharedPlaylistPreview(from: record)
    }

    /// Follows a shared playlist so it stays tracked in the user's followed playlists list.
    public func followSharedPlaylist(playlistId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        try await firestore.collection("sharedPlaylists").document(playlistId).updateData([
            "followerIds": FieldValue.arrayUnion([user.uid]),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    /// Unfollows a shared playlist.
    public func unfollowSharedPlaylist(playlistId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        try await firestore.collection("sharedPlaylists").document(playlistId).updateData([
            "followerIds": FieldValue.arrayRemove([user.uid]),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    /// Copies a shared playlist into the host app's local library via `SocialLibraryBridge`.
    @discardableResult
    public func copyToLocalLibrary(
        playlistId: String,
        shareToken: String? = nil,
        customTitle: String? = nil,
        isFriendOfOwner: Bool = false
    ) async throws -> String {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not attached.")
        }
        let record = try await fetchSharedPlaylist(
            playlistId: playlistId,
            shareToken: shareToken,
            isFriendOfOwner: isFriendOfOwner
        )
        return try await libraryBridge.createLocalPlaylist(
            title: customTitle ?? record.title,
            description: record.description,
            tracks: record.tracks
        )
    }

    // MARK: - Observation

    /// Observes playlists shared by the current user and playlists followed by the current user.
    public func observePlaylists() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        await stopObserving()

        let uid = user.uid
        let ownedQuery = firestore
            .collection("sharedPlaylists")
            .whereField("ownerUserId", isEqualTo: uid)
            .order(by: "updatedAt", descending: true)
            .limit(to: SocialQueryLimits.maxPageSize)

        let ownedReg = ownedQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Owned shared playlists listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let records = docs.compactMap { try? FirestoreCodableHelpers.decode(SharedPlaylistRecord.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                self.mySharedPlaylists = records
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.ownedScope, registration: ownedReg)

        let followedQuery = firestore
            .collection("sharedPlaylists")
            .whereField("followerIds", arrayContains: uid)
            .order(by: "updatedAt", descending: true)
            .limit(to: SocialQueryLimits.maxPageSize)

        let followedReg = followedQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Followed shared playlists listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let records = docs.compactMap { try? FirestoreCodableHelpers.decode(SharedPlaylistRecord.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                let blocked = self.moderationService?.blockedUserIds ?? []
                self.followedPlaylists = records.filter { !blocked.contains($0.ownerUserId) }
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.followedScope, registration: followedReg)
    }

    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.ownedScope)
        await listenerRegistry.removeScope(Self.followedScope)
    }

    // MARK: - Share URL Generation

    /// Builds a Universal Link (`https://<host>/social/playlist/<id>?token=...`) for a shared playlist.
    public func universalLink(for playlist: SharedPlaylistRecord) -> URL? {
        deepLinkParser.universalLink(
            for: .sharedPlaylist(playlistId: playlist.id, shareToken: playlist.activeShareToken)
        )
    }

    /// Builds a custom scheme URL (`opentune://social/playlist/<id>?token=...`) for a shared playlist.
    public func customSchemeURL(for playlist: SharedPlaylistRecord) -> URL? {
        deepLinkParser.customSchemeURL(
            for: .sharedPlaylist(playlistId: playlist.id, shareToken: playlist.activeShareToken)
        )
    }

    // MARK: - Private

    private func validateShareToken(_ tokenString: String?, for playlistRef: DocumentReference) async throws {
        guard let tokenString, !tokenString.isEmpty else {
            throw SocialError.permissionDenied("A valid share link is required to access this playlist.")
        }
        let tokenSnap = try await playlistRef.collection("shareTokens").document(tokenString).getDocument()
        await diagnostics.recordFirestoreRead()
        guard tokenSnap.exists else {
            throw SocialError.permissionDenied("This share link is invalid.")
        }
        let token = try FirestoreCodableHelpers.decode(PlaylistShareToken.self, from: tokenSnap)
        guard !token.isRevoked else {
            throw SocialError.permissionDenied("This share link has been revoked.")
        }
        if let expiresAt = token.expiresAt, expiresAt <= Date() {
            throw SocialError.sessionExpired("This share link has expired.")
        }
    }
}
