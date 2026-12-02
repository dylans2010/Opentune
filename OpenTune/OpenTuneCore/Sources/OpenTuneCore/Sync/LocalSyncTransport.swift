import Combine
import CryptoKit
import Foundation
#if canImport(Network)
import Network
#endif

public enum LocalSyncError: LocalizedError, Sendable {
    case notRunning
    case deviceNotPaired(String)
    case peerUnavailable(String)
    case invalidFrame
    case connectionFailed(String)
    case unexpectedResponse
    case unauthorized
    case timedOut
    case pairingInProgress

    public var errorDescription: String? {
        switch self {
        case .notRunning:
            return "Local sync is not running."
        case .deviceNotPaired(let id):
            return "Device \(id) is not paired."
        case .peerUnavailable(let id):
            return "The device \(id) is not reachable on the local network."
        case .invalidFrame:
            return "Received an invalid sync frame."
        case .connectionFailed(let reason):
            return "Sync connection failed: \(reason)"
        case .unexpectedResponse:
            return "Received an unexpected response from the other device."
        case .unauthorized:
            return "The other device could not be authenticated."
        case .timedOut:
            return "The other device did not respond in time."
        case .pairingInProgress:
            return "A pairing request is already waiting for approval."
        }
    }
}

public enum LocalSyncFraming {
    private static let maxFrameBytes = 64 * 1024 * 1024

    public static func encodeFrame(_ message: SyncWireMessage) throws -> Data {
        let encoder = JSONEncoder()
        let payload = try encoder.encode(message)
        var length = UInt32(payload.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(payload)
        return frame
    }

    public static func decodeFrames(from buffer: inout Data) throws -> [SyncWireMessage] {
        var messages: [SyncWireMessage] = []
        let decoder = JSONDecoder()

        while buffer.count >= 4 {
            let lengthBytes = buffer.prefix(4)
            let rawLength = lengthBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let frameLength = Int(rawLength)
            guard frameLength > 0, frameLength <= maxFrameBytes else {
                throw LocalSyncError.invalidFrame
            }
            guard buffer.count >= 4 + frameLength else {
                break
            }
            let start = buffer.index(buffer.startIndex, offsetBy: 4)
            let end = buffer.index(start, offsetBy: frameLength)
            let payload = Data(buffer[start..<end])
            buffer.removeFirst(4 + frameLength)
            messages.append(try decoder.decode(SyncWireMessage.self, from: payload))
        }

        return messages
    }
}

/// Local-network pairing and library sync.
///
/// Pairing is a deterministic state machine: one request ID per attempt, one
/// prompt per request, a single approval that advances the existing session,
/// and no discovery restart. The six-digit code comes from an ephemeral X25519
/// transcript, so both devices show the same code and a man-in-the-middle
/// produces a mismatch.
@MainActor
public final class LocalSyncTransport: ObservableObject {
    public static let serviceType = "_opentune-sync._tcp"

    @Published public private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    @Published public private(set) var pairedDevices: [PairedDevice] = []
    @Published public private(set) var remotePresences: [String: RemotePlaybackPresence] = [:]
    @Published public private(set) var pairingSessions: [PairingSession] = []
    @Published public private(set) var incomingPairRequest: PairingSession?
    @Published public private(set) var outgoingPairRequest: PairingSession?
    @Published public private(set) var isRunning = false
    @Published public private(set) var lastSyncStatus: String?
    @Published public private(set) var isSyncing = false

    public var onReceiveSyncPayload: (@Sendable (SyncPayload) async -> Void)?
    /// Applies a merged document. The transport never writes the library itself.
    public var onMergeLibraryDocument: (@Sendable (LibraryDocument) async -> Void)?
    public var localLibraryProvider: (@Sendable () async -> SyncPayload)?
    public var autoSyncOnConnect = true

    private let store: PairedDeviceStore
    private var localDeviceID: String = ""
    private var localDeviceName: String = ""
    private var localPlatform: SyncDevicePlatform = .iOS

    private var registry = PairingSessionRegistry()
    private var outgoingPrivateKeys: [String: Curve25519.KeyAgreement.PrivateKey] = [:]
    private var outgoingTranscripts: [String: Data] = [:]
    private var outgoingPairingKeys: [String: SymmetricKey] = [:]
    private var outgoingPeerKeys: [String: Data] = [:]
    private var outgoingChannels: [String: SyncMessageChannel] = [:]

    private var incomingPrivateKeys: [String: Curve25519.KeyAgreement.PrivateKey] = [:]
    private var incomingSharedSecrets: [String: Data] = [:]
    private var incomingTranscripts: [String: Data] = [:]
    private var incomingPairingKeys: [String: SymmetricKey] = [:]
    private var incomingConnections: [String: UncheckedConnectionBox] = [:]
    private var cachedChallenges: [String: SyncWireMessage] = [:]
    private var cachedResponses: [String: SyncWireMessage] = [:]
    private var pairingTimeouts: [String: Task<Void, Never>] = [:]
    /// Maps an inbound connection to the sync request it is serving so the
    /// acknowledgement echoes the initiator's request ID.
    private var pendingSyncRequestIDs: [ObjectIdentifier: String] = [:]

