import Foundation

/// Supported remote playback actions.
public enum RemoteCommandType: String, Codable, Sendable, CaseIterable {
    case play
    case pause
    case resume
    case next
    case previous
    case seek
    case setShuffle
    case setRepeat
    case addToQueue
    case removeFromQueue
    case reorderQueue
    case clearQueue
    case playSong
    case playAlbum
    case playPlaylist
    case startDJ
    case transferPlayback
    case setVolume
}

public enum RemoteCommandState: String, Codable, Sendable {
    case pending
    case delivered
    case acknowledged
    case failed
    case expired
    case rejected
}

/// Typed, validated command parameters. Free-form dictionaries would let an
/// untrusted client smuggle fields past validation, so every supported
/// parameter has a field and a check.
public struct RemoteCommandParameters: Codable, Hashable, Sendable {
    public var trackID: String?
    public var albumID: String?
    public var playlistID: String?
    public var queueEntryID: String?
    public var fromIndex: Int?
    public var toIndex: Int?
    public var positionSeconds: Double?
    public var shuffleEnabled: Bool?
    public var repeatMode: PlaybackRepeatMode?
    public var volume: Double?
    public var djMode: String?

    public init(
        trackID: String? = nil,
        albumID: String? = nil,
        playlistID: String? = nil,
        queueEntryID: String? = nil,
        fromIndex: Int? = nil,
        toIndex: Int? = nil,
        positionSeconds: Double? = nil,
        shuffleEnabled: Bool? = nil,
        repeatMode: PlaybackRepeatMode? = nil,
        volume: Double? = nil,
        djMode: String? = nil
    ) {
        self.trackID = trackID
        self.albumID = albumID
        self.playlistID = playlistID
        self.queueEntryID = queueEntryID
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.positionSeconds = positionSeconds
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.volume = volume
        self.djMode = djMode
    }

    func validate(for type: RemoteCommandType) -> CloudError? {
        switch type {
        case .seek:
            guard let positionSeconds, positionSeconds >= 0, positionSeconds.isFinite else {
                return .invalidPayload("Seek requires a non-negative position.")
            }
        case .playSong:
            guard let trackID, !trackID.isEmpty else { return .invalidPayload("A song is required.") }
        case .playAlbum:
            guard let albumID, !albumID.isEmpty else { return .invalidPayload("An album is required.") }
        case .playPlaylist:
            guard let playlistID, !playlistID.isEmpty else { return .invalidPayload("A playlist is required.") }
        case .reorderQueue:
            guard let fromIndex, let toIndex, fromIndex >= 0, toIndex >= 0 else {
                return .invalidPayload("Reordering requires valid from/to indices.")
            }
        case .setVolume:
            guard let volume, (0...1).contains(volume) else {
                return .invalidPayload("Volume must be between 0 and 1.")
            }
        default:
            break
        }
        return nil
    }
}

/// One authorized remote command.
public struct RemoteCommand: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var accountID: OpenTunesUserID
    public var sourceDeviceID: DeviceID
    public var targetDeviceID: DeviceID
    public var sessionID: SessionID
    public var type: RemoteCommandType
    public var parameters: RemoteCommandParameters
    public var createdAt: Date
    public var expiresAt: Date
    public var expectedRevision: CloudRevision?
    public var state: RemoteCommandState

    public init(
        id: String = CloudUUID.string(),
        accountID: OpenTunesUserID,
        sourceDeviceID: DeviceID,
        targetDeviceID: DeviceID,
        sessionID: SessionID,
        type: RemoteCommandType,
        parameters: RemoteCommandParameters = RemoteCommandParameters(),
        createdAt: Date = Date(),
        timeToLive: TimeInterval = 30,
        expectedRevision: CloudRevision? = nil,
        state: RemoteCommandState = .pending
    ) {
        self.id = id
        self.accountID = accountID
        self.sourceDeviceID = sourceDeviceID
        self.targetDeviceID = targetDeviceID
        self.sessionID = sessionID
        self.type = type
        self.parameters = parameters
        self.createdAt = createdAt
        self.expiresAt = createdAt.addingTimeInterval(max(1, timeToLive))
        self.expectedRevision = expectedRevision
        self.state = state
    }

    private enum CodingKeys: String, CodingKey {
        case id, accountID, sourceDeviceID, targetDeviceID, sessionID, type
        case parameters, createdAt, expiresAt, expectedRevision, state
    }

    /// Tolerant decoding: Firestore stores ISO-8601 strings while the
    /// Realtime Database stores epoch milliseconds.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        accountID = try c.decode(OpenTunesUserID.self, forKey: .accountID)
        sourceDeviceID = try c.decode(DeviceID.self, forKey: .sourceDeviceID)
        targetDeviceID = try c.decode(DeviceID.self, forKey: .targetDeviceID)
        sessionID = try c.decode(SessionID.self, forKey: .sessionID)
        type = try c.decode(RemoteCommandType.self, forKey: .type)
        parameters = try c.decodeIfPresent(RemoteCommandParameters.self, forKey: .parameters)
            ?? RemoteCommandParameters()
        createdAt = Self.decodeDate(c, key: .createdAt) ?? Date()
        expiresAt = Self.decodeDate(c, key: .expiresAt) ?? createdAt.addingTimeInterval(30)
        expectedRevision = try c.decodeIfPresent(CloudRevision.self, forKey: .expectedRevision)
        state = try c.decodeIfPresent(RemoteCommandState.self, forKey: .state) ?? .pending
    }

    private static func decodeDate(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> Date? {
        if let raw = try? container.decodeIfPresent(String.self, forKey: key) {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: raw) { return date }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            return plain.date(from: raw)
        }
        if let millis = try? container.decodeIfPresent(Double.self, forKey: key) {
            return Date(timeIntervalSince1970: millis > 1_000_000_000_000 ? millis / 1000 : millis)
        }
        return nil
    }

    public func isExpired(at date: Date = Date()) -> Bool {
        date >= expiresAt
    }

    /// Full validation before a target device may run the command.
    public func validate(at date: Date = Date(), for target: DeviceID) -> CloudError? {
        guard targetDeviceID == target else {
            return .permissionDenied
        }
        guard !isExpired(at: date) else {
            return .operationExpired
        }
        return parameters.validate(for: type)
    }
}

