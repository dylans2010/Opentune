import Combine
import Foundation
import os
@preconcurrency import FirebaseFirestore
#if canImport(MultipeerConnectivity)
@preconcurrency import MultipeerConnectivity
#endif

// MARK: - Discoverability Convenience

extension MusicDropDiscoverability {
    /// Convenience alias matching `.everyoneNearby`.
    public static var everyone: MusicDropDiscoverability { .everyoneNearby }
}

// MARK: - MusicDrop Identity & Wire Envelope

/// Local identity metadata advertised over Bonjour/MultipeerConnectivity discovery info.
public struct MusicDropLocalIdentity: Codable, Sendable, Hashable {
    public var userId: String?
    public var displayName: String
    public var username: String?

    public init(
        userId: String? = nil,
        displayName: String,
        username: String? = nil
    ) {
        self.userId = userId
        self.displayName = displayName
        self.username = username
    }

    var discoveryInfo: [String: String] {
        var info: [String: String] = ["dn": String(displayName.prefix(48))]
        if let userId, !userId.isEmpty {
            info["uid"] = String(userId.prefix(64))
        }
        if let username, !username.isEmpty {
            info["un"] = String(username.prefix(32))
        }
        return info
    }
}

/// Fine-grained classification of metadata/reference content shared over MusicDrop.
/// MusicDrop strictly transfers metadata, links, and OpenShare references — never copyrighted audio files.
public enum MusicDropContentKind: String, Codable, Sendable, Hashable {
    case song
    case album
    case artist
    case playlist
    case sharedPlaylistInvite
    case blendInvite
    case musicRoomInvite
    case groupDiscoveryInvite
}

/// Wire-level metadata envelope transmitted over encrypted `MCSession`.
public struct MusicDropEnvelope: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var transferId: String
    public var contentKind: MusicDropContentKind
    public var senderUserId: String?
    public var senderDisplayName: String
    public var senderUsername: String?
    public var payload: MusicDropPayload
    public var referenceURL: URL?
    public var albumTitle: String?
    public var artistName: String?
    public var invitationKind: InvitationKind?
    public var createdAt: Date
    public var expiresAt: Date
    public var schemaVersion: Int

    public init(
        transferId: String = UUID().uuidString,
        contentKind: MusicDropContentKind,
        senderUserId: String?,
        senderDisplayName: String,
        senderUsername: String? = nil,
        payload: MusicDropPayload,
        referenceURL: URL? = nil,
        albumTitle: String? = nil,
        artistName: String? = nil,
        invitationKind: InvitationKind? = nil,
        createdAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(120),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.transferId = transferId
        self.contentKind = contentKind
        self.senderUserId = senderUserId
        self.senderDisplayName = senderDisplayName
        self.senderUsername = senderUsername
        self.payload = payload
        self.referenceURL = referenceURL
        self.albumTitle = albumTitle
        self.artistName = artistName
        self.invitationKind = invitationKind
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.schemaVersion = schemaVersion
    }

    public var isExpired: Bool {
        expiresAt <= Date()
    }
}

/// Control & payload messages exchanged over `MCSession`.
private enum MusicDropWireMessage: Codable, Sendable {
    case offer(MusicDropEnvelope)
    case response(transferId: String, accepted: Bool)
    case cancel(transferId: String)
}

// MARK: - MusicDrop Service

/// Native Apple `MultipeerConnectivity` nearby discovery and peer-to-peer metadata sharing service.
///
/// Security & Privacy Guarantees:
/// - `serviceType = "opentune-drop"` with `MCEncryptionPreference.required`.
/// - Defaults to `discoverability = .off`; never auto-advertises without explicit user opt-in.
/// - Verifies sender identity metadata (`uid`, `displayName`, `username`) against block list
///   and friend list before presenting any incoming transfer prompt.
/// - Enforces explicit user approval (`acceptTransfer(_:)` / `declineTransfer(_:)`); never
///   silently accepts incoming transfers.
/// - Transfers only metadata, links, and OpenShare references — never copyrighted audio files.
@MainActor
public final class MusicDropService: ObservableObject {
    public static let serviceType = "opentune-drop"
    public static let defaultTransferTTL: TimeInterval = 120
    public static let maxHistoryCount = 100

    @Published public private(set) var discoverability: MusicDropDiscoverability = .off
    @Published public private(set) var isBrowsing: Bool = false
    @Published public private(set) var nearbyPeers: [NearbyPeer] = []
    @Published public private(set) var pendingIncomingTransfer: MusicDropTransfer?
    @Published public private(set) var pendingIncomingTransfers: [MusicDropTransfer] = []
    @Published public private(set) var activeOutgoingTransfers: [MusicDropTransfer] = []
    @Published public private(set) var transferHistory: [MusicDropTransfer] = []
    @Published public private(set) var lastError: SocialError?

    /// Invoked after the user explicitly accepts an incoming transfer, delivering both the
    /// `MusicDropTransfer` and its full `MusicDropEnvelope`.
    public var onTransferAccepted: (@MainActor (MusicDropTransfer, MusicDropEnvelope) -> Void)?