    private var autoSyncedPeers: Set<String> = []
    private var presenceThrottle: [String: Date] = [:]

    #if canImport(Network)
    private let networkQueue = DispatchQueue(label: "opentune.localsync.network")
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var peerEndpoints: [String: NWEndpoint] = [:]
    private var activeConnections: [UUID: UncheckedConnectionBox] = [:]
    #endif

    public init(store: PairedDeviceStore = PairedDeviceStore()) {
        self.store = store
    }

    public func start(deviceName: String, platform: SyncDevicePlatform) {
        guard !isRunning else { return }
        localDeviceName = deviceName
        localPlatform = platform
        isRunning = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            let id = await store.localIdentity()
            let devices = await store.pairedDevices()
            guard self.isRunning else { return }
            self.localDeviceID = id
            self.pairedDevices = devices
            #if canImport(Network)
            self.startListener(deviceID: id, deviceName: deviceName, platform: platform)
            self.startBrowser(localDeviceID: id)
            #endif
        }
    }

    public func stop() {
        isRunning = false
        incomingPairRequest = nil
        outgoingPairRequest = nil
        #if canImport(Network)
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        for box in activeConnections.values { box.connection.cancel() }
        for box in incomingConnections.values { box.connection.cancel() }
        for channel in outgoingChannels.values { channel.close() }
        activeConnections.removeAll()
        incomingConnections.removeAll()
        outgoingChannels.removeAll()
        peerEndpoints.removeAll()
        #endif
        for task in pairingTimeouts.values { task.cancel() }
        pairingTimeouts.removeAll()
        registry = PairingSessionRegistry()
        pairingSessions = []
        incomingPairRequest = nil
        outgoingPairRequest = nil
        outgoingPrivateKeys.removeAll()
        outgoingTranscripts.removeAll()
        outgoingPairingKeys.removeAll()
        outgoingPeerKeys.removeAll()
        incomingPrivateKeys.removeAll()
        incomingSharedSecrets.removeAll()
        incomingTranscripts.removeAll()
        incomingPairingKeys.removeAll()
        cachedChallenges.removeAll()
        cachedResponses.removeAll()
        pendingSyncRequestIDs.removeAll()
        autoSyncedPeers.removeAll()
        presenceThrottle.removeAll()
        remotePresences.removeAll()
        discoveredPeers = []
    }

    // MARK: - Pairing API

