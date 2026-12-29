import Foundation

#if DEBUG && targetEnvironment(simulator)
import Network
import os

/// DEBUG simulator-only transport between the iPhone Simulator app and the
/// Watch Simulator app. Apple's WatchConnectivity is not paired inside the
/// simulator (`WCSession.isSupported()` is true but `isPaired` stays false), so
/// both session managers fall back to a localhost TCP link that carries the
/// exact same WSE/LCW envelopes, message data and files. Nothing in this file
/// is compiled into device builds or release builds.
public final class WSESimulatorLink: @unchecked Sendable {
    public enum Role: Sendable {
        case phone
        case watch
    }

    public static let defaultPort: UInt16 = 47821

    public var onDictionary: (([String: Any]) -> Void)?
    public var onData: ((Data) -> Void)?
    public var onFile: ((Data, [String: Any]) -> Void)?
    public var onReachability: ((Bool) -> Void)?

    private let role: Role
    private let port: UInt16
    private let queue = DispatchQueue(label: "com.opentune.wse.simlink")
    private let logger = Logger(subsystem: "com.opentune.ios", category: "wse.simlink")

    private var listener: NWListener?
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var pendingFrames: [Data] = []
    private var connected = false
    private var started = false
    private var retryWork: DispatchWorkItem?
    private var retryDelay: TimeInterval = 0.5

    public init(role: Role, port: UInt16 = WSESimulatorLink.defaultPort) {
        self.role = role
        self.port = port
    }

    public var isConnected: Bool {
        queue.sync { connected }
    }

    public var pendingCount: Int {
        queue.sync { pendingFrames.count }
    }

    public func start() {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            switch self.role {
            case .phone: self.startListener()
            case .watch: self.connect()
            }
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.started = false
            self.retryWork?.cancel()
            self.retryWork = nil
            self.connection?.cancel()
            self.connection = nil
            self.listener?.cancel()
            self.listener = nil
            self.setConnected(false)
        }
    }

    // MARK: Sending

    @discardableResult
    public func send(dictionary: [String: Any]) -> Bool {
        sendFrame(["kind": "dict", "dict": dictionary])
    }

    @discardableResult
    public func send(data: Data) -> Bool {
        sendFrame(["kind": "data", "data": data])
    }

    @discardableResult
    public func sendFile(data: Data, metadata: [String: Any]) -> Bool {
        sendFrame(["kind": "file", "data": data, "metadata": metadata])
    }

    private func sendFrame(_ frame: [String: Any]) -> Bool {
        var payload: Data?
        do {
            payload = try PropertyListSerialization.data(fromPropertyList: frame, format: .binary, options: 0)
        } catch {
            logger.error("simlink frame encode failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        guard let body = payload else { return false }
        var framed = Data()
        var length = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &length) { framed.append(contentsOf: $0) }
        framed.append(body)
        queue.async { [weak self] in
            guard let self else { return }
            guard let connection = self.connection, self.connected else {
                self.pendingFrames.append(framed)
                return
            }
            connection.send(content: framed, completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.logger.error("simlink send failed: \(error.localizedDescription, privacy: .public)")
                }
            })
        }
        return true
    }

    // MARK: Server (iPhone)

    private func startListener() {
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? 47821)
            listener.newConnectionHandler = { [weak self] newConnection in
                self?.adopt(newConnection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    self?.logger.error("simlink listener failed: \(error.localizedDescription, privacy: .public)")
                    self?.scheduleRetry { self?.startListener() }
                }
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            logger.error("simlink listener start failed: \(error.localizedDescription, privacy: .public)")
            scheduleRetry { [weak self] in self?.startListener() }
        }
    }

    // MARK: Client (Watch)

    private func connect() {
        guard started else { return }
        let parameters = NWParameters.tcp
        let connection = NWConnection(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: port) ?? 47821,
            using: parameters
        )
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                self.beginReceiving(on: connection)
                self.setConnected(true)
            case .failed, .waiting:
                connection.cancel()
                if self.connection === connection {
                    self.connection = nil
                    self.setConnected(false)
                    self.scheduleRetry { [weak self] in self?.connect() }
                }
            case .cancelled:
                if self.connection === connection {
                    self.connection = nil
                    self.setConnected(false)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func scheduleRetry(_ work: @escaping () -> Void) {
        guard started else { return }
        retryWork?.cancel()
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 5.0)
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.started else { return }
            work()
        }
        retryWork = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func adopt(_ newConnection: NWConnection) {
        connection?.cancel()
        connection = newConnection
        receiveBuffer.removeAll()
        newConnection.stateUpdateHandler = { [weak self, weak newConnection] state in
            guard let self, let newConnection else { return }
            switch state {
            case .ready:
                self.retryDelay = 0.5
                self.beginReceiving(on: newConnection)
                self.setConnected(true)
            case .failed:
                newConnection.cancel()
                if self.connection === newConnection {
                    self.connection = nil
                    self.setConnected(false)
                }
            case .cancelled:
                if self.connection === newConnection {
                    self.connection = nil
                    self.setConnected(false)
                }
            default:
                break
            }
        }
        newConnection.start(queue: queue)
    }

    private func setConnected(_ value: Bool) {
        guard connected != value else { return }
        connected = value
        if value, let connection {
            let frames = pendingFrames
            pendingFrames.removeAll()
            for frame in frames {
                connection.send(content: frame, completion: .contentProcessed { _ in })
            }
        }
        let callback = onReachability
        DispatchQueue.main.async {
            callback?(value)
        }
    }

    // MARK: Receiving

    private func beginReceiving(on connection: NWConnection) {
        receiveBuffer.removeAll()
        receiveLoop(on: connection)
    }

    private func receiveLoop(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 512 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.receiveBuffer.append(data)
                self.drainFrames()
            }
            if isComplete || error != nil {
                connection.cancel()
                if self.connection === connection {
                    self.connection = nil
                    self.setConnected(false)
                    if self.role == .watch {
                        self.scheduleRetry { [weak self] in self?.connect() }
                    }
                }
                return
            }
            self.receiveLoop(on: connection)
        }
    }

    private func drainFrames() {
        while receiveBuffer.count >= 4 {
            let length: UInt32 = receiveBuffer.withUnsafeBytes { raw in
                raw.loadUnaligned(as: UInt32.self).bigEndian
            }
            let total = 4 + Int(length)
            guard receiveBuffer.count >= total else { return }
            let body = receiveBuffer.subdata(in: 4..<total)
            receiveBuffer.removeSubrange(0..<total)
            handleFrame(body)
        }
    }

    private func handleFrame(_ body: Data) {
        guard let frame = (try? PropertyListSerialization.propertyList(from: body, format: nil)) as? [String: Any],
              let kind = frame["kind"] as? String else {
            logger.error("simlink: unreadable frame")
            return
        }
        let dictionary = onDictionary
        let dataHandler = onData
        let fileHandler = onFile
        switch kind {
        case "dict":
            if let dict = frame["dict"] as? [String: Any] {
                DispatchQueue.main.async { dictionary?(dict) }
            }
        case "data":
            if let data = frame["data"] as? Data {
                DispatchQueue.main.async { dataHandler?(data) }
            }
        case "file":
            if let data = frame["data"] as? Data {
                let metadata = frame["metadata"] as? [String: Any] ?? [:]
                DispatchQueue.main.async { fileHandler?(data, metadata) }
            }
        default:
            break
        }
    }
}
#endif