    /// Firestore collection that relays transfer envelopes between accounts so Music Drop works
    /// over the internet instead of only between devices on the same network.
    static let relayCollection = "musicDropTransfers"

    private let bootstrap = FirebaseBootstrap.shared
    private var relayInboxListener: ListenerRegistration?
    private var relayOutgoingListeners: [String: ListenerRegistration] = [:]

    private var localIdentity: MusicDropLocalIdentity
    private var blockedUserIds: Set<String> = []
    private var friendUserIds: Set<String> = []

    /// Deduplication registry preventing duplicate processing of the same `transferId`.
    private var processedTransferIds: Set<String> = []
    private var envelopesByTransferId: [String: MusicDropEnvelope] = [:]
    private var expirationTask: Task<Void, Never>?

    #if canImport(MultipeerConnectivity)
    private var localPeerID: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var delegateProxy: MultipeerDelegateProxy?
    private var peerIDByIdentifier: [String: MCPeerID] = [:]
    private var pendingOutgoingByPeerKey: [String: [MusicDropEnvelope]] = [:]
    #endif

    public init(localIdentity: MusicDropLocalIdentity) {
        self.localIdentity = localIdentity
    }

    public convenience init(
        userId: String? = nil,
        displayName: String? = nil,
        username: String? = nil
    ) {
        let resolvedName: String
        if let displayName, !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedName = displayName
        } else {
            #if os(macOS)
            resolvedName = Host.current().localizedName ?? "OpenTune Listener"
            #else
            resolvedName = "OpenTune Listener"
            #endif
        }
        self.init(localIdentity: MusicDropLocalIdentity(userId: userId, displayName: resolvedName, username: username))
    }

    // MARK: - Identity, Privacy & Block List Controls

    /// Updates local user identity metadata. Re-initializes advertising if currently active.
    public func updateLocalIdentity(_ identity: MusicDropLocalIdentity) {
        self.localIdentity = identity
        if discoverability != .off {
            restartAdvertising()
        }
    }

    /// Updates the set of blocked user IDs; immediately prunes any blocked peers or pending transfers.
    public func updateBlockedUserIds(_ blocked: Set<String>) {
        self.blockedUserIds = blocked
        syncPolicyToProxy()
        nearbyPeers.removeAll { peer in
            if let uid = peer.userId { return blocked.contains(uid) }
            return false
        }
        pendingIncomingTransfers.removeAll { transfer in
            if let uid = transfer.payload.senderUserId ?? transfer.peer.userId {
                return blocked.contains(uid)
            }
            return false
        }
        refreshCurrentPendingTransfer()
    }

    /// Updates the set of friend user IDs used when `discoverability == .friendsOnly`.
    public func updateFriendUserIds(_ friends: Set<String>) {
        self.friendUserIds = friends
        syncPolicyToProxy()
    }

    /// Sets explicit MusicDrop discoverability (`.off`, `.friendsOnly`, `.everyoneNearby`).
    /// Advertising starts ONLY when explicitly set to `.friendsOnly` or `.everyoneNearby`.
    public func setDiscoverability(_ mode: MusicDropDiscoverability) {
        guard discoverability != mode else { return }
        discoverability = mode
        syncPolicyToProxy()

        switch mode {
        case .off:
            stopAdvertising()
        case .friendsOnly, .everyoneNearby:
            startAdvertising()
        }
    }

    /// Starts scanning for nearby OpenTune devices participating in MusicDrop.
    public func startBrowsing() {
        #if canImport(MultipeerConnectivity)
        guard !isBrowsing else { return }
        ensureSessionReady()
        guard let localPeerID, let delegateProxy else { return }

        let browser = MCNearbyServiceBrowser(peer: localPeerID, serviceType: Self.serviceType)
        browser.delegate = delegateProxy
        browser.startBrowsingForPeers()
        self.browser = browser
        self.isBrowsing = true
        #else
        lastError = .unsupportedPlatformFeature("MusicDrop")
        #endif
    }

    /// Stops scanning for nearby OpenTune devices.
    public func stopBrowsing() {
        #if canImport(MultipeerConnectivity)
        browser?.stopBrowsingForPeers()
        browser?.delegate = nil
        browser = nil
        #endif
        isBrowsing = false
        nearbyPeers.removeAll()
    }

    /// Stops all advertising, browsing, and disconnects the active peer-to-peer session.
    public func stopAll() {
        setDiscoverability(.off)
        stopBrowsing()
        stopRelayInbox()
        expirationTask?.cancel()
        expirationTask = nil
        #if canImport(MultipeerConnectivity)
        session?.disconnect()
        session?.delegate = nil
        session = nil
        delegateProxy = nil
        localPeerID = nil
        peerIDByIdentifier.removeAll()
        pendingOutgoingByPeerKey.removeAll()
        #endif
    }

    // MARK: - Outgoing Transfers (Metadata & Links Only)

    /// Shares a song metadata reference with a nearby peer.
    @discardableResult
    public func sendSong(
        _ track: SocialTrackRef,
        to peer: NearbyPeer,
        note: String? = nil,
        ttl: TimeInterval = defaultTransferTTL
    ) async throws -> MusicDropTransfer {
        let payload = MusicDropPayload(
            kind: .track,
            senderDisplayName: localIdentity.displayName,
            senderUserId: localIdentity.userId,
            track: track,
            note: note
        )
        return try await sendPayload(
            payload,
            contentKind: .song,
            referenceURL: track.externalLinks.values.first,
            to: peer,
            ttl: ttl
        )
    }

    /// Shares an album metadata reference with a nearby peer.
    @discardableResult
    public func sendAlbum(
        title: String,
        artist: String,
        tracks: [SocialTrackRef],
        referenceURL: URL? = nil,
        to peer: NearbyPeer,
        note: String? = nil,
        ttl: TimeInterval = defaultTransferTTL
    ) async throws -> MusicDropTransfer {
        let payload = MusicDropPayload(
            kind: .playlist,
            senderDisplayName: localIdentity.displayName,
            senderUserId: localIdentity.userId,
            tracks: tracks,
            playlistTitle: title,
            note: note
        )
        return try await sendPayload(
            payload,
            contentKind: .album,
            referenceURL: referenceURL,
            albumTitle: title,
            artistName: artist,
            to: peer,
            ttl: ttl
        )
    }

    /// Shares an artist metadata reference with a nearby peer.
    @discardableResult
    public func sendArtist(
        name: String,
        sampleTracks: [SocialTrackRef] = [],
        referenceURL: URL? = nil,
        to peer: NearbyPeer,
        note: String? = nil,
        ttl: TimeInterval = defaultTransferTTL
    ) async throws -> MusicDropTransfer {
        let payload = MusicDropPayload(
            kind: .playlist,
            senderDisplayName: localIdentity.displayName,
            senderUserId: localIdentity.userId,
            tracks: sampleTracks,
            playlistTitle: name,
            note: note
        )
        return try await sendPayload(
            payload,
            contentKind: .artist,
            referenceURL: referenceURL,
            artistName: name,
            to: peer,
            ttl: ttl
        )
    }

    /// Shares a playlist (metadata, track refs, or OpenShare link) with a nearby peer.
    @discardableResult
    public func sendPlaylist(
        title: String,
        tracks: [SocialTrackRef],
        referenceURL: URL? = nil,
        to peer: NearbyPeer,
        note: String? = nil,
        ttl: TimeInterval = defaultTransferTTL
    ) async throws -> MusicDropTransfer {
        let payload = MusicDropPayload(
            kind: .playlist,
            senderDisplayName: localIdentity.displayName,
            senderUserId: localIdentity.userId,
            tracks: tracks,
            playlistTitle: title,
            note: note
        )
        return try await sendPayload(
            payload,
            contentKind: .playlist,
            referenceURL: referenceURL,
            to: peer,
            ttl: ttl
        )
    }

    /// Shares a social invitation (Shared Playlist, Blend, Music Room, or Group Discovery) with a nearby peer.
    @discardableResult
    public func sendInvitation(
        _ invitation: SocialInvitation,
        joinCode: String? = nil,
        to peer: NearbyPeer,
        note: String? = nil,
        ttl: TimeInterval = defaultTransferTTL
    ) async throws -> MusicDropTransfer {
        let contentKind: MusicDropContentKind = switch invitation.kind {
        case .listeningSession, .collaborativePlaylist:
            .sharedPlaylistInvite
        case .blend:
            .blendInvite
        case .musicRoom:
            .musicRoomInvite
        case .groupDiscovery:
            .groupDiscoveryInvite
        }

        let payload = MusicDropPayload(
            kind: .sessionInvite,
            senderDisplayName: localIdentity.displayName,
            senderUserId: localIdentity.userId,
            playlistTitle: invitation.targetTitle,
            sessionId: invitation.targetId,
            sessionJoinCode: joinCode ?? invitation.token,
            note: note
        )
        return try await sendPayload(
            payload,
            contentKind: contentKind,
            referenceURL: QRCodeGenerator.invitationURL(invitation: invitation),
            invitationKind: invitation.kind,
            to: peer,
            ttl: ttl
        )
    }

    /// Core outgoing metadata transfer entry point.
    @discardableResult
    public func sendPayload(
        _ payload: MusicDropPayload,
        contentKind: MusicDropContentKind,
        referenceURL: URL? = nil,
        albumTitle: String? = nil,
        artistName: String? = nil,
        invitationKind: InvitationKind? = nil,
        to peer: NearbyPeer,
        ttl: TimeInterval = defaultTransferTTL
    ) async throws -> MusicDropTransfer {
        if let peerUid = peer.userId, blockedUserIds.contains(peerUid) {
            throw SocialError.blocked(userId: peerUid)
        }

        let now = Date()
        let transferId = UUID().uuidString
        let envelope = MusicDropEnvelope(
            transferId: transferId,
            contentKind: contentKind,
            senderUserId: localIdentity.userId,
            senderDisplayName: localIdentity.displayName,
            senderUsername: localIdentity.username,
            payload: payload,
            referenceURL: referenceURL,
            albumTitle: albumTitle,
            artistName: artistName,
            invitationKind: invitationKind,
            createdAt: now,
            expiresAt: now.addingTimeInterval(max(15, ttl))
        )

        let transfer = MusicDropTransfer(
            id: transferId,
            peer: peer,
            direction: .outgoing,
            payload: payload,
            state: .transferring,
            progress: 0.25,
            createdAt: now
        )
        processedTransferIds.insert(transferId)
        envelopesByTransferId[transferId] = envelope
        activeOutgoingTransfers.append(transfer)
        scheduleExpirationSweepIfNeeded()

        if let recipientUid = peer.userId,
           !recipientUid.isEmpty,
           let senderUid = localIdentity.userId,
           !senderUid.isEmpty {
            // Backend delivery first: transfers reach the recipient over the internet and do not
            // depend on either device being nearby.
            try await sendViaRelay(envelope, recipientUid: recipientUid)
            return activeOutgoingTransfers.first(where: { $0.id == transferId }) ?? transfer
        }

        #if canImport(MultipeerConnectivity)
        ensureSessionReady()
        guard let session, let targetPeerID = peerIDByIdentifier[peer.id] else {
            throw SocialError.notFound("Nearby peer \(peer.displayName) is no longer available.")
        }

        if session.connectedPeers.contains(targetPeerID) {
            try transmitWireMessage(.offer(envelope), to: targetPeerID)
            updateOutgoingTransfer(id: transferId, state: .awaitingAcceptance, progress: 0.6)
        } else {
            pendingOutgoingByPeerKey[peer.id, default: []].append(envelope)
            let contextData = try? FirestoreCodableHelpers.makeJSONEncoder().encode(localIdentity)
            browser?.invitePeer(targetPeerID, to: session, withContext: contextData, timeout: 20)
        }

        return activeOutgoingTransfers.first(where: { $0.id == transferId }) ?? transfer
        #else
        throw SocialError.unsupportedPlatformFeature("MusicDrop")
        #endif
    }

    // MARK: - Firebase Relay (Internet Delivery)

    /// Starts observing the signed-in user's Firestore inbox so Music Drop transfers arrive
    /// over the internet, even when the sender is nowhere nearby.
    public func startRelayInbox() {
        guard relayInboxListener == nil else { return }
        guard let uid = localIdentity.userId, !uid.isEmpty else { return }
        guard bootstrap.state.isReady, let firestore = try? bootstrap.firestore() else { return }

        let query = firestore.collection(Self.relayCollection)
            .whereField("recipientUid", isEqualTo: uid)
            .whereField("status", isEqualTo: "pending")
            .limit(to: 50)

        relayInboxListener = query.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.sync.error("MusicDrop relay inbox error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let documents = snapshot?.documents else { return }
            let payloads: [(String, String?)] = documents.compactMap { document in
                guard let json = document.data()["envelope"] as? String else { return nil }
                return (json, document.data()["senderUid"] as? String)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                for (json, senderUid) in payloads {
                    guard let data = json.data(using: .utf8),
                          let envelope = try? FirestoreCodableHelpers.makeJSONDecoder().decode(MusicDropEnvelope.self, from: data) else {
                        continue
                    }
                    self.presentRelayTransfer(envelope, senderUid: senderUid)
                }
            }
        }
    }

    /// Stops the Firestore inbox and every outgoing decision observer.
    public func stopRelayInbox() {
        relayInboxListener?.remove()
        relayInboxListener = nil
        for listener in relayOutgoingListeners.values {
            listener.remove()
        }
        relayOutgoingListeners.removeAll()
    }

    private func sendViaRelay(_ envelope: MusicDropEnvelope, recipientUid: String) async throws {
        let firestore = try bootstrap.firestore()
        let data = try FirestoreCodableHelpers.makeJSONEncoder().encode(envelope)
        guard let json = String(data: data, encoding: .utf8) else {
            throw SocialError.encodingError("MusicDrop envelope could not be encoded.")
        }
        let document = firestore.collection(Self.relayCollection).document(envelope.transferId)
        do {
            try await document.setData([
                "senderUid": envelope.senderUserId ?? "",
                "senderDisplayName": envelope.senderDisplayName,
                "recipientUid": recipientUid,
                "status": "pending",
                "contentKind": envelope.contentKind.rawValue,
                "envelope": json,
                "schemaVersion": MusicDropEnvelope.currentSchemaVersion,
                "createdAt": Timestamp(date: envelope.createdAt),
                "expiresAt": Timestamp(date: envelope.expiresAt),
            ], merge: false)
        } catch {
            updateOutgoingTransfer(id: envelope.transferId, state: .failed, progress: 0)
            throw SocialError.networkUnavailable
        }
        updateOutgoingTransfer(id: envelope.transferId, state: .awaitingAcceptance, progress: 0.6)
        observeRelayDecision(for: envelope.transferId)
    }

    private func observeRelayDecision(for transferId: String) {
        guard relayOutgoingListeners[transferId] == nil,
              let firestore = try? bootstrap.firestore() else { return }
        let listener = firestore.collection(Self.relayCollection).document(transferId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let status = snapshot?.data()?["status"] as? String else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch status {
                    case "accepted":
                        self.updateOutgoingTransfer(id: transferId, state: .completed, progress: 1)
                        self.finishRelayObserver(for: transferId)
                    case "declined", "cancelled", "expired":
                        self.updateOutgoingTransfer(id: transferId, state: .declined, progress: 0)
                        self.finishRelayObserver(for: transferId)
                    default:
                        break
                    }
                }
            }
        relayOutgoingListeners[transferId] = listener
    }

    private func finishRelayObserver(for transferId: String) {
        relayOutgoingListeners[transferId]?.remove()
        relayOutgoingListeners.removeValue(forKey: transferId)
    }

    private func updateRelayStatus(_ status: String, for transferId: String) async {
        guard let firestore = try? bootstrap.firestore() else { return }
        do {
            try await firestore.collection(Self.relayCollection).document(transferId).updateData([
                "status": status,
                "decidedAt": Timestamp(date: Date()),
            ])
        } catch {
            SocialLogger.sync.debug("MusicDrop relay status update skipped: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }

    private func presentRelayTransfer(_ envelope: MusicDropEnvelope, senderUid: String?) {
        let resolvedUid = envelope.senderUserId ?? senderUid
        if let resolvedUid, blockedUserIds.contains(resolvedUid) { return }
        guard !envelope.isExpired else { return }
        guard !processedTransferIds.contains(envelope.transferId) else { return }
        processedTransferIds.insert(envelope.transferId)
        envelopesByTransferId[envelope.transferId] = envelope

        let peer = NearbyPeer(
            id: "relay:\(resolvedUid ?? envelope.transferId)",
            displayName: envelope.senderDisplayName.isEmpty ? "OpenTune Listener" : envelope.senderDisplayName,
            userId: resolvedUid,
            username: envelope.senderUsername,
            lastSeenAt: Date()
        )

        let incoming = MusicDropTransfer(
            id: envelope.transferId,
            peer: peer,
            direction: .incoming,
            payload: envelope.payload,
            state: .awaitingAcceptance,
            progress: 0.5,
            createdAt: envelope.createdAt
        )
        pendingIncomingTransfers.append(incoming)
        refreshCurrentPendingTransfer()
        scheduleExpirationSweepIfNeeded()
    }

    // MARK: - Explicit Incoming Transfer Approval & Cancellation

    /// Explicitly accepts a pending incoming transfer after verifying it has not expired.
    @discardableResult
    public func acceptTransfer(_ transferId: String) async throws -> MusicDropTransfer {
        pruneExpiredTransfers()
        guard let idx = pendingIncomingTransfers.firstIndex(where: { $0.id == transferId }) else {
            throw SocialError.sessionExpired("This MusicDrop transfer is no longer pending or has expired.")
        }
        guard let envelope = envelopesByTransferId[transferId], !envelope.isExpired else {
            pendingIncomingTransfers.remove(at: idx)
            refreshCurrentPendingTransfer()
            throw SocialError.sessionExpired("This MusicDrop transfer has expired.")
        }

        var transfer = pendingIncomingTransfers.remove(at: idx)
        transfer.state = .completed
        transfer.progress = 1.0
        refreshCurrentPendingTransfer()
        appendToHistory(transfer)

        #if canImport(MultipeerConnectivity)
        if let peerID = peerIDByIdentifier[transfer.peer.id] {
            try? transmitWireMessage(.response(transferId: transferId, accepted: true), to: peerID)
        }
        #endif
        await updateRelayStatus("accepted", for: transferId)

        onTransferAccepted?(transfer, envelope)
        return transfer
    }

    /// Explicitly declines a pending incoming transfer and notifies the sender.
    public func declineTransfer(_ transferId: String) async {
        guard let idx = pendingIncomingTransfers.firstIndex(where: { $0.id == transferId }) else { return }
        var transfer = pendingIncomingTransfers.remove(at: idx)
        transfer.state = .declined
        transfer.progress = 0
        refreshCurrentPendingTransfer()
        appendToHistory(transfer)
        envelopesByTransferId.removeValue(forKey: transferId)

        #if canImport(MultipeerConnectivity)
        if let peerID = peerIDByIdentifier[transfer.peer.id] {
            try? transmitWireMessage(.response(transferId: transferId, accepted: false), to: peerID)
        }
        #endif
        await updateRelayStatus("declined", for: transferId)
    }

    /// Cancels an active outgoing or pending incoming transfer.
    public func cancelTransfer(_ transferId: String) async {
        if let outIdx = activeOutgoingTransfers.firstIndex(where: { $0.id == transferId }) {
            var transfer = activeOutgoingTransfers.remove(at: outIdx)
            transfer.state = .declined
            transfer.progress = 0
            appendToHistory(transfer)
            #if canImport(MultipeerConnectivity)
            if let peerID = peerIDByIdentifier[transfer.peer.id] {
                try? transmitWireMessage(.cancel(transferId: transferId), to: peerID)
            }
            #endif
            envelopesByTransferId.removeValue(forKey: transferId)
            return
        }

        if pendingIncomingTransfers.contains(where: { $0.id == transferId }) {
            await declineTransfer(transferId)
        }
    }

    /// Removes expired pending incoming and outgoing transfers and records them in history as `.failed`.
    public func pruneExpiredTransfers(now: Date = Date()) {
        var expiredIncoming: [MusicDropTransfer] = []
        pendingIncomingTransfers.removeAll { transfer in
            let expired = (envelopesByTransferId[transfer.id]?.expiresAt ?? .distantFuture) <= now
            if expired {
                var copy = transfer
                copy.state = .failed
                expiredIncoming.append(copy)
            }
            return expired
        }
        for item in expiredIncoming {
            envelopesByTransferId.removeValue(forKey: item.id)
            appendToHistory(item)
        }
        refreshCurrentPendingTransfer()

        var expiredOutgoing: [MusicDropTransfer] = []
        activeOutgoingTransfers.removeAll { transfer in
            let expired = (envelopesByTransferId[transfer.id]?.expiresAt ?? .distantFuture) <= now
            if expired {
                var copy = transfer
                copy.state = .failed
                expiredOutgoing.append(copy)
            }
            return expired
        }
        for item in expiredOutgoing {
            envelopesByTransferId.removeValue(forKey: item.id)
            appendToHistory(item)
        }
    }

    /// Returns the full metadata envelope for a transfer if still retained in memory.
    public func envelope(forTransferId transferId: String) -> MusicDropEnvelope? {
        envelopesByTransferId[transferId]
    }

    // MARK: - Private Advertising & Session Setup

    #if canImport(MultipeerConnectivity)
    private func ensureSessionReady() {
        if session != nil, localPeerID != nil, delegateProxy != nil {
            return
        }
        let safeDisplayName = sanitizePeerDisplayName(localIdentity.displayName)
        let peerID = MCPeerID(displayName: safeDisplayName)
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)

        let proxy = MultipeerDelegateProxy(
            session: session,
            onPeerFound: { [weak self] peerID, discoveryInfo in
                Task { @MainActor [weak self] in
                    self?.handlePeerFound(peerID: peerID, discoveryInfo: discoveryInfo)
                }
            },
            onPeerLost: { [weak self] peerDisplayName in
                Task { @MainActor [weak self] in
                    self?.handlePeerLost(peerKey: peerDisplayName)
                }
            },
            onPeerStateChanged: { [weak self] peerID, state in
                Task { @MainActor [weak self] in
                    self?.handlePeerStateChanged(peerID: peerID, state: state)
                }
            },
            onDataReceived: { [weak self] data, peerID in
                Task { @MainActor [weak self] in
                    self?.handleIncomingData(data, from: peerID)
                }
            }
        )

        session.delegate = proxy
        self.localPeerID = peerID
        self.session = session
        self.delegateProxy = proxy
        syncPolicyToProxy()
    }

    private func startAdvertising() {
        ensureSessionReady()
        guard let localPeerID, let delegateProxy else { return }
        stopAdvertising()

        let advertiser = MCNearbyServiceAdvertiser(
            peer: localPeerID,
            discoveryInfo: localIdentity.discoveryInfo,
            serviceType: Self.serviceType
        )
        advertiser.delegate = delegateProxy
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser
    }

    private func stopAdvertising() {
        advertiser?.stopAdvertisingPeer()
        advertiser?.delegate = nil
        advertiser = nil
    }

    private func restartAdvertising() {
        stopAdvertising()
        if discoverability != .off {
            startAdvertising()
        }
    }

    private func syncPolicyToProxy() {
        delegateProxy?.updatePolicy(
            discoverability: discoverability,
            blockedUserIds: blockedUserIds,
            friendUserIds: friendUserIds
        )
    }

    private func transmitWireMessage(_ message: MusicDropWireMessage, to peerID: MCPeerID) throws {
        guard let session else {
            throw SocialError.sessionNotFound("Multipeer session is not initialized.")
        }
        let data = try FirestoreCodableHelpers.makeJSONEncoder().encode(message)
        do {
            try session.send(data, toPeers: [peerID], with: .reliable)
        } catch {
            throw SocialError.networkUnavailable
        }
    }

    private func handlePeerFound(peerID: MCPeerID, discoveryInfo: [String: String]?) {
        let uid = discoveryInfo?["uid"]
        if let uid, blockedUserIds.contains(uid) {
            return
        }
        let peerKey = peerID.displayName
        peerIDByIdentifier[peerKey] = peerID

        let peer = NearbyPeer(
            id: peerKey,
            displayName: discoveryInfo?["dn"] ?? peerID.displayName,
            userId: uid,
            username: discoveryInfo?["un"],
            lastSeenAt: Date()
        )
        if let idx = nearbyPeers.firstIndex(where: { $0.id == peer.id }) {
            nearbyPeers[idx] = peer
        } else {
            nearbyPeers.append(peer)
        }
    }

    private func handlePeerLost(peerKey: String) {
        nearbyPeers.removeAll { $0.id == peerKey }
        peerIDByIdentifier.removeValue(forKey: peerKey)
    }

    private func handlePeerStateChanged(peerID: MCPeerID, state: MCSessionState) {
        let peerKey = peerID.displayName
        peerIDByIdentifier[peerKey] = peerID

        switch state {
        case .connected:
            if let queued = pendingOutgoingByPeerKey.removeValue(forKey: peerKey) {
                for envelope in queued where !envelope.isExpired {
                    do {
                        try transmitWireMessage(.offer(envelope), to: peerID)
                        updateOutgoingTransfer(id: envelope.transferId, state: .awaitingAcceptance, progress: 0.6)
                    } catch {
                        updateOutgoingTransfer(id: envelope.transferId, state: .failed, progress: 0)
                    }
                }
            }
        case .notConnected:
            if let queued = pendingOutgoingByPeerKey.removeValue(forKey: peerKey) {
                for envelope in queued {
                    updateOutgoingTransfer(id: envelope.transferId, state: .failed, progress: 0)
                }
            }
        case .connecting:
            break
        @unknown default:
            break
        }
    }

    private func handleIncomingData(_ data: Data, from peerID: MCPeerID) {
        guard let wireMessage = try? FirestoreCodableHelpers.makeJSONDecoder().decode(MusicDropWireMessage.self, from: data) else {
            return
        }

        switch wireMessage {
        case .offer(let envelope):
            handleIncomingOffer(envelope, from: peerID)
        case .response(let transferId, let accepted):
            if let idx = activeOutgoingTransfers.firstIndex(where: { $0.id == transferId }) {
                var transfer = activeOutgoingTransfers.remove(at: idx)
                transfer.state = accepted ? .completed : .declined
                transfer.progress = accepted ? 1.0 : 0.0
                appendToHistory(transfer)
                envelopesByTransferId.removeValue(forKey: transferId)
            }
        case .cancel(let transferId):
            if let idx = pendingIncomingTransfers.firstIndex(where: { $0.id == transferId }) {
                var transfer = pendingIncomingTransfers.remove(at: idx)
                transfer.state = .declined
                transfer.progress = 0
                refreshCurrentPendingTransfer()
                appendToHistory(transfer)
                envelopesByTransferId.removeValue(forKey: transferId)
            }
        }
    }

    private func handleIncomingOffer(_ envelope: MusicDropEnvelope, from peerID: MCPeerID) {
        // 1. Verify discoverability opt-in.
        guard discoverability != .off else { return }

        // 2. Verify sender identity against block list and friends-only policy BEFORE presenting prompt.
        let senderUid = envelope.senderUserId ?? envelope.payload.senderUserId
        if let senderUid, blockedUserIds.contains(senderUid) {
            try? transmitWireMessage(.response(transferId: envelope.transferId, accepted: false), to: peerID)
            return
        }
        if discoverability == .friendsOnly {
            guard let senderUid, friendUserIds.contains(senderUid) else {
                try? transmitWireMessage(.response(transferId: envelope.transferId, accepted: false), to: peerID)
                return
            }
        }

        // 3. Enforce duplicate transfer prevention and expiration check.
        guard !envelope.isExpired else { return }
        guard !processedTransferIds.contains(envelope.transferId) else { return }
        processedTransferIds.insert(envelope.transferId)
        envelopesByTransferId[envelope.transferId] = envelope

        let peerKey = peerID.displayName
        peerIDByIdentifier[peerKey] = peerID
        let peer = nearbyPeers.first(where: { $0.id == peerKey }) ?? NearbyPeer(
            id: peerKey,
            displayName: envelope.senderDisplayName,
            userId: senderUid,
            username: envelope.senderUsername,
            lastSeenAt: Date()
        )

        // 4. Present for EXPLICIT user approval (never silently accept).
        let incoming = MusicDropTransfer(
            id: envelope.transferId,
            peer: peer,
            direction: .incoming,
            payload: envelope.payload,
            state: .awaitingAcceptance,
            progress: 0.5,
            createdAt: envelope.createdAt
        )
        pendingIncomingTransfers.append(incoming)
        refreshCurrentPendingTransfer()
        scheduleExpirationSweepIfNeeded()
    }
    #else
    private func startAdvertising() {}
    private func stopAdvertising() {}
    private func restartAdvertising() {}
    private func syncPolicyToProxy() {}
    #endif

    private func updateOutgoingTransfer(id: String, state: MusicDropTransfer.State, progress: Double) {
        guard let idx = activeOutgoingTransfers.firstIndex(where: { $0.id == id }) else { return }
        activeOutgoingTransfers[idx].state = state
        activeOutgoingTransfers[idx].progress = progress
        if state == .completed || state == .declined || state == .failed {
            let finished = activeOutgoingTransfers.remove(at: idx)
            appendToHistory(finished)
            envelopesByTransferId.removeValue(forKey: id)
        }
    }

    private func refreshCurrentPendingTransfer() {
        pendingIncomingTransfer = pendingIncomingTransfers.first
    }

    private func appendToHistory(_ transfer: MusicDropTransfer) {
        transferHistory.insert(transfer, at: 0)
        if transferHistory.count > Self.maxHistoryCount {
            transferHistory = Array(transferHistory.prefix(Self.maxHistoryCount))
        }
    }

    private func scheduleExpirationSweepIfNeeded() {
        guard expirationTask == nil else { return }
        expirationTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                if self.pendingIncomingTransfers.isEmpty && self.activeOutgoingTransfers.isEmpty {
                    break
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self.pruneExpiredTransfers()
            }
            self?.expirationTask = nil
        }
    }

    private func sanitizePeerDisplayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = trimmed.isEmpty ? "OpenTune" : trimmed
        // MCPeerID displayName must be <= 63 UTF-8 bytes.
        let truncated = String(decoding: fallback.utf8.prefix(60), as: UTF8.self)
        return truncated.isEmpty ? "OpenTune" : truncated
    }
}

