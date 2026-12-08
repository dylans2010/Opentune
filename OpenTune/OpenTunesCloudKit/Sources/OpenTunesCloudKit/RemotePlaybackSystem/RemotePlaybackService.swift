import Foundation

public actor RemotePlaybackService {
    private let firebaseUID: FirebaseUID
    private let deviceID: DeviceID
    private let client: CloudAPIClient
    private let realtime: FirebaseRealtimeClient

    public init(
        firebaseUID: FirebaseUID,
        deviceID: DeviceID,
        client: CloudAPIClient,
        realtime: FirebaseRealtimeClient
    ) {
        self.firebaseUID = firebaseUID
        self.deviceID = deviceID
        self.client = client
        self.realtime = realtime
    }

    public func send(_ command: RemoteCommand) async throws -> RemoteCommandAck {
        guard command.sourceDeviceID == deviceID else {
            throw CloudError.permissionDenied
        }
        let body = try CloudCoding.encode(RemotePlaybackCommandRequest(command: command))
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.playbackCommand,
            body: body,
            idempotencyKey: "command-\(command.id)"
        )
        return try await client.send(request, as: RemoteCommandAck.self)
    }

    public func acknowledge(_ commandID: String, state: RemoteCommandState, detail: String? = nil) async throws -> RemoteCommandAck {
        struct Payload: Encodable {
            var commandID: String
            var state: String
            var detail: String?
        }
        let body = try CloudCoding.encode(Payload(
            commandID: commandID,
            state: state.rawValue,
            detail: detail
        ))
        let request = CloudAPIRequest(
            method: .patch,
            path: CloudAPIRoutes.playbackCommand,
            body: body,
            idempotencyKey: "ack-\(commandID)-\(state.rawValue)"
        )
        return try await client.send(request, as: RemoteCommandAck.self)
    }

    public func incomingCommands() async -> AsyncThrowingStream<RemoteCommand, Error> {
        let stream = await realtime.changes(at: RealtimePaths.remoteCommands(firebaseUID, deviceID: deviceID))
        return AsyncThrowingStream { continuation in
            let task = Task {
                var seen = Set<String>()
                do {
                    for try await value in stream {
                        guard case .object(let commands) = value else { continue }
                        for (_, commandValue) in commands {
                            let data = try CloudCoding.encode(commandValue)
                            guard let command = try? CloudCoding.decode(RemoteCommand.self, from: data) else {
                                continue
                            }
                            guard seen.insert(command.id).inserted else { continue }
                            continuation.yield(command)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