    @discardableResult
    public func requestPair(with peer: DiscoveredSyncPeer) -> String {
        let session = registry.beginOutgoing(
            requestID: UUID().uuidString,
            peerID: peer.deviceID,
            peerName: peer.name,
            platform: peer.platform
        )
        let requestID = session.id
        publishPairing()
        // A second tap must not restart a pairing that is already in flight.
        // The state can already be .awaitingApproval by the time the user taps
        // again, so the started-flow marker is the authoritative guard.
        guard registry.session(requestID)?.state == .requestSent,
              outgoingPrivateKeys[requestID] == nil else {
            return requestID
        }
        guard isRunning else {
            failPairing(requestID, message: "Local sync is not running.")
            return session.id
        }
        #if canImport(Network)
        guard let endpoint = peerEndpoints[peer.deviceID] else {
            failPairing(requestID, message: "\(peer.name) is not reachable right now.")
            return session.id
        }
        let keyPair = PairingCrypto.makeKeyPair()
        outgoingPrivateKeys[requestID] = keyPair.privateKey
        schedulePairingTimeout(requestID)

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runOutgoingPairing(
                requestID: requestID,
                peer: peer,
                endpoint: endpoint,
                publicKey: keyPair.publicKey
            )
        }
        #else
        failPairing(requestID, message: "Local networking is unavailable.")
        #endif
        return requestID
    }

    public func approvePairing(requestID: String) {
        guard let session = registry.session(requestID),
              session.direction == .incoming,
              session.state == .awaitingApproval else { return }
        #if canImport(Network)
        guard let box = incomingConnections[requestID],
              let transcript = incomingTranscripts[requestID],
              let pairingKey = incomingPairingKeys[requestID] else {
            failPairing(requestID, message: "The pairing connection closed before approval.")
            return
        }
        let secret = SyncAuth.generateSharedSecret()
        _ = registry.transition(requestID, to: .approved)
        _ = registry.transition(requestID, to: .authenticating)
        _ = registry.transition(requestID, to: .connecting)
        publishPairing()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let encrypted = try PairingCrypto.seal(
                    Data(secret.utf8),
                    key: pairingKey,
                    authenticating: transcript
                )
                let response = SyncWireMessage.pairResponse(
                    requestID: requestID,
                    accepted: true,
                    deviceID: self.localDeviceID,
                    encryptedSecret: encrypted,
                    error: nil
                )
                self.cachedResponses[requestID] = response
                // The approval owns this connection now; a close transition
                // must not turn a successful pairing into a failure.
                self.incomingConnections.removeValue(forKey: requestID)
                try await self.sendAndClose(response, on: box.connection)
                let device = PairedDevice(
                    id: session.peerID,
                    name: session.peerName,
                    platform: session.platform,
                    pairedAt: Date(),
                    lastSyncedAt: nil,
                    sharedSecret: secret
                )
                await self.store.save(device)
                self.pairedDevices = await self.store.pairedDevices()
                _ = self.registry.transition(requestID, to: .paired)
                self.lastSyncStatus = "Paired with \(session.peerName)"
                self.finishPairingCleanup(requestID)
                self.publishPairing()
                self.scheduleAutoSyncAfterPairing(session.peerID)
            } catch {
                self.failPairing(requestID, message: error.localizedDescription)
            }
        }
        #else
        failPairing(requestID, message: "Local networking is unavailable.")
        #endif
    }

    public func rejectPairing(requestID: String) {
        guard let session = registry.session(requestID) else { return }
        _ = registry.transition(requestID, to: .rejected, error: "The request was declined.")
        publishPairing()
        #if canImport(Network)
        if session.direction == .incoming, let box = incomingConnections.removeValue(forKey: requestID) {
            let response = SyncWireMessage.pairResponse(
                requestID: requestID,
                accepted: false,
                deviceID: localDeviceID,
                encryptedSecret: nil,
                error: "The request was declined."
            )
            cachedResponses[requestID] = response
            Task { @MainActor [weak self] in
                try? await self?.sendAndClose(response, on: box.connection)
            }
        } else if session.direction == .outgoing, let channel = outgoingChannels.removeValue(forKey: requestID) {
            let cancel = SyncWireMessage.pairCancel(
                requestID: requestID,
                deviceID: localDeviceID,
                reason: "The request was cancelled."
            )
            Task { @MainActor in
                try? await channel.send(cancel, closeAfter: true)
            }
        }
        #endif
        finishPairingCleanup(requestID)
    }

    public func cancelPairing(requestID: String) {
        if let session = registry.session(requestID), !session.state.isTerminal {
            _ = registry.transition(requestID, to: .cancelled, error: "Pairing was cancelled.")
        }
        publishPairing()
        #if canImport(Network)
        if let channel = outgoingChannels.removeValue(forKey: requestID) {
            let cancel = SyncWireMessage.pairCancel(
                requestID: requestID,
                deviceID: localDeviceID,
                reason: "Pairing was cancelled."
            )
            Task { @MainActor in
                try? await channel.send(cancel, closeAfter: true)
            }
        }
        if let box = incomingConnections.removeValue(forKey: requestID) {
            let response = SyncWireMessage.pairResponse(
                requestID: requestID,
                accepted: false,
                deviceID: localDeviceID,
                encryptedSecret: nil,
                error: "Pairing was cancelled."
            )
            Task { @MainActor [weak self] in
                try? await self?.sendAndClose(response, on: box.connection)
            }
        }
        #endif
        finishPairingCleanup(requestID)
    }

    public func pairingSession(id: String) -> PairingSession? {
        registry.session(id)
    }

    public func unpair(deviceID: String) {
        remotePresences.removeValue(forKey: deviceID)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.store.remove(id: deviceID)
            self.pairedDevices = await self.store.pairedDevices()
            self.lastSyncStatus = "Device removed"
        }
    }

    // MARK: - Sync

    public func syncNow(with deviceID: String) async throws {
        guard isRunning else { throw LocalSyncError.notRunning }
        guard !isSyncing else { throw LocalSyncError.pairingInProgress }
        guard let device = await store.device(id: deviceID), !device.sharedSecret.isEmpty else {
            throw LocalSyncError.deviceNotPaired(deviceID)
        }
        #if canImport(Network)
        guard let endpoint = peerEndpoints[deviceID] else {
            throw LocalSyncError.peerUnavailable(deviceID)
        }
        isSyncing = true
        defer { isSyncing = false }

        let localPayload = await currentPayload()
        let channel = try await openChannel(to: endpoint)
        defer { channel.close() }
        let requestID = UUID().uuidString
        let token = SyncAuth.token(
            for: Data("sync-request|\(requestID)|\(localDeviceID)".utf8),
            sharedSecret: device.sharedSecret
        )
        try await channel.send(.syncRequest(requestID: requestID, deviceID: localDeviceID, authToken: token))

        let timeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            channel.close()
        }
        defer { timeout.cancel() }

        var merged: LibraryDocument?
        var completed = false
        for await message in channel.messages {
            switch message {
            case .syncPayload(let sealed, let senderID):
                guard senderID == deviceID else { continue }
                let remotePayload = try PairingCrypto.openSync(
                    SyncPayload.self,
                    from: sealed,
                    sharedSecret: device.sharedSecret,
                    purpose: "sync-payload"
                )
                let document = LibrarySyncMerger.merge(local: localPayload.library, remote: remotePayload.library)
                merged = document
                if let handler = onMergeLibraryDocument {
                    await handler(document)
                }
                if let handler = onReceiveSyncPayload {
                    await handler(SyncPayload(
                        library: document,
                        settings: remotePayload.settings,
                        sentAt: Date(),
                        senderName: remotePayload.senderName,
                        senderDeviceID: remotePayload.senderDeviceID
                    ))
                }
                let outgoing = SyncPayload(
                    library: document,
                    settings: localPayload.settings,
                    sentAt: Date(),
                    senderName: localDeviceName,
                    senderDeviceID: localDeviceID
                )
                let sealedResponse = try PairingCrypto.sealSync(
                    outgoing,
                    sharedSecret: device.sharedSecret,
                    purpose: "sync-payload"
                )
                try await channel.send(.syncPayload(sealedResponse, deviceID: localDeviceID))

            case .syncAck(let ackID, _, let syncedAt):
                guard ackID == requestID else { continue }
                await store.markSynced(id: deviceID, date: syncedAt)
                pairedDevices = await store.pairedDevices()
                lastSyncStatus = "Synced with \(device.name)"
                completed = true

            default:
                break
            }
            if completed { break }
        }

        guard completed, merged != nil else { throw LocalSyncError.timedOut }
        #else
        throw LocalSyncError.peerUnavailable(deviceID)
        #endif
    }

    public func broadcastPresence(_ presence: RemotePlaybackPresence) {
        #if canImport(Network)
        guard isRunning else { return }
        let now = Date()
        if let last = presenceThrottle[presence.deviceID], now.timeIntervalSince(last) < 1.5 { return }
        presenceThrottle[presence.deviceID] = now
        for device in pairedDevices {
            guard !device.sharedSecret.isEmpty, let endpoint = peerEndpoints[device.id] else { continue }
            let token = presenceToken(for: presence, secret: device.sharedSecret)
            sendOneWay(to: endpoint, message: .presence(presence, authToken: token))
        }
        #endif
    }

    // MARK: - Pairing internals

    private func runOutgoingPairing(
        requestID: String,
        peer: DiscoveredSyncPeer,
        endpoint: NWEndpoint,
        publicKey: Data
    ) async {
        #if canImport(Network)
        let channel: SyncMessageChannel
        do {
            channel = try await openChannel(to: endpoint)
        } catch {
            failPairing(requestID, message: error.localizedDescription)
            return
        }
        outgoingChannels[requestID] = channel
        do {
            try await channel.send(.pairRequest(
                requestID: requestID,
                deviceID: localDeviceID,
                name: localDeviceName,
                platform: localPlatform,
                publicKey: publicKey,
                protocolVersion: PairingCrypto.protocolVersion
            ))
        } catch {
            failPairing(requestID, message: error.localizedDescription)
            return
        }

        var pairingKey: SymmetricKey?
        var transcript: Data?

        for await message in channel.messages {
            switch message {
            case .pairChallenge(let challengeID, _, let responderKey, let code, let version):
                guard challengeID == requestID else { continue }
                guard version == PairingCrypto.protocolVersion else {
                    failPairing(requestID, message: "The other device needs an app update before pairing.")
                    return
                }
                guard let privateKey = outgoingPrivateKeys[requestID] else { return }
                do {
                    let shared = try PairingCrypto.sharedSecret(privateKey: privateKey, peerPublicKey: responderKey)
                    let transcriptValue = PairingCrypto.transcript(
                        requestID: requestID,
                        initiatorPublicKey: publicKey,
                        responderPublicKey: responderKey
                    )
                    let key = PairingCrypto.pairingKey(sharedSecret: shared, transcript: transcriptValue)
                    let derivedCode = PairingCrypto.verificationCode(pairingKey: key, transcript: transcriptValue)
                    guard derivedCode == code else {
                        failPairing(requestID, message: "The pairing code did not match. Try again on a network you trust.")
                        return
                    }
                    pairingKey = key
                    transcript = transcriptValue
                    outgoingPeerKeys[requestID] = responderKey
                    outgoingTranscripts[requestID] = transcriptValue
                    outgoingPairingKeys[requestID] = key
                    _ = registry.transition(requestID, to: .awaitingApproval, code: derivedCode)
                    publishPairing()
                    lastSyncStatus = "Compare code \(derivedCode) on both devices"
                } catch {
                    failPairing(requestID, message: error.localizedDescription)
                    return
                }

            case .pairResponse(let responseID, let accepted, let remoteID, let encryptedSecret, let error):
                guard responseID == requestID else { continue }
                guard accepted else {
                    let message = error ?? "\(peer.name) declined the request."
                    _ = registry.transition(requestID, to: .rejected, error: message)
                    lastSyncStatus = message
                    finishPairingCleanup(requestID)
                    publishPairing()
                    channel.close()
                    return
                }
                guard let pairingKey, let transcript else {
                    failPairing(requestID, message: "The other device skipped key verification.")
                    return
                }
                guard let encryptedSecret else {
                    failPairing(requestID, message: "The other device did not send a secure key.")
                    return
                }
                do {
                    let opened = try PairingCrypto.open(encryptedSecret, key: pairingKey, authenticating: transcript)
                    guard let secret = String(data: opened, encoding: .utf8), !secret.isEmpty else {
                        failPairing(requestID, message: "The pairing key was invalid.")
                        return
                    }
                    _ = registry.transition(requestID, to: .approved)
                    _ = registry.transition(requestID, to: .authenticating)
                    _ = registry.transition(requestID, to: .connecting)
                    let device = PairedDevice(
                        id: remoteID,
                        name: peer.name,
                        platform: peer.platform,
                        pairedAt: Date(),
                        lastSyncedAt: nil,
                        sharedSecret: secret
                    )
                    await store.save(device)
                    pairedDevices = await store.pairedDevices()
                    _ = registry.transition(requestID, to: .paired)
                    lastSyncStatus = "Paired with \(peer.name)"
                    finishPairingCleanup(requestID)
                    publishPairing()
                    channel.close()
                    scheduleAutoSyncAfterPairing(remoteID)
                    return
                } catch {
                    failPairing(requestID, message: error.localizedDescription)
                    return
                }

            case .pairCancel(let cancelID, _, let reason):
                guard cancelID == requestID else { continue }
                failPairing(requestID, message: reason ?? "The other device cancelled pairing.")
                return

            default:
                break
            }
        }

        if registry.session(requestID)?.state.isTerminal != true {
            failPairing(requestID, message: "\(peer.name) closed the pairing connection.")
        }
        #endif
    }

    private func handlePairRequest(
        _ message: SyncWireMessage,
        on connection: NWConnection,
        requestID: String,
        peerID: String,
        name: String,
        platform: SyncDevicePlatform,
        publicKey: Data,
        version: Int
    ) async {
        guard version == PairingCrypto.protocolVersion else {
            let response = SyncWireMessage.pairResponse(
                requestID: requestID,
                accepted: false,
                deviceID: localDeviceID,
                encryptedSecret: nil,
                error: "This device needs an app update before pairing."
            )
            try? await sendAndClose(response, on: connection)
            return
        }

        let keys = PairingCrypto.makeKeyPair()
        do {
            let shared = try PairingCrypto.sharedSecret(privateKey: keys.privateKey, peerPublicKey: publicKey)
            let transcript = PairingCrypto.transcript(
                requestID: requestID,
                initiatorPublicKey: publicKey,
                responderPublicKey: keys.publicKey
            )
            let pairingKey = PairingCrypto.pairingKey(sharedSecret: shared, transcript: transcript)
            let code = PairingCrypto.verificationCode(pairingKey: pairingKey, transcript: transcript)

            let registration = registry.receiveIncoming(
                requestID: requestID,
                peerID: peerID,
                peerName: name,
                platform: platform,
                code: code
            )
            switch registration {
            case .created:
                incomingPrivateKeys[requestID] = keys.privateKey
                incomingSharedSecrets[requestID] = shared
                incomingTranscripts[requestID] = transcript
                incomingPairingKeys[requestID] = pairingKey
                incomingConnections[requestID] = UncheckedConnectionBox(connection)
                let challenge = SyncWireMessage.pairChallenge(
                    requestID: requestID,
                    deviceID: localDeviceID,
                    publicKey: keys.publicKey,
                    verificationCode: code,
                    protocolVersion: PairingCrypto.protocolVersion
                )
                cachedChallenges[requestID] = challenge
                try await send(challenge, on: connection)
                schedulePairingTimeout(requestID)
                publishPairing()

            case .duplicate:
                if let cached = cachedResponses[requestID] {
                    try? await sendAndClose(cached, on: connection)
                } else if let cached = cachedChallenges[requestID] {
                    try? await send(cached, on: connection)
                } else {
                    let response = SyncWireMessage.pairResponse(
                        requestID: requestID,
                        accepted: false,
                        deviceID: localDeviceID,
                        encryptedSecret: nil,
                        error: "This request was already handled."
                    )
                    try? await sendAndClose(response, on: connection)
                }

            case .busy:
                let response = SyncWireMessage.pairResponse(
                    requestID: requestID,
                    accepted: false,
                    deviceID: localDeviceID,
                    encryptedSecret: nil,
                    error: "A pairing request is already waiting for approval on this device."
                )
                try? await sendAndClose(response, on: connection)
            }
        } catch {
            let response = SyncWireMessage.pairResponse(
                requestID: requestID,
                accepted: false,
                deviceID: localDeviceID,
                encryptedSecret: nil,
                error: error.localizedDescription
            )
            try? await sendAndClose(response, on: connection)
        }
    }

    private func scheduleAutoSyncAfterPairing(_ peerID: String) {
        guard autoSyncOnConnect, !peerID.isEmpty, peerID != localDeviceID else { return }
        // Both sides finish pairing at nearly the same time; only one of them
        // starts the first sync so the handshake is not raced.
        guard localDeviceID < peerID else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.isRunning, !self.isSyncing else { return }
            guard self.pairedDevices.contains(where: { $0.id == peerID }) else { return }
            do {
                try await self.syncNow(with: peerID)
            } catch {
                // Pairing succeeded even if the first sync has to wait for a
                // later connection; do not surface this as a pairing failure.
                self.lastSyncStatus = "Paired. Sync will run when the other device is reachable."
            }
        }
    }

    private func schedulePairingTimeout(_ requestID: String) {
        pairingTimeouts[requestID]?.cancel()
        pairingTimeouts[requestID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self else { return }
            guard let session = self.registry.session(requestID), !session.state.isTerminal else { return }
            _ = self.registry.transition(
                requestID,
                to: .expired,
                error: "The pairing request expired. Start a new pairing request."
            )
            self.lastSyncStatus = "Pairing request expired."
            self.finishPairingCleanup(requestID)
            self.publishPairing()
        }
    }

    private func failPairing(_ requestID: String, message: String) {
        guard let session = registry.session(requestID), !session.state.isTerminal else { return }
        _ = registry.transition(requestID, to: .failed, error: message)
        lastSyncStatus = message
        publishPairing()
        finishPairingCleanup(requestID)
    }

    private func finishPairingCleanup(_ requestID: String) {
        pairingTimeouts[requestID]?.cancel()
        pairingTimeouts.removeValue(forKey: requestID)
        outgoingPrivateKeys.removeValue(forKey: requestID)
        outgoingTranscripts.removeValue(forKey: requestID)
        outgoingPairingKeys.removeValue(forKey: requestID)
        outgoingPeerKeys.removeValue(forKey: requestID)
        incomingPrivateKeys.removeValue(forKey: requestID)
        incomingSharedSecrets.removeValue(forKey: requestID)
        incomingTranscripts.removeValue(forKey: requestID)
        incomingPairingKeys.removeValue(forKey: requestID)
        if let channel = outgoingChannels.removeValue(forKey: requestID) {
            channel.close()
        }
        if let box = incomingConnections.removeValue(forKey: requestID) {
            box.connection.cancel()
        }
    }

    private func publishPairing() {
        pairingSessions = registry.sessions.values.sorted { $0.createdAt < $1.createdAt }
        incomingPairRequest = registry.pendingIncoming
        outgoingPairRequest = registry.pendingOutgoing
    }

    // MARK: - Network receive

    #if canImport(Network)
    private func startListener(deviceID: String, deviceName: String, platform: SyncDevicePlatform) {
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let listener = try NWListener(using: parameters)
            let txt = NWTXTRecord([
                "deviceID": deviceID,
                "name": deviceName,
                "platform": platform.rawValue,
                "version": String(PairingCrypto.protocolVersion),
            ])
            listener.service = NWListener.Service(name: deviceName, type: Self.serviceType, txtRecord: txt)
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    Task { @MainActor [weak self] in
                        self?.lastSyncStatus = "Sync listener error: \(error.localizedDescription)"
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.handleIncomingConnection(connection)
                }
            }
            listener.start(queue: networkQueue)
            self.listener = listener
        } catch {
            lastSyncStatus = "Failed to start the sync listener: \(error.localizedDescription)"
        }
    }

    private func startBrowser(localDeviceID: String) {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                self?.processBrowseResults(results, localDeviceID: localDeviceID)
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Task { @MainActor [weak self] in
                    self?.lastSyncStatus = "Sync browser error: \(error.localizedDescription)"
                }
            }
        }
        browser.start(queue: networkQueue)
        self.browser = browser
    }

    private func processBrowseResults(_ results: Set<NWBrowser.Result>, localDeviceID: String) {
        var peers: [DiscoveredSyncPeer] = []
        var endpoints: [String: NWEndpoint] = [:]

        for result in results {
            guard case let .service(serviceName, _, _, _) = result.endpoint else { continue }
            guard case let .bonjour(txtRecord) = result.metadata else { continue }
            guard let peerDeviceID = txtRecord["deviceID"], !peerDeviceID.isEmpty, peerDeviceID != localDeviceID else {
                continue
            }
            let peerName = txtRecord["name"] ?? serviceName
            let platform = txtRecord["platform"].flatMap(SyncDevicePlatform.init(rawValue:)) ?? .iOS
            let peer = DiscoveredSyncPeer(
                id: serviceName,
                deviceID: peerDeviceID,
                name: peerName,
                platform: platform
            )
            peers.append(peer)
            endpoints[peerDeviceID] = result.endpoint
        }

        peers.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.peerEndpoints = endpoints
        self.discoveredPeers = peers

        if autoSyncOnConnect {
            let pairedIDs = Set(pairedDevices.map(\.id))
            for (id, _) in endpoints where pairedIDs.contains(id) && !autoSyncedPeers.contains(id) {
                guard localDeviceID < id else { continue }
                autoSyncedPeers.insert(id)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard let self, self.isRunning else { return }
                    try? await self.syncNow(with: id)
                }
            }
        }
    }

    private func incomingConnectionClosed(_ box: UncheckedConnectionBox) {
        let requestIDs = incomingConnections.compactMap { key, value in
            value === box ? key : nil
        }
        for requestID in requestIDs {
            if let session = registry.session(requestID), !session.state.isTerminal {
                _ = registry.transition(
                    requestID,
                    to: .failed,
                    error: "The other device closed the pairing connection."
                )
                lastSyncStatus = "Pairing with \(session.peerName) was interrupted."
                publishPairing()
            }
            finishPairingCleanup(requestID)
        }
        pendingSyncRequestIDs.removeValue(forKey: ObjectIdentifier(box.connection))
    }

    private func handleIncomingConnection(_ connection: NWConnection) {
        let connectionID = UUID()
        let box = UncheckedConnectionBox(connection)
        activeConnections[connectionID] = box

        let bufferBox = ReceiveBufferBox()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connectionID)
                    self?.incomingConnectionClosed(box)
                }
            default:
                break
            }
        }
        connection.start(queue: networkQueue)
        receiveLoop(on: box, connectionID: connectionID, bufferBox: bufferBox)
    }

    private nonisolated func receiveLoop(on box: UncheckedConnectionBox, connectionID: UUID, bufferBox: ReceiveBufferBox) {
        box.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                do {
                    let messages = try bufferBox.appendAndDecode(data)
                    for message in messages {
                        Task { @MainActor [weak self] in
                            await self?.handleWireMessage(message, on: box.connection)
                        }
                    }
                } catch {
                    box.connection.cancel()
                    Task { @MainActor [weak self] in
                        self?.activeConnections.removeValue(forKey: connectionID)
                    }
                    return
                }
            }

            if isComplete || error != nil {
                box.connection.cancel()
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connectionID)
                }
                return
            }

            self?.receiveLoop(on: box, connectionID: connectionID, bufferBox: bufferBox)
        }
    }

    private func handleWireMessage(_ message: SyncWireMessage, on connection: NWConnection) async {
        switch message {
        case .hello(let deviceID, let name, let platform, _):
            if let existing = discoveredPeers.firstIndex(where: { $0.deviceID == deviceID }) {
                discoveredPeers[existing].name = name
                discoveredPeers[existing].platform = platform
            }

        case .pairRequest(let requestID, let peerID, let name, let platform, let publicKey, let version):
            await handlePairRequest(
                message,
                on: connection,
                requestID: requestID,
                peerID: peerID,
                name: name,
                platform: platform,
                publicKey: publicKey,
                version: version
            )

        case .pairChallenge, .pairResponse:
            break

        case .pairCancel(let requestID, _, let reason):
            guard let session = registry.session(requestID), session.direction == .incoming else { return }
            if !session.state.isTerminal {
                _ = registry.transition(
                    requestID,
                    to: session.state == .awaitingApproval ? .cancelled : .failed,
                    error: reason ?? "The other device cancelled pairing."
                )
            }
            finishPairingCleanup(requestID)
            publishPairing()

        case .syncRequest(let requestID, let peerID, let authToken):
            guard let device = await store.device(id: peerID), !device.sharedSecret.isEmpty else {
                connection.cancel()
                return
            }
            let requestData = Data("sync-request|\(requestID)|\(peerID)".utf8)
            guard SyncAuth.verify(token: authToken, payload: requestData, sharedSecret: device.sharedSecret) else {
                lastSyncStatus = "Rejected an unauthenticated sync request."
                connection.cancel()
                return
            }
            pendingSyncRequestIDs[ObjectIdentifier(connection)] = requestID
            let payload = await currentPayload()
            do {
                let sealed = try PairingCrypto.sealSync(
                    payload,
                    sharedSecret: device.sharedSecret,
                    purpose: "sync-payload"
                )
                try await send(.syncPayload(sealed, deviceID: localDeviceID), on: connection)
            } catch {
                lastSyncStatus = "Could not encrypt the sync response: \(error.localizedDescription)"
                connection.cancel()
            }

        case .syncPayload(let sealed, let senderID):
            guard let device = await store.device(id: senderID), !device.sharedSecret.isEmpty else {
                connection.cancel()
                return
            }
            do {
                let remote = try PairingCrypto.openSync(
                    SyncPayload.self,
                    from: sealed,
                    sharedSecret: device.sharedSecret,
                    purpose: "sync-payload"
                )
                let local = await currentPayload()
                let merged = LibrarySyncMerger.merge(local: local.library, remote: remote.library)
                if let handler = onMergeLibraryDocument {
                    await handler(merged)
                }
                if let handler = onReceiveSyncPayload {
                    await handler(SyncPayload(
                        library: merged,
                        settings: remote.settings,
                        sentAt: Date(),
                        senderName: remote.senderName,
                        senderDeviceID: remote.senderDeviceID
                    ))
                }
                let now = Date()
                await store.markSynced(id: senderID, date: now)
                pairedDevices = await store.pairedDevices()
                lastSyncStatus = "Received sync from \(remote.senderName)"
                let ackID = pendingSyncRequestIDs.removeValue(forKey: ObjectIdentifier(connection))
                    ?? UUID().uuidString
                let ack = SyncWireMessage.syncAck(
                    requestID: ackID,
                    deviceID: localDeviceID,
                    syncedAt: now
                )
                try await send(ack, on: connection)
            } catch {
                lastSyncStatus = "Rejected an invalid sync payload."
                connection.cancel()
            }

        case .syncAck:
            break

        case .presence(let presence, let authToken):
            guard let device = await store.device(id: presence.deviceID), !device.sharedSecret.isEmpty else {
                return
            }
            guard let data = try? presenceData(presence),
                  SyncAuth.verify(token: authToken, payload: data, sharedSecret: device.sharedSecret) else {
                return
            }
            remotePresences[presence.deviceID] = presence
        }
    }

    private func currentPayload() async -> SyncPayload {
        if let provider = localLibraryProvider {
            return await provider()
        }
        return SyncPayload(
            library: LibraryDocument(),
            settings: nil,
            sentAt: Date(),
            senderName: localDeviceName,
            senderDeviceID: localDeviceID
        )
    }

    private func presenceData(_ presence: RemotePlaybackPresence) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(presence)
    }

    private func presenceToken(for presence: RemotePlaybackPresence, secret: String) -> String {
        guard let data = try? presenceData(presence) else { return "" }
        return SyncAuth.token(for: data, sharedSecret: secret)
    }

    private func send(_ message: SyncWireMessage, on connection: NWConnection) async throws {
        let data = try LocalSyncFraming.encodeFrame(message)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func sendAndClose(_ message: SyncWireMessage, on connection: NWConnection) async throws {
        let data = try LocalSyncFraming.encodeFrame(message)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, isComplete: true, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
                connection.cancel()
            })
        }
    }

    private func sendOneWay(to endpoint: NWEndpoint, message: SyncWireMessage) {
        guard let data = try? LocalSyncFraming.encodeFrame(message) else { return }
        let connection = NWConnection(to: endpoint, using: .tcp)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            case .failed:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: networkQueue)
    }

    private func openChannel(to endpoint: NWEndpoint) async throws -> SyncMessageChannel {
        let connection = NWConnection(to: endpoint, using: .tcp)
        let channel = SyncMessageChannel(connection: connection)
        try await channel.connect(on: networkQueue)
        return channel
    }
    #endif
}

