import Foundation
@preconcurrency import FirebaseFirestore

// MARK: - Collaborative Playlist RBAC & Models

/// Convenience capability accessors for five-tier collaborative playlist RBAC.
extension CollaborativePlaylistRole {

    public var canEditMetadata: Bool {
        switch self {
        case .owner, .administrator, .editor:
            return true
        case .contributor, .viewer:
            return false
        }
    }

    public var canManageCollaborators: Bool {
        switch self {
        case .owner, .administrator:
            return true
        case .editor, .contributor, .viewer:
            return false
        }
    }

    public var canAddTracks: Bool {
        switch self {
        case .owner, .administrator, .editor, .contributor:
            return true
        case .viewer:
            return false
        }
    }

    public var canRemoveAnyTrack: Bool {
        switch self {
        case .owner, .administrator, .editor:
            return true
        case .contributor, .viewer:
            return false
        }
    }

    public var canRemoveOwnTrack: Bool {
        switch self {
        case .owner, .administrator, .editor, .contributor:
            return true
        case .viewer:
            return false
        }
    }

    public var canReorderTracks: Bool {
        switch self {
        case .owner, .administrator, .editor:
            return true
        case .contributor, .viewer:
            return false
        }
    }

    public var canRestoreRevisions: Bool {
        switch self {
        case .owner, .administrator:
            return true
        case .editor, .contributor, .viewer:
            return false
        }
    }

    /// Maps to the base 3-tier `CollaboratorRole` stored on `CollaboratorRecord`.
    public var baseCollaboratorRole: CollaboratorRole {
        switch self {
        case .owner:
            return .owner
        case .administrator, .editor, .contributor:
            return .editor
        case .viewer:
            return .viewer
        }
    }

    public init(collaboratorRole: CollaboratorRole) {
        switch collaboratorRole {
        case .owner:
            self = .owner
        case .editor:
            self = .editor
        case .viewer:
            self = .viewer
        }
    }
}

/// Collaborator entry stored under `playlists/{id}/collaborators/{uid}` with full RBAC role.
public struct CollaborativePlaylistMember: Codable, Sendable, Hashable, Identifiable {
    public var id: String { userId }
    public var userId: String
    public var role: CollaborativePlaylistRole
    public var addedByUserId: String
    public var joinedAt: Date

    public init(
        userId: String,
        role: CollaborativePlaylistRole,
        addedByUserId: String,
        joinedAt: Date = Date()
    ) {
        self.userId = userId
        self.role = role
        self.addedByUserId = addedByUserId
        self.joinedAt = joinedAt
    }

    public var baseRecord: CollaboratorRecord {
        CollaboratorRecord(
            userId: userId,
            role: role.baseCollaboratorRole,
            addedByUserId: addedByUserId,
            joinedAt: joinedAt
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = try c.decode(String.self, forKey: .userId)
        self.role = try c.decodeIfPresent(CollaborativePlaylistRole.self, forKey: .role) ?? .viewer
        self.addedByUserId = try c.decodeIfPresent(String.self, forKey: .addedByUserId) ?? ""
        self.joinedAt = try c.decodeIfPresent(Date.self, forKey: .joinedAt) ?? Date()
    }
}

/// Revision snapshot stored under `playlists/{id}/revisions/{revID}` supporting point-in-time restore.
public struct CollaborativePlaylistRevisionSnapshot: Codable, Sendable, Hashable, Identifiable {
    public var id: String { revision.id }
    public var revision: PlaylistRevision
    public var trackEntries: [CollaborativeTrackEntry]

    public init(revision: PlaylistRevision, trackEntries: [CollaborativeTrackEntry] = []) {
        self.revision = revision
        self.trackEntries = trackEntries
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.revision = try c.decode(PlaylistRevision.self, forKey: .revision)
        self.trackEntries = try c.decodeIfPresent([CollaborativeTrackEntry].self, forKey: .trackEntries) ?? []
    }
}

/// Live combined snapshot of a collaborative playlist, its ordered tracks, and RBAC collaborators.
public struct CollaborativePlaylistLiveState: Sendable, Hashable {
    public var playlist: CollaborativePlaylist
    public var tracks: [CollaborativeTrackEntry]
    public var members: [CollaborativePlaylistMember]
    public var collaborationEnabled: Bool

    public init(
        playlist: CollaborativePlaylist,
        tracks: [CollaborativeTrackEntry],
        members: [CollaborativePlaylistMember],
        collaborationEnabled: Bool = true
    ) {
        self.playlist = playlist
        self.tracks = tracks
        self.members = members
        self.collaborationEnabled = collaborationEnabled
    }
}

// MARK: - Deterministic Conflict Resolver

/// Pure, deterministic merger for reconciling simultaneous add, remove, and reorder operations
/// on a collaborative playlist keyed by stable `entryId` and `FractionalOrderIndex`.
public enum CollaborativePlaylistMerger {
    /// Applies pending local operations on top of the latest remote track set deterministically.
    /// Rules:
    /// - Removal tombstones (`isRemoved == true` or `.removeTrack`) win over concurrent reorders of the same `entryId`.
    /// - Simultaneous additions with distinct `entryId`s are all preserved.
    /// - Final ordering is strictly deterministic: `(orderKey, id)` ascending.
    /// - Entries sharing an identical `orderKey` due to simultaneous inserts at the same gap are
    ///   deterministically separated using `FractionalOrderIndex`.
    public static func merge(
        remoteTracks: [CollaborativeTrackEntry],
        pendingOperations: [PendingPlaylistOperation],
        actorUserId: String
    ) -> [CollaborativeTrackEntry] {
        var byId: [String: CollaborativeTrackEntry] = [:]
        var removedIds: Set<String> = []

        for entry in remoteTracks {
            if entry.isRemoved {
                removedIds.insert(entry.id)
            } else {
                byId[entry.id] = entry
            }
        }

        let sortedOps = pendingOperations.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id < $1.id
        }

