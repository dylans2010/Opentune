import Foundation

/// Realtime Database paths for OpenTunes Connect.
public enum RealtimePaths {
    public static func presence(_ firebaseUID: FirebaseUID, deviceID: DeviceID) -> String {
        "presence/\(firebaseUID.rawValue)/\(deviceID.rawValue)"
    }

    public static func playback(_ firebaseUID: FirebaseUID, deviceID: DeviceID) -> String {
        "playback/\(firebaseUID.rawValue)/\(deviceID.rawValue)"
    }

    public static func playbackRoot(_ firebaseUID: FirebaseUID) -> String {
        "playback/\(firebaseUID.rawValue)"
    }

    public static func playbackOwnership(_ firebaseUID: FirebaseUID) -> String {
        "playbackOwnership/\(firebaseUID.rawValue)"
    }

    public static func remoteCommands(_ firebaseUID: FirebaseUID, deviceID: DeviceID) -> String {
        "remoteCommands/\(firebaseUID.rawValue)/\(deviceID.rawValue)"
    }

    public static func commandAcknowledgments(_ firebaseUID: FirebaseUID) -> String {
        "commandAcknowledgments/\(firebaseUID.rawValue)"
    }

    public static func handoff(_ firebaseUID: FirebaseUID, handoffID: String) -> String {
        "handoffs/\(firebaseUID.rawValue)/\(handoffID)"
    }
}

/// Publishes the authoritative playback state without writing per audio frame.
///
/// A write happens on a meaningful change (track, play/pause, seek, shuffle,
/// repeat) or, while playing, at most once per `minimumInterval`. Readers
/// extrapolate between writes, so position stays accurate without traffic.
public actor PlaybackPresencePublisher {
    private struct Ownership: Codable, Sendable {
        var deviceID: DeviceID
        var sessionID: SessionID
        var epoch: Int64
        var updatedAt: Int64
    }

    private let firebaseUID: FirebaseUID
    private let deviceID: DeviceID
    private let realtime: FirebaseRealtimeClient
    private let minimumInterval: TimeInterval
    private var lastPublished: PlaybackSnapshot?
    private var lastRevisionValue: Int64 = 0

    public init(
        firebaseUID: FirebaseUID,
        deviceID: DeviceID,
        realtime: FirebaseRealtimeClient,
        minimumInterval: TimeInterval = 15
    ) {
        self.firebaseUID = firebaseUID
        self.deviceID = deviceID
        self.realtime = realtime
        self.minimumInterval = max(2, minimumInterval)
    }

    /// Publishes when needed. Returns the snapshot actually written, or `nil`
    /// when the update was coalesced.
    @discardableResult
    public func publish(_ state: PlaybackSnapshot, force: Bool = false) async throws -> PlaybackSnapshot? {
        guard shouldPublish(state, force: force) else { return nil }

        lastRevisionValue = max(lastRevisionValue + 1, state.revision.value + 1)
        var snapshot = state
        snapshot.deviceID = deviceID
        snapshot.revision = CloudRevision(lastRevisionValue)
        snapshot.updatedAt = Date()

        try await realtime.set(
            snapshot,
            at: RealtimePaths.playback(firebaseUID, deviceID: deviceID)
        )

        if snapshot.isPlaying, snapshot.track != nil {
            let ownership = Ownership(
                deviceID: deviceID,
                sessionID: snapshot.sessionID,
                epoch: snapshot.ownershipEpoch,
                updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
            )
            try await realtime.set(
                ownership,
                at: RealtimePaths.playbackOwnership(firebaseUID)
            )
        }

        lastPublished = snapshot
        return snapshot
    }

    /// Removes this device from live playback. Used on pause-and-exit or sign-out.
    public func clearPresence() async {
        try? await realtime.remove(at: RealtimePaths.playback(firebaseUID, deviceID: deviceID))
        lastPublished = nil
    }

    private func shouldPublish(_ state: PlaybackSnapshot, force: Bool) -> Bool {
        if force { return true }
        guard let last = lastPublished else { return true }
        if last.track?.id != state.track?.id { return true }
        if last.isPlaying != state.isPlaying { return true }
        if last.shuffleEnabled != state.shuffleEnabled { return true }
        if last.repeatMode != state.repeatMode { return true }
        if last.sessionID != state.sessionID { return true }
        if last.queueID != state.queueID || last.queueCount != state.queueCount { return true }
        if abs(state.positionSeconds - last.positionSeconds) >= 5 { return true }
        return Date().timeIntervalSince(last.updatedAt) >= minimumInterval
    }
}