public struct RemoteCommandOutcome: Sendable, Equatable {
    public enum Verdict: String, Sendable, Equatable {
        case accepted
        case duplicate
        case expired
        case unauthorized
        case invalid
    }

    public var verdict: Verdict
    public var commandID: String
    public var detail: String?

    public init(verdict: Verdict, commandID: String, detail: String? = nil) {
        self.verdict = verdict
        self.commandID = commandID
        self.detail = detail
    }

    public var shouldExecute: Bool { verdict == .accepted }
}

/// Durable replay protection and acknowledgement ledger.
public actor RemoteCommandLedger {
    private struct State: Codable, Sendable {
        var processed: [String]
        var acknowledgements: [String: RemoteCommandState]
    }

    private static let maxRemembered = 5_000

    private let fileURL: URL
    private var state: State

    public init(accountID: OpenTunesUserID, paths: CloudPaths = CloudPaths()) {
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("remote-commands.json", in: directory)
        let loaded = (try? CloudFileStore.load(State.self, from: fileURL)) ?? nil
        self.state = loaded ?? State(processed: [], acknowledgements: [:])
    }

    /// Admits a command at most once. Expired and misdirected commands are
    /// rejected without being recorded, so a legitimate retry after clock skew
    /// can still succeed.
    public func admit(_ command: RemoteCommand, target: DeviceID, at date: Date = Date()) throws -> RemoteCommandOutcome {
        if state.processed.contains(command.id) {
            return RemoteCommandOutcome(verdict: .duplicate, commandID: command.id)
        }
        if command.targetDeviceID != target {
            return RemoteCommandOutcome(verdict: .unauthorized, commandID: command.id, detail: "Command targets another device.")
        }
        if command.isExpired(at: date) {
            return RemoteCommandOutcome(verdict: .expired, commandID: command.id)
        }
        if let error = command.parameters.validate(for: command.type) {
            return RemoteCommandOutcome(verdict: .invalid, commandID: command.id, detail: error.localizedDescription)
        }
        state.processed.append(command.id)
        if state.processed.count > Self.maxRemembered {
            state.processed.removeFirst(state.processed.count - Self.maxRemembered)
        }
        state.acknowledgements[command.id] = .delivered
        try persist()
        return RemoteCommandOutcome(verdict: .accepted, commandID: command.id)
    }

    /// Records the actual execution result. Nothing is reported to the user as
    /// successful before this happens on the target device.
    public func acknowledge(_ commandID: String, state newState: RemoteCommandState) throws {
        guard newState == .acknowledged || newState == .failed || newState == .rejected else {
            return
        }
        state.acknowledgements[commandID] = newState
        try persist()
    }

    public func acknowledgement(for commandID: String) -> RemoteCommandState? {
        state.acknowledgements[commandID]
    }

    public func hasProcessed(_ commandID: String) -> Bool {
        state.processed.contains(commandID)
    }

    private func persist() throws {
        try CloudFileStore.save(state, to: fileURL)
    }
}