        for op in sortedOps {
            switch op.kind {
            case .addTrack:
                guard let track = op.track else { continue }
                let entryId = op.entryId ?? op.id
                guard !removedIds.contains(entryId) else { continue }
                if byId[entryId] == nil {
                    let orderKey = op.newOrderKey ?? FractionalOrderIndex.initialKey()
                    byId[entryId] = CollaborativeTrackEntry(
                        id: entryId,
                        track: track,
                        orderKey: orderKey,
                        addedByUserId: actorUserId,
                        addedAt: op.createdAt
                    )
                }

            case .removeTrack:
                if let entryId = op.entryId {
                    removedIds.insert(entryId)
                    byId.removeValue(forKey: entryId)
                }

            case .reorderTrack:
                guard let entryId = op.entryId,
                      !removedIds.contains(entryId),
                      let newOrderKey = op.newOrderKey,
                      var existing = byId[entryId] else {
                    continue
                }
                existing.orderKey = newOrderKey
                byId[entryId] = existing

            case .updateMetadata:
                break
            }
        }

        return canonicalSort(Array(byId.values))
    }

    /// Deterministically sorts active entries by `(orderKey, id)` ascending.
    public static func canonicalSort(_ entries: [CollaborativeTrackEntry]) -> [CollaborativeTrackEntry] {
        entries
            .filter { !$0.isRemoved }
            .sorted { lhs, rhs in
                if lhs.orderKey != rhs.orderKey {
                    return FractionalOrderIndex.isOrderedBefore(lhs.orderKey, rhs.orderKey)
                }
                return lhs.id < rhs.id
            }
    }
}

// MARK: - CollaborativePlaylistService

