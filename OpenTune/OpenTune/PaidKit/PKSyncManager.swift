import Foundation

/// Keeps memberships in sync across devices. A lightweight Supabase Realtime
/// broadcast subscription requests a refresh when an account's membership
/// changes; foreground and manual refreshes keep working without it.
@MainActor
final class PKSyncManager {
    private let configuration: PKConfiguration
    private let session: URLSession
    private var webSocket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var isRunning = false
    private var currentAccountID: String?
    private var reconnectAttempt = 0
    private var hasJoined = false

    var onAccountChanged: (@MainActor (String) -> Void)?

    init(configuration: PKConfiguration = .shared) {
        self.configuration = configuration
        self.session = URLSession(configuration: .ephemeral)
    }

    func start(accountID: String) {
        if isRunning, currentAccountID == accountID { return }
        stop()
        currentAccountID = accountID
        isRunning = true
        reconnectAttempt = 0
        connect()
    }

    func stop() {
        isRunning = false
        currentAccountID = nil
        hasJoined = false
        reconnectTask?.cancel(); reconnectTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        receiveTask?.cancel(); receiveTask = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
    }

    private func connect() {
        guard isRunning, let url = configuration.realtimeWebSocketURL else { return }
        var request = URLRequest(url: url)
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        let socket = session.webSocketTask(with: request)
        webSocket = socket
        hasJoined = false
        socket.resume()
        join(socket)
        receiveTask?.cancel()
        receiveTask = Task { @MainActor [weak self] in
            await self?.receiveLoop(socket)
        }
        heartbeatTask?.cancel()
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard !Task.isCancelled, let self, let socket = self.webSocket else { return }
                await self.send(["topic": "phoenix", "event": "heartbeat", "payload": [:], "ref": "hb"], on: socket)
            }
        }
    }

    private func join(_ socket: URLSessionWebSocketTask) {
        let message: [String: Any] = [
            "topic": "realtime:pk-entitlements",
            "event": "phx_join",
            "payload": [:],
            "ref": "join-1",
        ]
        Task { @MainActor [weak self] in
            await self?.send(message, on: socket)
        }
    }

    private func send(_ object: [String: Any], on socket: URLSessionWebSocketTask) async {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        try? await socket.send(.string(text))
    }

    private func receiveLoop(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await socket.receive()
                let data: Data?
                switch message {
                case .string(let text): data = text.data(using: .utf8)
                case .data(let value): data = value
                @unknown default: data = nil
                }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let event = json["event"] as? String ?? ""
                if event == "phx_reply", !hasJoined {
                    hasJoined = true
                    reconnectAttempt = 0
                }
                if event == "entitlement_changed" {
                    let payload = json["payload"] as? [String: Any]
                    if let accountID = payload?["account_id"] as? String,
                       accountID == currentAccountID {
                        onAccountChanged?(accountID)
                    }
                }
            } catch {
                if Task.isCancelled || !isRunning { return }
                scheduleReconnect()
                return
            }
        }
    }

    private func scheduleReconnect() {
        guard isRunning else { return }
        reconnectTask?.cancel()
        let delays: [TimeInterval] = [3, 10, 30, 60]
        let delay = delays[min(reconnectAttempt, delays.count - 1)]
        reconnectAttempt += 1
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.isRunning else { return }
            self.webSocket?.cancel(with: .goingAway, reason: nil)
            self.webSocket = nil
            self.connect()
        }
    }
}
