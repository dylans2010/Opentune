import Foundation

/// Everything that must move with playback to continue seamlessly.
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
    /// Destination confirmed playback and now owns the queue.
    case completed(destination: DeviceID, acknowledgedAt: Date)
    /// Handoff was abandoned; the source session is still playable.
    case rolledBack(reason: String)
    /// Destination failed and the source could not be resumed; the user is
    /// told plainly rather than being shown a false success.
    case failed(reason: String)

    public var didComplete: Bool {
        if case .completed = self { return true }
        return false
    }
}

/// Device-side operations the cloud cannot perform on its own.
public protocol PlaybackHandoffTransport: Sendable {
    /// Verifies the destination is reachable, authorized and able to play.
    func prepareHandoff(_ session: HandoffSession) async throws
    /// Pauses the origin and starts playback on the destination.
    func startPlayback(_ session: HandoffSession) async throws -> RemoteCommandAck
    func pauseSource(deviceID: DeviceID, sessionID: SessionID) async throws
    func resumeSource(deviceID: DeviceID, sessionID: SessionID) async throws
    /// Reads the destination's live playback state to confirm progress.
    func confirmPlayback(session: HandoffSession) async throws -> Bool
}

/// Coordinates a handoff in the documented order, with compensation.
///
/// Success is only reported after the destination acknowledges and its live
/// state confirms playback. A suspended iOS app can never be woken into
/// playback by the cloud, so a timeout is a rollback, not a success.
public struct PlaybackHandoffCoordinator: Sendable {
    private let transport: any PlaybackHandoffTransport
    private let confirmationTimeout: TimeInterval

    public init(transport: any PlaybackHandoffTransport, confirmationTimeout: TimeInterval = 10) {
        self.transport = transport
        self.confirmationTimeout = max(1, confirmationTimeout)
    }

    public func handoff(_ session: HandoffSession) async -> HandoffOutcome {
        // 1. Validate the destination and prepare it.
        do {
            try await transport.prepareHandoff(session)
        } catch {
            // Nothing moved yet; the source keeps playing.
            return .rolledBack(reason: "The destination could not be prepared. Playback is still on this device.")
        }

        // 2. Pause the source before starting elsewhere, so two devices never
        //    play the same queue at once.
        do {
            try await transport.pauseSource(deviceID: session.originDeviceID, sessionID: session.sessionID)
        } catch {
            return .rolledBack(reason: "This device could not pause, so playback was not moved.")
        }

        // 3. Start the destination and wait for its acknowledgement.
        let ack: RemoteCommandAck
        do {
            ack = try await transport.startPlayback(session)
        } catch {
            return await restoreSource(session, reason: "The other device did not start playback.")
        }

        guard ack.state == .acknowledged else {
            return await restoreSource(session, reason: "The other device reported that it could not play this track.")
        }

        // 4. Confirm live playback, not just the acknowledgement.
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