/// Persistent Firestore collaborative playlist service with 5-tier RBAC, stable `entryID`s,
/// `FractionalOrderIndex` ordering, transactional revision increments, offline operation queue,
/// and deterministic conflict resolution.
public actor CollaborativePlaylistService {
    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let localStore: SocialLocalStore
    private var libraryBridge: (any SocialLibraryBridge)?
    private let diagnostics: SocialDiagnostics

    private var observedStates: [String: CollaborativePlaylistLiveState] = [:]
    private var playlistContinuations: [String: [UUID: AsyncStream<CollaborativePlaylistLiveState>.Continuation]] = [:]

    public init(
        bootstrap: FirebaseBootstrap,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        localStore: SocialLocalStore,
        libraryBridge: (any SocialLibraryBridge)? = nil,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.localStore = localStore
        self.libraryBridge = libraryBridge
        self.diagnostics = diagnostics
    }

    /// Updates the host library bridge if initialized lazily.
    public func updateLibraryBridge(_ bridge: (any SocialLibraryBridge)?) {
        self.libraryBridge = bridge
    }

    // MARK: - Creation & Conversion

    /// Creates a new persistent collaborative playlist in Firestore with the current user as `.owner`.
    @discardableResult
    public func createPlaylist(
        title: String,
        description: String? = nil,
        visibility: VisibilityScope = .friendsOnly,
        initialTracks: [SocialTrackRef] = []
    ) async throws -> CollaborativePlaylist {
        let user = try await requireUser()
        let firestore = try await requireFirestore()

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw SocialError.invalidPayload("Playlist title cannot be empty.")
        }

        let playlistId = UUID().uuidString
        let now = Date()
        let ownerMember = CollaborativePlaylistMember(
            userId: user.uid,
            role: .owner,
            addedByUserId: user.uid,
            joinedAt: now
        )

        let playlist = CollaborativePlaylist(
            id: playlistId,
            title: trimmedTitle,
            description: description,
            ownerUserId: user.uid,
            visibility: visibility,
            collaboratorIds: [user.uid],
            collaborators: [ownerMember.baseRecord],
            trackCount: initialTracks.count,
            revisionNumber: 1,
            createdAt: now,
            updatedAt: now
        )

        let playlistRef = firestore.collection("playlists").document(playlistId)
        var playlistDict = try FirestoreCodableHelpers.encodeToDictionary(playlist)
        playlistDict["collaborationEnabled"] = true

        let batch = firestore.batch()
        batch.setData(playlistDict, forDocument: playlistRef)

        let ownerRef = playlistRef.collection("collaborators").document(user.uid)
        batch.setData(try FirestoreCodableHelpers.encodeToDictionary(ownerMember), forDocument: ownerRef)

        var trackEntries: [CollaborativeTrackEntry] = []
        if !initialTracks.isEmpty {
            let keys = try FractionalOrderIndex.generateKeys(count: initialTracks.count, between: nil, and: nil)
            for (track, key) in zip(initialTracks, keys) {
                let entry = CollaborativeTrackEntry(
                    track: track,
                    orderKey: key,
                    addedByUserId: user.uid,
                    addedAt: now
                )
                trackEntries.append(entry)
                let entryRef = playlistRef.collection("tracks").document(entry.id)
                batch.setData(try FirestoreCodableHelpers.encodeToDictionary(entry), forDocument: entryRef)
            }
        }

        let initialRevision = PlaylistRevision(
            playlistId: playlistId,
            revisionNumber: 1,
            actorUserId: user.uid,
            action: .created,
            summary: "Created collaborative playlist \"\(trimmedTitle)\"",
            createdAt: now
        )
        let revSnapshot = CollaborativePlaylistRevisionSnapshot(
            revision: initialRevision,
            trackEntries: trackEntries
        )
        let revRef = playlistRef.collection("revisions").document(initialRevision.id)
        batch.setData(try FirestoreCodableHelpers.encodeToDictionary(revSnapshot), forDocument: revRef)

        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: Int64(3 + trackEntries.count))
        return playlist
    }

    /// Converts an existing local playlist from `SocialLibraryBridge` into a collaborative Firestore playlist.
    @discardableResult
    public func convertLocalPlaylist(
        localPlaylistId: String,
        visibility: VisibilityScope = .friendsOnly
    ) async throws -> CollaborativePlaylist {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        let localPlaylists = await libraryBridge.localPlaylists()
        guard let summary = localPlaylists.first(where: { $0.id == localPlaylistId }) else {
            throw SocialError.notFound("Local playlist \(localPlaylistId) was not found.")
        }
        let tracks = await libraryBridge.songsInPlaylist(id: localPlaylistId)
        return try await createPlaylist(
            title: summary.title,
            description: summary.description,
            visibility: visibility,
            initialTracks: tracks
        )
    }

    // MARK: - Concurrent Track Editing (Granular Document Writes + Transactions)

    /// Appends or inserts a track into `playlists/{id}/tracks/{entryID}` using `FractionalOrderIndex`
    /// and atomically increments `revisionNumber` via a Firestore transaction.
    /// Queues offline in `SocialLocalStore` if the network is unavailable.
    @discardableResult
    public func addTrack(
        _ track: SocialTrackRef,
        to playlistId: String,
        afterEntryId: String? = nil,
        beforeEntryId: String? = nil,
        note: String? = nil
    ) async throws -> CollaborativeTrackEntry {
        let user = try await requireUser()
        let tracks = try await fetchActiveTracks(playlistId: playlistId)
        let lowerKey: String?
        let upperKey: String?
        if afterEntryId == nil && beforeEntryId == nil {
            lowerKey = tracks.last?.orderKey
            upperKey = nil
        } else {
            lowerKey = afterEntryId.flatMap { id in tracks.first(where: { $0.id == id })?.orderKey }
            upperKey = beforeEntryId.flatMap { id in tracks.first(where: { $0.id == id })?.orderKey }
        }

        let orderKey = try FractionalOrderIndex.between(lowerKey, upperKey)
        let entry = CollaborativeTrackEntry(
            track: track,
            orderKey: orderKey,
            addedByUserId: user.uid,
            addedAt: Date(),
            note: note
        )

        do {
            try await executeAddTrackTransaction(playlistId: playlistId, entry: entry, actorUserId: user.uid)
            return entry
        } catch {
            if RetryPolicy.defaultShouldRetry(error) {
                let pending = PendingPlaylistOperation(
                    playlistId: playlistId,
                    kind: .addTrack,
                    entryId: entry.id,
                    track: track,
                    newOrderKey: orderKey
                )
                try? await localStore.enqueuePlaylistOperation(pending, for: user.uid)
            }
            throw error
        }
    }

    /// Soft-removes a track entry (`isRemoved = true`) in `playlists/{id}/tracks/{entryID}`
    /// and atomically increments `revisionNumber` via a Firestore transaction.
    public func removeTrack(entryId: String, from playlistId: String) async throws {
        let user = try await requireUser()
        do {
            try await executeRemoveTrackTransaction(playlistId: playlistId, entryId: entryId, actorUserId: user.uid)
        } catch {
            if RetryPolicy.defaultShouldRetry(error) {
                let pending = PendingPlaylistOperation(
                    playlistId: playlistId,
                    kind: .removeTrack,
                    entryId: entryId
                )
                try? await localStore.enqueuePlaylistOperation(pending, for: user.uid)
            }
            throw error
        }
    }

    /// Reorders a single track entry by updating only its `orderKey` in `playlists/{id}/tracks/{entryID}`
    /// and atomically incrementing `revisionNumber` via a Firestore transaction.
    @discardableResult
    public func reorderTrack(
        entryId: String,
        in playlistId: String,
        afterEntryId: String?,
        beforeEntryId: String?
    ) async throws -> String {
        let user = try await requireUser()
        let tracks = try await fetchActiveTracks(playlistId: playlistId)
        let lowerKey = afterEntryId.flatMap { id in tracks.first(where: { $0.id == id })?.orderKey }
        let upperKey = beforeEntryId.flatMap { id in tracks.first(where: { $0.id == id })?.orderKey }
        let newOrderKey = try FractionalOrderIndex.between(lowerKey, upperKey)

        do {
            try await executeReorderTrackTransaction(
                playlistId: playlistId,
                entryId: entryId,
                newOrderKey: newOrderKey,
                actorUserId: user.uid
            )
            return newOrderKey
        } catch {
            if RetryPolicy.defaultShouldRetry(error) {
                let pending = PendingPlaylistOperation(
                    playlistId: playlistId,
                    kind: .reorderTrack,
                    entryId: entryId,
                    newOrderKey: newOrderKey
                )
                try? await localStore.enqueuePlaylistOperation(pending, for: user.uid)
            }
            throw error
        }
    }

    /// Updates playlist title/description/visibility with a transactional revision increment.
    public func updateMetadata(
        playlistId: String,
        title: String? = nil,
        description: String? = nil,
        visibility: VisibilityScope? = nil
    ) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(playlistId: playlistId, userId: user.uid)
        guard role.canEditMetadata else {
            throw SocialError.permissionDenied("Your role (\(role.rawValue)) cannot edit playlist metadata.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let now = Date()
        let actorId = user.uid

        _ = try await firestore.runTransaction { transaction, errorPointer -> Any? in
            do {
                let snap = try transaction.getDocument(playlistRef)
                guard snap.exists else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Playlist not found."]
                    )
                    return nil
                }
                let currentRev = (snap.data()?["revisionNumber"] as? Int64)
                    ?? Int64((snap.data()?["revisionNumber"] as? Int) ?? 1)
                let nextRev = currentRev + 1

                var updates: [String: Any] = [
                    "revisionNumber": nextRev,
                    "updatedAt": Timestamp(date: now),
                ]
                if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    updates["title"] = title.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let description {
                    updates["description"] = description
                }
                if let visibility {
                    updates["visibility"] = visibility.rawValue
                }

                transaction.updateData(updates, forDocument: playlistRef)

                let revision = PlaylistRevision(
                    playlistId: playlistId,
                    revisionNumber: nextRev,
                    actorUserId: actorId,
                    action: .updatedMetadata,
                    summary: "Updated playlist details",
                    createdAt: now
                )
                let revSnap = CollaborativePlaylistRevisionSnapshot(revision: revision)
                let revData = try FirestoreCodableHelpers.encodeToDictionary(revSnap)
                let revRef = playlistRef.collection("revisions").document(revision.id)
                transaction.setData(revData, forDocument: revRef)
                return nextRev
            } catch let err as NSError {
                errorPointer?.pointee = err
                return nil
            }
        }
        await diagnostics.recordFirestoreRead()
        await diagnostics.recordFirestoreWrite(count: 2)
    }

    // MARK: - Offline Queue & Reconnection Reconciliation

    /// Replays queued offline operations stored in `SocialLocalStore` against Firestore.
    /// Returns the number of operations successfully reconciled.
    @discardableResult
    public func reconcilePendingOperations(forPlaylistId playlistId: String? = nil) async throws -> Int {
        let user = try await requireUser()
        let allPending = try await localStore.loadPendingPlaylistOperations(for: user.uid)
        let targetOps = playlistId.map { pid in allPending.filter { $0.playlistId == pid } } ?? allPending
        guard !targetOps.isEmpty else { return 0 }

        var reconciledCount = 0
        for op in targetOps.sorted(by: { $0.createdAt < $1.createdAt }) {
            do {
                switch op.kind {
                case .addTrack:
                    if let track = op.track {
                        let entry = CollaborativeTrackEntry(
                            id: op.entryId ?? op.id,
                            track: track,
                            orderKey: op.newOrderKey ?? FractionalOrderIndex.initialKey(),
                            addedByUserId: user.uid,
                            addedAt: op.createdAt
                        )
                        try await executeAddTrackTransaction(playlistId: op.playlistId, entry: entry, actorUserId: user.uid)
                    }
                case .removeTrack:
                    if let entryId = op.entryId {
                        try await executeRemoveTrackTransaction(playlistId: op.playlistId, entryId: entryId, actorUserId: user.uid)
                    }
                case .reorderTrack:
                    if let entryId = op.entryId, let newKey = op.newOrderKey {
                        try await executeReorderTrackTransaction(
                            playlistId: op.playlistId,
                            entryId: entryId,
                            newOrderKey: newKey,
                            actorUserId: user.uid
                        )
                    }
                case .updateMetadata:
                    try await updateMetadata(
                        playlistId: op.playlistId,
                        title: op.updatedTitle,
                        description: op.updatedDescription
                    )
                }
                try await localStore.removePlaylistOperation(id: op.id, for: user.uid)
                reconciledCount += 1
            } catch {
                SocialLogger.firestore.warning("Deferred pending playlist op \(op.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return reconciledCount
    }

    // MARK: - Collaborator Invitations, RBAC, Ownership, & Disable

    /// Invites a user to collaborate on `playlistId` with a specified RBAC role.
    @discardableResult
    public func inviteCollaborator(
        playlistId: String,
        inviteeUserId: String,
        role: CollaborativePlaylistRole = .contributor
    ) async throws -> SocialInvitation {
        guard role != .owner else {
            throw SocialError.permissionDenied("Ownership must be transferred via transferOwnership.")
        }
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(playlistId: playlistId, userId: actor.uid)
        guard actorRole.canManageCollaborators else {
            throw SocialError.permissionDenied("Only owners or administrators can invite collaborators.")
        }

        let firestore = try await requireFirestore()
        let playlistSnap = try await firestore.collection("playlists").document(playlistId).getDocument()
        await diagnostics.recordFirestoreRead()
        let playlist = try FirestoreCodableHelpers.decode(CollaborativePlaylist.self, from: playlistSnap)

        let invitation = SocialInvitation(
            kind: .collaborativePlaylist,
            targetId: playlistId,
            targetTitle: playlist.title,
            inviterUserId: actor.uid,
            inviteeUserId: inviteeUserId,
            token: UsernameValidator.generateOpaqueToken(byteCount: 16),
            status: .pending,
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(7 * 86_400)
        )

        var data = try FirestoreCodableHelpers.encodeToDictionary(invitation)
        data["requestedRole"] = role.rawValue
        try await firestore.collection("invitations").document(invitation.id).setData(data)
        await diagnostics.recordFirestoreWrite()
        return invitation
    }

    /// Accepts a collaborative playlist invitation and adds the signed-in user to `collaborators/{uid}`.
    public func acceptInvitation(invitationId: String) async throws {
        let user = try await requireUser()
        let firestore = try await requireFirestore()

        let invRef = firestore.collection("invitations").document(invitationId)
        let invSnap = try await invRef.getDocument()
        await diagnostics.recordFirestoreRead()

        let invitation = try FirestoreCodableHelpers.decode(SocialInvitation.self, from: invSnap)
        guard invitation.kind == .collaborativePlaylist, invitation.status == .pending else {
            throw SocialError.invalidPayload("Invitation is no longer valid.")
        }
        if let invitee = invitation.inviteeUserId, invitee != user.uid {
            throw SocialError.permissionDenied("This invitation is addressed to another user.")
        }

        let rawRole = (invSnap.data()?["requestedRole"] as? String) ?? CollaborativePlaylistRole.contributor.rawValue
        let assignedRole = CollaborativePlaylistRole(rawValue: rawRole) ?? .contributor
        let member = CollaborativePlaylistMember(
            userId: user.uid,
            role: assignedRole,
            addedByUserId: invitation.inviterUserId,
            joinedAt: Date()
        )

        let playlistRef = firestore.collection("playlists").document(invitation.targetId)
        let batch = firestore.batch()
        batch.updateData(["status": InvitationStatus.accepted.rawValue], forDocument: invRef)
        batch.setData(
            try FirestoreCodableHelpers.encodeToDictionary(member),
            forDocument: playlistRef.collection("collaborators").document(user.uid)
        )
        batch.updateData([
            "collaboratorIds": FieldValue.arrayUnion([user.uid]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: playlistRef)

        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 3)
    }

    /// Declines a collaborative playlist invitation.
    public func declineInvitation(invitationId: String) async throws {
        let user = try await requireUser()
        let firestore = try await requireFirestore()
        let invRef = firestore.collection("invitations").document(invitationId)
        let invSnap = try await invRef.getDocument()
        await diagnostics.recordFirestoreRead()

        let invitation = try FirestoreCodableHelpers.decode(SocialInvitation.self, from: invSnap)
        if let invitee = invitation.inviteeUserId, invitee != user.uid {
            throw SocialError.permissionDenied("Cannot decline another user's invitation.")
        }

        try await invRef.updateData(["status": InvitationStatus.declined.rawValue])
        await diagnostics.recordFirestoreWrite()
    }

    /// Updates a collaborator's RBAC role (`administrator`, `editor`, `contributor`, `viewer`).
    public func updateCollaboratorRole(
        playlistId: String,
        userId targetUserId: String,
        role newRole: CollaborativePlaylistRole
    ) async throws {
        guard newRole != .owner else {
            throw SocialError.permissionDenied("Use transferOwnership to assign a new owner.")
        }
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(playlistId: playlistId, userId: actor.uid)
        guard actorRole.canManageCollaborators else {
            throw SocialError.permissionDenied("Only owners or administrators can update roles.")
        }

        let targetRole = try await fetchMemberRole(playlistId: playlistId, userId: targetUserId)
        if targetRole == .owner {
            throw SocialError.permissionDenied("Cannot change the owner's role.")
        }

        let firestore = try await requireFirestore()
        let memberRef = firestore.collection("playlists").document(playlistId)
            .collection("collaborators").document(targetUserId)
        try await memberRef.updateData(["role": newRole.rawValue])
        await diagnostics.recordFirestoreWrite()
    }

    /// Removes a collaborator from `playlistId`.
    public func removeCollaborator(playlistId: String, userId targetUserId: String) async throws {
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(playlistId: playlistId, userId: actor.uid)
        guard actorRole.canManageCollaborators else {
            throw SocialError.permissionDenied("Only owners or administrators can remove collaborators.")
        }

        let targetRole = try await fetchMemberRole(playlistId: playlistId, userId: targetUserId)
        guard targetRole != .owner else {
            throw SocialError.permissionDenied("Cannot remove the playlist owner.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let batch = firestore.batch()
        batch.deleteDocument(playlistRef.collection("collaborators").document(targetUserId))
        batch.updateData([
            "collaboratorIds": FieldValue.arrayRemove([targetUserId]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: playlistRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)
    }

    /// Allows a non-owner collaborator to leave a collaborative playlist.
    public func leaveCollaboration(playlistId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(playlistId: playlistId, userId: user.uid)
        guard role != .owner else {
            throw SocialError.permissionDenied("Owners must transfer ownership or disable collaboration before leaving.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let batch = firestore.batch()
        batch.deleteDocument(playlistRef.collection("collaborators").document(user.uid))
        batch.updateData([
            "collaboratorIds": FieldValue.arrayRemove([user.uid]),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: playlistRef)
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: 2)
    }

    /// Transfers playlist ownership atomically via a Firestore transaction.
    public func transferOwnership(playlistId: String, to newOwnerUserId: String) async throws {
        let actor = try await requireUser()
        guard newOwnerUserId != actor.uid else {
            throw SocialError.invalidPayload("New owner must be a different user.")
        }
        let actorRole = try await fetchMemberRole(playlistId: playlistId, userId: actor.uid)
        guard actorRole == .owner else {
            throw SocialError.permissionDenied("Only the current owner can transfer playlist ownership.")
        }

        let firestore = try await requireFirestore()
        let actorUid = actor.uid

        do {
            try await Self.runTransferOwnershipTransaction(
                firestore: firestore,
                playlistId: playlistId,
                actorUid: actorUid,
                newOwnerUserId: newOwnerUserId
            )
            await diagnostics.recordFirestoreWrite(count: 3)
        } catch {
            let nsError = error as NSError
            if nsError.domain == "OpenSocialKit.PlaylistTransfer" {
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
        playlistId: String,
        actorUid: String,
        newOwnerUserId: String
    ) async throws {
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let newOwnerRef = playlistRef.collection("collaborators").document(newOwnerUserId)
        let oldOwnerRef = playlistRef.collection("collaborators").document(actorUid)
        let now = Timestamp(date: Date())

        _ = try await firestore.runTransaction { transaction, errorPointer in
            do {
                let snap = try transaction.getDocument(playlistRef)
                guard snap.exists, let data = snap.data() else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.PlaylistTransfer",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Playlist not found."]
                    )
                    return nil
                }
                let currentOwner = (data["ownerUserId"] as? String) ?? (data["ownerID"] as? String) ?? ""
                guard currentOwner == actorUid else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.PlaylistTransfer",
                        code: 403,
                        userInfo: [NSLocalizedDescriptionKey: "Only the current owner can transfer playlist ownership."]
                    )
                    return nil
                }

                transaction.updateData([
                    "ownerUserId": newOwnerUserId,
                    "collaboratorIds": FieldValue.arrayUnion([newOwnerUserId]),
                    "updatedAt": now,
                ], forDocument: playlistRef)

                transaction.setData([
                    "userId": newOwnerUserId,
                    "role": CollaborativePlaylistRole.owner.rawValue,
                    "addedByUserId": actorUid,
                    "joinedAt": now,
                    "schemaVersion": CollaboratorRecord.currentSchemaVersion,
                ], forDocument: newOwnerRef, merge: true)

                transaction.setData([
                    "userId": actorUid,
                    "role": CollaborativePlaylistRole.administrator.rawValue,
                    "schemaVersion": CollaboratorRecord.currentSchemaVersion,
                ], forDocument: oldOwnerRef, merge: true)
                return true
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
        }
    }

    /// Disables collaboration on a playlist (owner only), restricting access to the owner.
    public func disableCollaboration(playlistId: String) async throws {
        let actor = try await requireUser()
        let actorRole = try await fetchMemberRole(playlistId: playlistId, userId: actor.uid)
        guard actorRole == .owner else {
            throw SocialError.permissionDenied("Only the owner can disable collaboration.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        try await playlistRef.updateData([
            "collaborationEnabled": false,
            "visibility": VisibilityScope.nobody.rawValue,
            "collaboratorIds": [actor.uid],
            "updatedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    // MARK: - Revisions & Point-in-Time Restore

    /// Captures a full track-list snapshot under `playlists/{id}/revisions/{revID}`.
    @discardableResult
    public func saveRevisionSnapshot(
        playlistId: String,
        summary: String = "Manual checkpoint"
    ) async throws -> CollaborativePlaylistRevisionSnapshot {
        let user = try await requireUser()
        let role = try await fetchMemberRole(playlistId: playlistId, userId: user.uid)
        guard role.canAddTracks else {
            throw SocialError.permissionDenied("Viewers cannot create revision snapshots.")
        }

        let tracks = try await fetchActiveTracks(playlistId: playlistId)
        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let snap = try await playlistRef.getDocument()
        await diagnostics.recordFirestoreRead()

        let currentRev = (snap.data()?["revisionNumber"] as? Int64)
            ?? Int64((snap.data()?["revisionNumber"] as? Int) ?? 1)
        let revision = PlaylistRevision(
            playlistId: playlistId,
            revisionNumber: currentRev,
            actorUserId: user.uid,
            action: .updatedMetadata,
            summary: summary,
            createdAt: Date()
        )
        let snapshot = CollaborativePlaylistRevisionSnapshot(revision: revision, trackEntries: tracks)
        try await playlistRef.collection("revisions").document(revision.id)
            .setData(FirestoreCodableHelpers.encodeToDictionary(snapshot))
        await diagnostics.recordFirestoreWrite()
        return snapshot
    }

    /// Fetches recent revision history entries for `playlistId`.
    public func fetchRevisions(
        playlistId: String,
        limit: Int = SocialQueryLimits.maxRevisionsPage
    ) async throws -> [CollaborativePlaylistRevisionSnapshot] {
        let firestore = try await requireFirestore()
        let cappedLimit = max(1, min(limit, SocialQueryLimits.maxRevisionsPage))
        let query = firestore.collection("playlists").document(playlistId)
            .collection("revisions")
            .order(by: "revision.revisionNumber", descending: true)
            .limit(to: cappedLimit)

        let querySnap = try await query.getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(querySnap.documents.count))

        return querySnap.documents.compactMap { doc in
            try? FirestoreCodableHelpers.decode(CollaborativePlaylistRevisionSnapshot.self, from: doc)
        }
    }

    /// Restores the playlist's track collection to a previously saved revision snapshot (owner/admin only).
    public func restoreRevision(playlistId: String, revisionId: String) async throws {
        let user = try await requireUser()
        let role = try await fetchMemberRole(playlistId: playlistId, userId: user.uid)
        guard role.canRestoreRevisions else {
            throw SocialError.permissionDenied("Only owners or administrators can restore playlist revisions.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let revDoc = try await playlistRef.collection("revisions").document(revisionId).getDocument()
        await diagnostics.recordFirestoreRead()

        let targetSnapshot = try FirestoreCodableHelpers.decode(CollaborativePlaylistRevisionSnapshot.self, from: revDoc)
        let currentTracks = try await fetchActiveTracks(playlistId: playlistId)
        let targetIds = Set(targetSnapshot.trackEntries.map(\.id))

        let batch = firestore.batch()
        for existing in currentTracks where !targetIds.contains(existing.id) {
            batch.updateData(["isRemoved": true], forDocument: playlistRef.collection("tracks").document(existing.id))
        }
        for entry in targetSnapshot.trackEntries {
            var restored = entry
            restored.isRemoved = false
            batch.setData(
                try FirestoreCodableHelpers.encodeToDictionary(restored),
                forDocument: playlistRef.collection("tracks").document(restored.id)
            )
        }
        batch.updateData([
            "trackCount": targetSnapshot.trackEntries.count,
            "revisionNumber": FieldValue.increment(Int64(1)),
            "updatedAt": Timestamp(date: Date()),
        ], forDocument: playlistRef)

        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: Int64(currentTracks.count + targetSnapshot.trackEntries.count + 1))
    }

    // MARK: - Live Scoped Observation

    /// Observes `playlists/{id}`, its `tracks`, and `collaborators` subcollections under `ListenerRegistry`.
    public func observePlaylist(id playlistId: String) async throws -> AsyncStream<CollaborativePlaylistLiveState> {
        let firestore = try await requireFirestore()
        let scope = Self.listenerScope(for: playlistId)
        await listenerRegistry.removeScope(scope)

        let playlistRef = firestore.collection("playlists").document(playlistId)

        let docReg = playlistRef.addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot, snapshot.exists else { return }
            let decoded = try? FirestoreCodableHelpers.decode(CollaborativePlaylist.self, from: snapshot)
            let enabled = (snapshot.data()?["collaborationEnabled"] as? Bool) ?? true
            guard let decoded else { return }
            Task { [weak self] in
                await self?.handlePlaylistDocUpdate(playlistId: playlistId, playlist: decoded, enabled: enabled)
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: scope, registration: docReg)

        let tracksReg = playlistRef.collection("tracks")
            .whereField("isRemoved", isEqualTo: false)
            .order(by: "orderKey")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                let entries = snapshot.documents.compactMap {
                    try? FirestoreCodableHelpers.decode(CollaborativeTrackEntry.self, from: $0)
                }
                Task { [weak self] in
                    await self?.handleTracksUpdate(playlistId: playlistId, tracks: entries)
                }
            }
        await listenerRegistry.registerFirestoreListener(scope: scope, registration: tracksReg)

        let membersReg = playlistRef.collection("collaborators")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                let members = snapshot.documents.compactMap {
                    try? FirestoreCodableHelpers.decode(CollaborativePlaylistMember.self, from: $0)
                }
                Task { [weak self] in
                    await self?.handleMembersUpdate(playlistId: playlistId, members: members)
                }
            }
        await listenerRegistry.registerFirestoreListener(scope: scope, registration: membersReg)

        let streamId = UUID()
        let existing = observedStates[playlistId]
        return AsyncStream { continuation in
            if let existing {
                continuation.yield(existing)
            }
            self.playlistContinuations[playlistId, default: [:]][streamId] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removePlaylistContinuation(playlistId: playlistId, streamId: streamId)
                }
            }
        }
    }

    /// Stops observing `playlistId` and removes all associated Firestore listeners.
    public func stopObservingPlaylist(id playlistId: String) async {
        await listenerRegistry.removeScope(Self.listenerScope(for: playlistId))
        observedStates.removeValue(forKey: playlistId)
        if let continuations = playlistContinuations.removeValue(forKey: playlistId) {
            for continuation in continuations.values {
                continuation.finish()
            }
        }
    }

    // MARK: - Private Transaction Helpers

    private func executeAddTrackTransaction(
        playlistId: String,
        entry: CollaborativeTrackEntry,
        actorUserId: String
    ) async throws {
        let role = try await fetchMemberRole(playlistId: playlistId, userId: actorUserId)
        guard role.canAddTracks else {
            throw SocialError.permissionDenied("Your role (\(role.rawValue)) cannot add tracks.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let entryRef = playlistRef.collection("tracks").document(entry.id)
        let now = Date()

        _ = try await firestore.runTransaction { transaction, errorPointer -> Any? in
            do {
                let snap = try transaction.getDocument(playlistRef)
                guard snap.exists else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Playlist not found."]
                    )
                    return nil
                }
                let currentRev = (snap.data()?["revisionNumber"] as? Int64)
                    ?? Int64((snap.data()?["revisionNumber"] as? Int) ?? 1)
                let currentCount = (snap.data()?["trackCount"] as? Int) ?? 0
                let nextRev = currentRev + 1

                let entryData = try FirestoreCodableHelpers.encodeToDictionary(entry)
                transaction.setData(entryData, forDocument: entryRef)
                transaction.updateData([
                    "trackCount": currentCount + 1,
                    "revisionNumber": nextRev,
                    "updatedAt": Timestamp(date: now),
                ], forDocument: playlistRef)

                let revision = PlaylistRevision(
                    playlistId: playlistId,
                    revisionNumber: nextRev,
                    actorUserId: actorUserId,
                    action: .addedTrack,
                    summary: "Added \"\(entry.track.title)\"",
                    createdAt: now
                )
                let revData = try FirestoreCodableHelpers.encodeToDictionary(
                    CollaborativePlaylistRevisionSnapshot(revision: revision)
                )
                transaction.setData(revData, forDocument: playlistRef.collection("revisions").document(revision.id))
                return nextRev
            } catch let err as NSError {
                errorPointer?.pointee = err
                return nil
            }
        }
        await diagnostics.recordFirestoreRead()
        await diagnostics.recordFirestoreWrite(count: 3)
    }

    private func executeRemoveTrackTransaction(
        playlistId: String,
        entryId: String,
        actorUserId: String
    ) async throws {
        let role = try await fetchMemberRole(playlistId: playlistId, userId: actorUserId)
        guard role.canRemoveOwnTrack else {
            throw SocialError.permissionDenied("Your role (\(role.rawValue)) cannot remove tracks.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let entryRef = playlistRef.collection("tracks").document(entryId)
        let now = Date()
        let canRemoveAny = role.canRemoveAnyTrack

        _ = try await firestore.runTransaction { transaction, errorPointer -> Any? in
            do {
                let playlistSnap = try transaction.getDocument(playlistRef)
                let entrySnap = try transaction.getDocument(entryRef)
                guard playlistSnap.exists, entrySnap.exists else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Track or playlist not found."]
                    )
                    return nil
                }

                let addedBy = (entrySnap.data()?["addedByUserId"] as? String) ?? ""
                if !canRemoveAny && addedBy != actorUserId {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit",
                        code: 403,
                        userInfo: [NSLocalizedDescriptionKey: "Contributors can only remove tracks they added."]
                    )
                    return nil
                }

                let currentRev = (playlistSnap.data()?["revisionNumber"] as? Int64)
                    ?? Int64((playlistSnap.data()?["revisionNumber"] as? Int) ?? 1)
                let currentCount = (playlistSnap.data()?["trackCount"] as? Int) ?? 0
                let nextRev = currentRev + 1

                transaction.updateData(["isRemoved": true], forDocument: entryRef)
                transaction.updateData([
                    "trackCount": max(0, currentCount - 1),
                    "revisionNumber": nextRev,
                    "updatedAt": Timestamp(date: now),
                ], forDocument: playlistRef)

                let revision = PlaylistRevision(
                    playlistId: playlistId,
                    revisionNumber: nextRev,
                    actorUserId: actorUserId,
                    action: .removedTrack,
                    summary: "Removed track entry \(entryId)",
                    createdAt: now
                )
                let revData = try FirestoreCodableHelpers.encodeToDictionary(
                    CollaborativePlaylistRevisionSnapshot(revision: revision)
                )
                transaction.setData(revData, forDocument: playlistRef.collection("revisions").document(revision.id))
                return nextRev
            } catch let err as NSError {
                errorPointer?.pointee = err
                return nil
            }
        }
        await diagnostics.recordFirestoreRead(count: 2)
        await diagnostics.recordFirestoreWrite(count: 3)
    }

    private func executeReorderTrackTransaction(
        playlistId: String,
        entryId: String,
        newOrderKey: String,
        actorUserId: String
    ) async throws {
        let role = try await fetchMemberRole(playlistId: playlistId, userId: actorUserId)
        guard role.canReorderTracks else {
            throw SocialError.permissionDenied("Your role (\(role.rawValue)) cannot reorder tracks.")
        }

        let firestore = try await requireFirestore()
        let playlistRef = firestore.collection("playlists").document(playlistId)
        let entryRef = playlistRef.collection("tracks").document(entryId)
        let now = Date()

        _ = try await firestore.runTransaction { transaction, errorPointer -> Any? in
            do {
                let playlistSnap = try transaction.getDocument(playlistRef)
                let entrySnap = try transaction.getDocument(entryRef)
                guard playlistSnap.exists, entrySnap.exists else {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "Track or playlist not found."]
                    )
                    return nil
                }
                if (entrySnap.data()?["isRemoved"] as? Bool) == true {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit",
                        code: 409,
                        userInfo: [NSLocalizedDescriptionKey: "Cannot reorder a track that was already removed."]
                    )
                    return nil
                }

                let currentRev = (playlistSnap.data()?["revisionNumber"] as? Int64)
                    ?? Int64((playlistSnap.data()?["revisionNumber"] as? Int) ?? 1)
                let nextRev = currentRev + 1

                transaction.updateData(["orderKey": newOrderKey], forDocument: entryRef)
                transaction.updateData([
                    "revisionNumber": nextRev,
                    "updatedAt": Timestamp(date: now),
                ], forDocument: playlistRef)

                let revision = PlaylistRevision(
                    playlistId: playlistId,
                    revisionNumber: nextRev,
                    actorUserId: actorUserId,
                    action: .reorderedTrack,
                    summary: "Reordered track entry \(entryId)",
                    createdAt: now
                )
                let revData = try FirestoreCodableHelpers.encodeToDictionary(
                    CollaborativePlaylistRevisionSnapshot(revision: revision)
                )
                transaction.setData(revData, forDocument: playlistRef.collection("revisions").document(revision.id))
                return nextRev
            } catch let err as NSError {
                errorPointer?.pointee = err
                return nil
            }
        }
        await diagnostics.recordFirestoreRead(count: 2)
        await diagnostics.recordFirestoreWrite(count: 3)
    }

    private func fetchActiveTracks(playlistId: String) async throws -> [CollaborativeTrackEntry] {
        let firestore = try await requireFirestore()
        let querySnap = try await firestore.collection("playlists").document(playlistId)
            .collection("tracks")
            .whereField("isRemoved", isEqualTo: false)
            .order(by: "orderKey")
            .getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(querySnap.documents.count))

        let decoded = querySnap.documents.compactMap {
            try? FirestoreCodableHelpers.decode(CollaborativeTrackEntry.self, from: $0)
        }
        return CollaborativePlaylistMerger.canonicalSort(decoded)
    }

    private func fetchMemberRole(playlistId: String, userId: String) async throws -> CollaborativePlaylistRole {
        let firestore = try await requireFirestore()
        let memberSnap = try await firestore.collection("playlists").document(playlistId)
            .collection("collaborators").document(userId).getDocument()
        await diagnostics.recordFirestoreRead()

        guard memberSnap.exists, let data = memberSnap.data() else {
            throw SocialError.permissionDenied("You are not a collaborator on this playlist.")
        }
        if let raw = data["role"] as? String, let rbac = CollaborativePlaylistRole(rawValue: raw) {
            return rbac
        }
        return .viewer
    }

    private func handlePlaylistDocUpdate(
        playlistId: String,
        playlist: CollaborativePlaylist,
        enabled: Bool
    ) async {
        await diagnostics.recordFirestoreRead()
        var current = observedStates[playlistId] ?? CollaborativePlaylistLiveState(
            playlist: playlist,
            tracks: [],
            members: [],
            collaborationEnabled: enabled
        )
        current.playlist = playlist
        current.collaborationEnabled = enabled
        observedStates[playlistId] = current
        emitPlaylistState(playlistId: playlistId, state: current)
    }

    private func handleTracksUpdate(playlistId: String, tracks: [CollaborativeTrackEntry]) async {
        await diagnostics.recordFirestoreRead(count: Int64(tracks.count))
        guard var current = observedStates[playlistId] else { return }
        current.tracks = CollaborativePlaylistMerger.canonicalSort(tracks)
        observedStates[playlistId] = current
        emitPlaylistState(playlistId: playlistId, state: current)
    }

    private func handleMembersUpdate(playlistId: String, members: [CollaborativePlaylistMember]) async {
        await diagnostics.recordFirestoreRead(count: Int64(members.count))
        guard var current = observedStates[playlistId] else { return }
        current.members = members
        observedStates[playlistId] = current
        emitPlaylistState(playlistId: playlistId, state: current)
    }

    private func emitPlaylistState(playlistId: String, state: CollaborativePlaylistLiveState) {
        guard let continuations = playlistContinuations[playlistId] else { return }
        for continuation in continuations.values {
            continuation.yield(state)
        }
    }

    private func removePlaylistContinuation(playlistId: String, streamId: UUID) {
        playlistContinuations[playlistId]?.removeValue(forKey: streamId)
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

    private static func listenerScope(for playlistId: String) -> String {
        "playlist:\(playlistId)"
    }
}