// MARK: - Multipeer Delegate Proxy

#if canImport(MultipeerConnectivity)
private struct MultipeerPolicyState: Sendable {
    var discoverability: MusicDropDiscoverability = .off
    var blockedUserIds: Set<String> = []
    var friendUserIds: Set<String> = []
}

/// Thread-safe `NSObject` delegate bridge isolating `MultipeerConnectivity` callbacks
/// from `@MainActor` `MusicDropService`.
private final class MultipeerDelegateProxy: NSObject, @unchecked Sendable,
    MCSessionDelegate,
    MCNearbyServiceAdvertiserDelegate,
    MCNearbyServiceBrowserDelegate
{
    private let session: MCSession
    private let policyLock = OSAllocatedUnfairLock(initialState: MultipeerPolicyState())

    private let onPeerFound: @Sendable (MCPeerID, [String: String]?) -> Void
    private let onPeerLost: @Sendable (String) -> Void
    private let onPeerStateChanged: @Sendable (MCPeerID, MCSessionState) -> Void
    private let onDataReceived: @Sendable (Data, MCPeerID) -> Void

    init(
        session: MCSession,
        onPeerFound: @escaping @Sendable (MCPeerID, [String: String]?) -> Void,
        onPeerLost: @escaping @Sendable (String) -> Void,
        onPeerStateChanged: @escaping @Sendable (MCPeerID, MCSessionState) -> Void,
        onDataReceived: @escaping @Sendable (Data, MCPeerID) -> Void
    ) {
        self.session = session
        self.onPeerFound = onPeerFound
        self.onPeerLost = onPeerLost
        self.onPeerStateChanged = onPeerStateChanged
        self.onDataReceived = onDataReceived
        super.init()
    }

    func updatePolicy(
        discoverability: MusicDropDiscoverability,
        blockedUserIds: Set<String>,
        friendUserIds: Set<String>
    ) {
        policyLock.withLock { state in
            state.discoverability = discoverability
            state.blockedUserIds = blockedUserIds
            state.friendUserIds = friendUserIds
        }
    }

    // MARK: MCNearbyServiceAdvertiserDelegate

    func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let policy = policyLock.withLock { $0 }
        guard policy.discoverability != .off else {
            invitationHandler(false, nil)
            return
        }

        let senderIdentity: MusicDropLocalIdentity? = context.flatMap {
            try? FirestoreCodableHelpers.makeJSONDecoder().decode(MusicDropLocalIdentity.self, from: $0)
        }
        if let uid = senderIdentity?.userId {
            if policy.blockedUserIds.contains(uid) {
                invitationHandler(false, nil)
                return
            }
            if policy.discoverability == .friendsOnly && !policy.friendUserIds.contains(uid) {
                invitationHandler(false, nil)
                return
            }
        } else if policy.discoverability == .friendsOnly {
            invitationHandler(false, nil)
            return
        }

        // Accept encrypted transport connection only; the actual MusicDrop transfer still
        // requires explicit user approval once the metadata envelope arrives.
        invitationHandler(true, session)
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        SocialLogger.sync.error("MusicDrop failed to start advertising: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
    }

    // MARK: MCNearbyServiceBrowserDelegate

    func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        onPeerFound(peerID, info)
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        onPeerLost(peerID.displayName)
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        SocialLogger.sync.error("MusicDrop failed to start browsing: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
    }

    // MARK: MCSessionDelegate

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        onPeerStateChanged(peerID, state)
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        onDataReceived(data, peerID)
    }

    func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {
        // MusicDrop never streams raw audio files.
        stream.close()
    }

    func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {
        // MusicDrop transfers metadata/links only; cancel any unexpected file resource transfers.
        progress.cancel()
    }

    func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {
        if let localURL {
            try? FileManager.default.removeItem(at: localURL)
        }
    }
}
#endif