#if canImport(Network)
/// One framed message stream over one NWConnection. Used for client-initiated
/// pairing and sync exchanges where more than one reply is expected.
private final class SyncMessageChannel: @unchecked Sendable {
    let connection: NWConnection
    let messages: AsyncStream<SyncWireMessage>
    private let continuation: AsyncStream<SyncWireMessage>.Continuation
    private let bufferBox = ReceiveBufferBox()
    private let lock = NSLock()
    private var finished = false

    init(connection: NWConnection) {
        self.connection = connection
        var localContinuation: AsyncStream<SyncWireMessage>.Continuation!
        self.messages = AsyncStream { localContinuation = $0 }
        self.continuation = localContinuation
    }

    func connect(on queue: DispatchQueue) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = ConnectionReadyBox(continuation: continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    box.resume()
                case .failed(let error):
                    box.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                case .cancelled:
                    box.resume(throwing: LocalSyncError.connectionFailed("The connection was cancelled."))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            receiveNext()
        }
    }

    func send(_ message: SyncWireMessage, closeAfter: Bool = false) async throws {
        let data = try LocalSyncFraming.encodeFrame(message)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, isComplete: closeAfter, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
                if closeAfter {
                    self.connection.cancel()
                }
            })
        }
    }

    func close() {
        finish()
        connection.cancel()
    }

    private func finish() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        continuation.finish()
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                do {
                    for message in try self.bufferBox.appendAndDecode(data) {
                        self.continuation.yield(message)
                    }
                } catch {
                    self.finish()
                    self.connection.cancel()
                    return
                }
            }
            if isComplete || error != nil {
                self.finish()
                return
            }
            self.receiveNext()
        }
    }
}

private final class ConnectionReadyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}
#endif

private final class ReceiveBufferBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func appendAndDecode(_ chunk: Data) throws -> [SyncWireMessage] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(chunk)
        return try LocalSyncFraming.decodeFrames(from: &buffer)
    }
}

#if canImport(Network)
private final class UncheckedConnectionBox: @unchecked Sendable {
    let connection: NWConnection

    init(_ connection: NWConnection) {
        self.connection = connection
    }
}
#endif
