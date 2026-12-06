import Foundation

/// The track referenced by a cross-device playback state.
public struct PlaybackTrack: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String?
    public var artworkURL: String?
    public var durationSeconds: Double
    public var providerIdentifier: String?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        artworkURL: String? = nil,
        durationSeconds: Double = 0,
        providerIdentifier: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkURL = artworkURL
        self.durationSeconds = max(0, durationSeconds)
        self.providerIdentifier = providerIdentifier
    }
}

public enum PlaybackRepeatMode: String, Codable, Sendable, CaseIterable {
    case off
    case all
    case one
}

/// An authoritative playback snapshot written to the Realtime Database.
///
/// Position is written on meaningful changes and throttled progress, never per
/// audio frame; readers extrapolate from `positionSeconds` and `updatedAt`
/// while playing.
public struct PlaybackSnapshot: Codable, Hashable, Sendable, Identifiable {
    public var deviceID: DeviceID
    public var deviceName: String
    public var platform: DeviceMetadata.Platform
    public var sessionID: SessionID
    public var track: PlaybackTrack?
    public var isPlaying: Bool
    public var positionSeconds: Double
    public var playbackRate: Double
    public var durationSeconds: Double
    public var shuffleEnabled: Bool
    public var repeatMode: PlaybackRepeatMode
    public var queueID: String?
    public var queueCount: Int
    public var ownershipEpoch: Int64
    public var revision: CloudRevision
    public var updatedAt: Date

    public var id: String { deviceID.rawValue }

    public init(
        deviceID: DeviceID,
        deviceName: String,
        platform: DeviceMetadata.Platform,
        sessionID: SessionID,
        track: PlaybackTrack? = nil,
        isPlaying: Bool = false,
        positionSeconds: Double = 0,
        playbackRate: Double = 1,
        durationSeconds: Double = 0,
        shuffleEnabled: Bool = false,
        repeatMode: PlaybackRepeatMode = .off,
        queueID: String? = nil,
        queueCount: Int = 0,
        ownershipEpoch: Int64 = 0,
        revision: CloudRevision = .zero,
        updatedAt: Date = Date()
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.platform = platform
        self.sessionID = sessionID
        self.track = track
        self.isPlaying = isPlaying
        self.positionSeconds = max(0, positionSeconds)
        self.playbackRate = max(0, playbackRate)
        self.durationSeconds = max(0, durationSeconds)
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.queueID = queueID
        self.queueCount = max(0, queueCount)
        self.ownershipEpoch = ownershipEpoch
        self.revision = revision
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case deviceID, deviceName, platform, sessionID, track, isPlaying, positionSeconds
        case playbackRate, durationSeconds, shuffleEnabled, repeatMode, queueID, queueCount
        case ownershipEpoch, revision, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(DeviceID.self, forKey: .deviceID)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "OpenTunes Device"
        platform = try c.decodeIfPresent(DeviceMetadata.Platform.self, forKey: .platform) ?? .unknown
        sessionID = try c.decode(SessionID.self, forKey: .sessionID)
        track = try c.decodeIfPresent(PlaybackTrack.self, forKey: .track)
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        positionSeconds = try c.decodeIfPresent(Double.self, forKey: .positionSeconds) ?? 0
        playbackRate = try c.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        shuffleEnabled = try c.decodeIfPresent(Bool.self, forKey: .shuffleEnabled) ?? false
        repeatMode = try c.decodeIfPresent(PlaybackRepeatMode.self, forKey: .repeatMode) ?? .off
        queueID = try c.decodeIfPresent(String.self, forKey: .queueID)
        queueCount = try c.decodeIfPresent(Int.self, forKey: .queueCount) ?? 0
        ownershipEpoch = try c.decodeIfPresent(Int64.self, forKey: .ownershipEpoch) ?? 0
        revision = try c.decodeIfPresent(CloudRevision.self, forKey: .revision) ?? .zero
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    /// Position extrapolated to `date` without a network read every second.
    public func extrapolatedPosition(at date: Date) -> Double {
        let elapsed = max(0, date.timeIntervalSince(updatedAt))
        let raw = isPlaying ? positionSeconds + elapsed * playbackRate : positionSeconds
        let upperBound = durationSeconds > 0 ? durationSeconds : .greatestFiniteMagnitude
        return min(max(0, raw), upperBound)
    }

    /// A session with no update for a while is no longer shown as live.
    public func isStale(at date: Date = Date(), staleAfter: TimeInterval = 90) -> Bool {
        date.timeIntervalSince(updatedAt) > staleAfter
    }

    public var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1, max(0, positionSeconds / durationSeconds))
    }
}

/// In-memory registry of the latest snapshot per device, merging by revision.
public actor LivePlaybackRegistry {
    private var snapshots: [String: PlaybackSnapshot] = [:]
    private var ownership: [String: DeviceID] = [:]

    public init() {}

    public func apply(_ snapshot: PlaybackSnapshot) -> PlaybackSnapshot {
        if let existing = snapshots[snapshot.deviceID.rawValue] {
            let isOlder = snapshot.revision < existing.revision
            let sameRevisionButOlderTimestamp = snapshot.revision == existing.revision
                && snapshot.updatedAt < existing.updatedAt
            if isOlder || sameRevisionButOlderTimestamp {
                return existing
            }
        }
        snapshots[snapshot.deviceID.rawValue] = snapshot
        return snapshot
    }

    public func remove(deviceID: DeviceID) {
        snapshots.removeValue(forKey: deviceID.rawValue)
        if ownership.values.contains(deviceID) {
            for (key, value) in ownership where value == deviceID {
                ownership.removeValue(forKey: key)
            }
        }
    }

    public func snapshot(for deviceID: DeviceID) -> PlaybackSnapshot? {
        snapshots[deviceID.rawValue]
    }

    public func activeSnapshots(at date: Date = Date(), staleAfter: TimeInterval = 90) -> [PlaybackSnapshot] {
        snapshots.values
            .filter { !$0.isStale(at: date, staleAfter: staleAfter) }
            .sorted { lhs, rhs in
                if lhs.isPlaying != rhs.isPlaying { return lhs.isPlaying && !rhs.isPlaying }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    /// The device currently owning playback: the newest playing device.
    public func owningDevice(at date: Date = Date(), staleAfter: TimeInterval = 90) -> DeviceID? {
        activeSnapshots(at: date, staleAfter: staleAfter).first(where: \.isPlaying)?.deviceID
    }

    public func prune(before cutoff: Date) {
        snapshots = snapshots.filter { $0.value.updatedAt >= cutoff }
    }
}
