import Foundation

public struct HandoffSession: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var accountID: OpenTunesUserID
    public var originDeviceID: DeviceID
    public var destinationDeviceID: DeviceID
    public var sessionID: SessionID
    public var track: PlaybackTrack
    public var positionSeconds: Double
    public var queue: [PlaybackTrack]
    public var shuffleEnabled: Bool
    public var repeatMode: PlaybackRepeatMode
    public var createdAt: Date

    public init(
        id: String = CloudUUID.string(),
        accountID: OpenTunesUserID,
        originDeviceID: DeviceID,
        destinationDeviceID: DeviceID,
        sessionID: SessionID,
        track: PlaybackTrack,
        positionSeconds: Double,
        queue: [PlaybackTrack],
        shuffleEnabled: Bool,
        repeatMode: PlaybackRepeatMode,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.originDeviceID = originDeviceID
        self.destinationDeviceID = destinationDeviceID
        self.sessionID = sessionID
        self.track = track
        self.positionSeconds = max(0, positionSeconds)
        self.queue = queue
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.createdAt = createdAt
    }
}

public enum HandoffOutcome: Sendable, Equatable {
    case completed(destination: DeviceID, acknowledgedAt: Date)
    case rolledBack(reason: String)
    case failed(reason: String)

    public var didComplete: Bool {
        if case .completed = self { return true }
        return false
    }
}

public protocol PlaybackHandoffTransport: Sendable {
    func prepareHandoff(_ session: HandoffSession) async throws
    func startPlayback(_ session: HandoffSession) async throws -> RemoteCommandAck
    func pauseSource(deviceID: DeviceID, sessionID: SessionID) async throws
    func resumeSource(deviceID: DeviceID, sessionID: SessionID) async throws
    func confirmPlayback(session: HandoffSession) async throws -> Bool
}

public struct PlaybackHandoffCoordinator: Sendable {
    private let transport: any PlaybackHandoffTransport
    private let confirmationTimeout: TimeInterval

    public init(transport: any PlaybackHandoffTransport, confirmationTimeout: TimeInterval = 10) {
        self.transport = transport
        self.confirmationTimeout = max(1, confirmationTimeout)
    }

    public func handoff(_ session: HandoffSession) async -> HandoffOutcome {
        do {
            try await transport.prepareHandoff(session)
        } catch {
            return .rolledBack(reason: "The destination could not be prepared. Playback is still on this device.")
        }

        do {
            try await transport.pauseSource(deviceID: session.originDeviceID, sessionID: session.sessionID)
        } catch {
            return .rolledBack(reason: "This device could not pause, so playback was not moved.")
        }

        let ack: RemoteCommandAck
        do {
            ack = try await transport.startPlayback(session)
        } catch {
            return await restoreSource(session, reason: "The other device did not start playback.")
        }

        guard ack.state == .acknowledged else {
            return await restoreSource(session, reason: "The other device reported that it could not play this track.")
        }

        do {
            let confirmed = try await transport.confirmPlayback(session: session)
            if confirmed {
                return .completed(destination: session.destinationDeviceID, acknowledgedAt: Date())
            }
            return await restoreSource(session, reason: "The other device did not report playback in time.")
        } catch {
            return await restoreSource(session, reason: "Playback confirmation failed.")
        }
    }

    private func restoreSource(_ session: HandoffSession, reason: String) async -> HandoffOutcome {
        do {
            try await transport.resumeSource(deviceID: session.originDeviceID, sessionID: session.sessionID)
            return .rolledBack(reason: reason + " Playback resumed on this device.")
        } catch {
            return .failed(reason: reason + " This device could not resume automatically.")
        }
    }
}
