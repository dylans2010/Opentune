import Combine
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

    public var errorDescription: String? {
        switch self {
        case .notRunning:
            return "Local sync transport is not running."
        case .deviceNotPaired(let id):
            return "Device \(id) is not paired."
        case .peerUnavailable(let id):
            return "Peer \(id) is not currently reachable on the local network."
        case .invalidFrame:
            return "Received an invalid sync frame."
        case .connectionFailed(let reason):
            return "Sync connection failed: \(reason)"
        case .unexpectedResponse:
            return "Received an unexpected response from peer."
        case .unauthorized:
            return "Sync message failed authentication."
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
            let payloadRange = buffer.index(buffer.startIndex, offsetBy: 4)..<buffer.index(buffer.startIndex, offsetBy: 4 + frameLength)
            let payload = Data(buffer[payloadRange])
            buffer.removeFirst(4 + frameLength)
            let message = try decoder.decode(SyncWireMessage.self, from: payload)
            messages.append(message)
        }

        return messages
    }
}

@MainActor
public final class LocalSyncTransport: ObservableObject {
    public static let serviceType = "_opentune-sync._tcp"

    public struct IncomingPairRequest: Identifiable, Sendable {
        public let id: String
        public let peer: DiscoveredSyncPeer
        public let pin: String
        private let responder: @Sendable (Bool) -> Void

        public init(peer: DiscoveredSyncPeer, pin: String, responder: @escaping @Sendable (Bool) -> Void) {
            self.id = peer.deviceID
            self.peer = peer
            self.pin = pin
            self.responder = responder
        }

        public func accept() {
            responder(true)
        }

        public func reject() {
            responder(false)
        }
    }

    @Published public private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    @Published public private(set) var pairedDevices: [PairedDevice] = []
    @Published public private(set) var remotePresences: [String: RemotePlaybackPresence] = [:]
    @Published public private(set) var incomingPairRequest: IncomingPairRequest?
    @Published public private(set) var isRunning = false
    @Published public private(set) var lastSyncStatus: String?

    public var onReceiveSyncPayload: (@Sendable (SyncPayload) async -> Void)?
    public var localLibraryProvider: (@Sendable () async -> SyncPayload)?

    private let store: PairedDeviceStore
    private var localDeviceID: String = ""
    private var localDeviceName: String = ""
    private var localPlatform: SyncDevicePlatform = .iOS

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
        #if canImport(Network)
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        for box in activeConnections.values {
            box.connection.cancel()
        }
        activeConnections.removeAll()
        peerEndpoints.removeAll()
        #endif
        discoveredPeers = []
    }

    @discardableResult
    public func requestPair(with peer: DiscoveredSyncPeer) -> String {
        let pin = String(format: "%06d", Int.random(in: 0...999_999))
        #if canImport(Network)
        guard isRunning, let endpoint = peerEndpoints[peer.deviceID] else {
            lastSyncStatus = "Peer \(peer.name) is unavailable for pairing."
            return pin
        }
        let deviceID = localDeviceID
        let deviceName = localDeviceName
        let platform = localPlatform

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let response = try await self.sendAndReceiveOnce(
                    to: endpoint,
                    message: .pairRequest(deviceID: deviceID, name: deviceName, platform: platform, pin: pin)
                )
                if case let .pairResponse(accepted, remoteID, remoteName, remotePlatform, secret) = response,
                   accepted,
                   let secret,
                   !secret.isEmpty {
                    let device = PairedDevice(
                        id: remoteID,
                        name: remoteName,
                        platform: remotePlatform,
                        pairedAt: Date(),
                        lastSyncedAt: nil,
                        sharedSecret: secret
                    )
                    await self.store.save(device)
                    self.pairedDevices = await self.store.pairedDevices()
                    self.lastSyncStatus = "Paired with \(remoteName)"
                } else {
                    self.lastSyncStatus = "Pairing rejected by \(peer.name)"
                }
            } catch {
                self.lastSyncStatus = "Pairing failed: \(error.localizedDescription)"
            }
        }
        #endif
        return pin
    }

    public func unpair(deviceID: String) {
        remotePresences.removeValue(forKey: deviceID)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.store.remove(id: deviceID)
            self.pairedDevices = await self.store.pairedDevices()
        }
    }

    public func syncNow(with deviceID: String) async throws {
        guard isRunning else { throw LocalSyncError.notRunning }
        guard let device = await store.device(id: deviceID) else {
            throw LocalSyncError.deviceNotPaired(deviceID)
        }
        #if canImport(Network)
        guard let endpoint = peerEndpoints[deviceID] else {
            throw LocalSyncError.peerUnavailable(deviceID)
        }
        let payload: SyncPayload
        if let provider = localLibraryProvider {
            payload = await provider()
        } else {
            payload = SyncPayload(
                library: LibraryDocument(),
                settings: nil,
                sentAt: Date(),
                senderName: localDeviceName,
                senderDeviceID: localDeviceID
            )
        }

        let authToken = SyncAuth.token(forDeviceID: localDeviceID, sharedSecret: device.sharedSecret)
        let response = try await sendAndReceiveOnce(
            to: endpoint,
            message: .syncPayload(payload, authToken: authToken)
        )
        switch response {
        case .syncAck(_, let syncedAt):
            await store.markSynced(id: deviceID, date: syncedAt)
            pairedDevices = await store.pairedDevices()
            lastSyncStatus = "Synced with \(device.name)"
        default:
            throw LocalSyncError.unexpectedResponse
        }
        #else
        throw LocalSyncError.peerUnavailable(deviceID)
        #endif
    }

    public func broadcastPresence(_ presence: RemotePlaybackPresence) {
        #if canImport(Network)
        guard isRunning else { return }
        let devices = pairedDevices
        for device in devices {
            guard let endpoint = peerEndpoints[device.id] else { continue }
            let token = SyncAuth.token(forDeviceID: presence.deviceID, sharedSecret: device.sharedSecret)
            let message = SyncWireMessage.presence(presence, authToken: token)
            sendOneWay(to: endpoint, message: message)
        }
        #endif
    }

    // MARK: - Network Implementation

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
            lastSyncStatus = "Failed to start sync listener: \(error.localizedDescription)"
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
        case .hello(let deviceID, let name, let platform):
            if let existing = discoveredPeers.firstIndex(where: { $0.deviceID == deviceID }) {
                discoveredPeers[existing].name = name
                discoveredPeers[existing].platform = platform
            }

        case .pairRequest(let deviceID, let name, let platform, let pin):
            let peer = DiscoveredSyncPeer(id: deviceID, deviceID: deviceID, name: name, platform: platform)
            let localID = self.localDeviceID
            let localName = self.localDeviceName
            let localPlat = self.localPlatform
            incomingPairRequest = IncomingPairRequest(peer: peer, pin: pin) { [weak self] accepted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.incomingPairRequest = nil
                    if accepted {
                        let secret = SyncAuth.generateSharedSecret()
                        let device = PairedDevice(
                            id: deviceID,
                            name: name,
                            platform: platform,
                            pairedAt: Date(),
                            lastSyncedAt: nil,
                            sharedSecret: secret
                        )
                        await self.store.save(device)
                        self.pairedDevices = await self.store.pairedDevices()
                        let reply = SyncWireMessage.pairResponse(
                            accepted: true,
                            deviceID: localID,
                            name: localName,
                            platform: localPlat,
                            sharedSecret: secret
                        )
                        self.sendFrame(reply, on: connection)
                        self.lastSyncStatus = "Paired with \(name)"
                    } else {
                        let reply = SyncWireMessage.pairResponse(
                            accepted: false,
                            deviceID: localID,
                            name: localName,
                            platform: localPlat,
                            sharedSecret: nil
                        )
                        self.sendFrame(reply, on: connection)
                    }
                }
            }

        case .pairResponse:
            break

        case .syncPayload(let payload, let authToken):
            guard let device = await store.device(id: payload.senderDeviceID),
                  SyncAuth.verify(token: authToken, deviceID: payload.senderDeviceID, sharedSecret: device.sharedSecret) else {
                lastSyncStatus = "Rejected unauthorized sync from \(payload.senderName)"
                connection.cancel()
                return
            }
            if let handler = onReceiveSyncPayload {
                await handler(payload)
            }
            let now = Date()
            await store.markSynced(id: payload.senderDeviceID, date: now)
            pairedDevices = await store.pairedDevices()
            lastSyncStatus = "Received sync from \(payload.senderName)"
            let ack = SyncWireMessage.syncAck(deviceID: localDeviceID, syncedAt: now)
            sendFrame(ack, on: connection)

        case .syncAck:
            break

        case .presence(let presence, let authToken):
            guard let device = await store.device(id: presence.deviceID),
                  SyncAuth.verify(token: authToken, deviceID: presence.deviceID, sharedSecret: device.sharedSecret) else {
                return
            }
            remotePresences[presence.deviceID] = presence
        }
    }

    private func sendFrame(_ message: SyncWireMessage, on connection: NWConnection) {
        guard let data = try? LocalSyncFraming.encodeFrame(message) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendOneWay(to endpoint: NWEndpoint, message: SyncWireMessage) {
        guard let data = try? LocalSyncFraming.encodeFrame(message) else { return }
        let connection = NWConnection(to: endpoint, using: .tcp)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: data, completion: .contentProcessed { _ in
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

    private func sendAndReceiveOnce(to endpoint: NWEndpoint, message: SyncWireMessage) async throws -> SyncWireMessage {
        let frameData = try LocalSyncFraming.encodeFrame(message)
        let connection = NWConnection(to: endpoint, using: .tcp)
        let queue = networkQueue

        return try await withCheckedThrowingContinuation { continuation in
            let stateBox = SingleShotContinuationBox(continuation: continuation)
            let bufferBox = ReceiveBufferBox()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: frameData, completion: .contentProcessed { error in
                        if let error {
                            connection.cancel()
                            stateBox.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                            return
                        }
                        Self.readSingleResponse(on: connection, bufferBox: bufferBox, stateBox: stateBox)
                    })
                case .failed(let error):
                    connection.cancel()
                    stateBox.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                case .cancelled:
                    stateBox.resume(throwing: LocalSyncError.connectionFailed("Connection cancelled"))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private nonisolated static func readSingleResponse(
        on connection: NWConnection,
        bufferBox: ReceiveBufferBox,
        stateBox: SingleShotContinuationBox
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                do {
                    let messages = try bufferBox.appendAndDecode(data)
                    if let first = messages.first {
                        connection.cancel()
                        stateBox.resume(returning: first)
                        return
                    }
                } catch {
                    connection.cancel()
                    stateBox.resume(throwing: error)
                    return
                }
            }

            if let error {
                connection.cancel()
                stateBox.resume(throwing: LocalSyncError.connectionFailed(error.localizedDescription))
                return
            }

            if isComplete {
                connection.cancel()
                stateBox.resume(throwing: LocalSyncError.unexpectedResponse)
                return
            }

            readSingleResponse(on: connection, bufferBox: bufferBox, stateBox: stateBox)
        }
    }
    #endif
}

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

private final class SingleShotContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SyncWireMessage, Error>?

    init(continuation: CheckedContinuation<SyncWireMessage, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: SyncWireMessage) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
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
