import Combine
import Foundation
#if canImport(GroupActivities)
@preconcurrency import GroupActivities
#endif

// MARK: - SharePlay Activity

/// Native Apple SharePlay `GroupActivity` for synchronized OpenTune listening sessions.
public struct OpenTuneListeningActivity: Codable, Sendable, Hashable {
    public static let activityIdentifier = "com.opentune.shareplay.listening"

    public var sessionId: String
    public var title: String
    public var subtitle: String?
    public var initialTrack: SocialTrackRef?
    public var fallbackURL: URL?

    public init(
        sessionId: String = UUID().uuidString,
        title: String,
        subtitle: String? = nil,
        initialTrack: SocialTrackRef? = nil,
        fallbackURL: URL? = nil
    ) {
        self.sessionId = sessionId
        self.title = title
        self.subtitle = subtitle
        self.initialTrack = initialTrack
        self.fallbackURL = fallbackURL
    }
}

#if canImport(GroupActivities)
extension OpenTuneListeningActivity: GroupActivity {
    public var metadata: GroupActivityMetadata {
        var meta = GroupActivityMetadata()
        meta.title = title
        meta.subtitle = subtitle ?? initialTrack.map { "\($0.title) — \($0.artist)" }
        meta.type = .listenTogether
        meta.fallbackURL = fallbackURL ?? QRCodeGenerator.sharedPlaylistURL(sessionId: sessionId)
        return meta
    }
}
#endif

// MARK: - SharePlay Sync Messages

/// Synchronized playback and queue control messages exchanged over `GroupSessionMessenger`.
public struct SharePlayMessage: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public enum Action: Codable, Sendable, Hashable {
        case play(track: SocialTrackRef, positionSeconds: Double, playbackRate: Double)
        case pause(positionSeconds: Double)
        case resume(positionSeconds: Double, playbackRate: Double)
        case seek(positionSeconds: Double)
        case changeTrack(track: SocialTrackRef, positionSeconds: Double, autoplay: Bool)
        case replaceQueue(tracks: [SocialTrackRef], startIndex: Int)
        case appendQueue(tracks: [SocialTrackRef])
        case requestSync
        case syncSnapshot(
            track: SocialTrackRef?,
            isPlaying: Bool,
            positionSeconds: Double,
            playbackRate: Double
        )
    }

    public var id: String
    public var senderId: String
    public var sequence: UInt64
    public var sentAtMs: Int64
    public var action: Action
    public var schemaVersion: Int

    public init(
        id: String = UUID().uuidString,
        senderId: String,
        sequence: UInt64,
        sentAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        action: Action,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.senderId = senderId
        self.sequence = sequence
        self.sentAtMs = sentAtMs
        self.action = action
        self.schemaVersion = schemaVersion
    }
}

/// Platform-neutral outcome of attempting to activate a SharePlay activity.
public enum SharePlayActivationOutcome: Sendable, Equatable {
    case activated
    case activationDisabled
    case cancelled
    case unsupported
}

// MARK: - SharePlay Service

/// Coordinates Apple `GroupActivities` / SharePlay listening sessions, synchronized playback
/// commands via `GroupSessionMessenger`, and playback authority handoff with `SharedPlaylistService`.
@MainActor
public final class SharePlayService: ObservableObject {
    @Published public private(set) var sessionState: SharePlaySessionState = SharePlaySessionState()
    @Published public private(set) var isSharePlayActive: Bool = false
    @Published public private(set) var activeParticipantIds: [String] = []
    @Published public private(set) var activeActivity: OpenTuneListeningActivity?
    /// True on the device that activated the activity (the session's host).
    @Published public private(set) var isSessionInitiator: Bool = false
    @Published public private(set) var lastError: SocialError?

    /// Invoked whenever SharePlay gains (`true`) or releases (`false`) playback authority
    /// so `SharedPlaylistService` yields control and avoids conflicting playback controllers.
    public var onSharePlayAuthorityChanged: (@MainActor (Bool) -> Void)?

    private var playbackBridge: (any SocialPlaybackBridge)?
    private let localSenderId: String
    private var outgoingSequence: UInt64 = 0
    private var seenMessageIds: Set<String> = []
    private var isApplyingRemoteCommand: Bool = false

    private var authorityContinuations: [UUID: AsyncStream<Bool>.Continuation] = [:]
    private var sessionObserverTask: Task<Void, Never>?
    private var messageListenerTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    #if canImport(GroupActivities)
    private var groupSession: GroupSession<OpenTuneListeningActivity>?
    private var messenger: GroupSessionMessenger?
    #endif

    public init(
        playbackBridge: (any SocialPlaybackBridge)? = nil,
        localSenderId: String = UUID().uuidString
    ) {
        self.playbackBridge = playbackBridge
        self.localSenderId = localSenderId
    }

    public convenience init(ecosystem: SocialEcosystem) {
        self.init(
            playbackBridge: ecosystem.bridges.playback,
            localSenderId: ecosystem.activeUserId ?? UUID().uuidString
        )
    }

    /// Updates the host playback bridge if initialized lazily.
    public func updatePlaybackBridge(_ bridge: (any SocialPlaybackBridge)?) {
        self.playbackBridge = bridge
    }

    /// Async stream emitting `isSharePlayActive` immediately and on every authority transition.
    public func authorityStream() -> AsyncStream<Bool> {
        let id = UUID()
        let current = isSharePlayActive
        return AsyncStream { continuation in
            continuation.yield(current)
            self.authorityContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.authorityContinuations.removeValue(forKey: id)
                }
            }
        }
    }

    // MARK: - Session Discovery & Lifecycle

    /// Begins listening for incoming `OpenTuneListeningActivity` SharePlay sessions.
    public func startObservingSessions() {
        #if canImport(GroupActivities)
        guard sessionObserverTask == nil else { return }
        sessionObserverTask = Task { @MainActor [weak self] in
            for await session in OpenTuneListeningActivity.sessions() {
                guard let self, !Task.isCancelled else { break }
                self.configureSession(session)
            }
        }
        #else
        SocialLogger.sync.debug("SharePlay unavailable on this platform; skipping session observation.")
        #endif
    }

    /// Stops listening for new SharePlay sessions without terminating an active session.
    public func stopObservingSessions() {
        sessionObserverTask?.cancel()
        sessionObserverTask = nil
    }

    /// Prepares and activates a SharePlay listening activity.
    public func activate(activity: OpenTuneListeningActivity) async throws -> SharePlayActivationOutcome {
        #if canImport(GroupActivities)
        let result = await activity.prepareForActivation()
        switch result {
        case .activationPreferred:
            do {
                let didActivate = try await activity.activate()
                if didActivate {
                    self.activeActivity = activity
                    self.isSessionInitiator = true
                    return .activated
                }
                return .cancelled
            } catch {
                let socialError = SocialError.backendError(
                    code: "shareplay-activate",
                    message: SocialLogger.redact(text: error.localizedDescription)
                )
                self.lastError = socialError
                throw socialError
            }
        case .activationDisabled:
            return .activationDisabled
        case .cancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
        #else
        throw SocialError.unsupportedPlatformFeature("SharePlay")
        #endif
    }

    /// Joins the currently discovered SharePlay session if waiting.
    public func joinCurrentSession() {
        #if canImport(GroupActivities)
        guard let session = groupSession else { return }
        session.join()
        #endif
    }

    /// Leaves the active SharePlay session locally while allowing other participants to continue.
    public func leaveSession() {
        #if canImport(GroupActivities)
        groupSession?.leave()
        teardownCurrentSession(finalStatus: .inactive)
        #endif
    }

    /// Ends the active SharePlay session for all participants.
    public func endSession() {
        #if canImport(GroupActivities)
        groupSession?.end()
        teardownCurrentSession(finalStatus: .invalidated)
        #endif
    }

    // MARK: - Playback Coordination

    /// Plays a track locally (via `SocialPlaybackBridge`) and broadcasts the play command over SharePlay.
    public func broadcastPlay(
        track: SocialTrackRef,
        positionSeconds: Double = 0,
        playbackRate: Double = 1.0
    ) async throws {
        if let playbackBridge, !isApplyingRemoteCommand {
            try await playbackBridge.play(track: track, at: positionSeconds, rate: playbackRate)
        }
        try await sendAction(.play(track: track, positionSeconds: positionSeconds, playbackRate: playbackRate))
    }

    /// Pauses playback locally and broadcasts the pause command over SharePlay.
    public func broadcastPause() async throws {
        let pos = await playbackBridge?.positionSeconds ?? 0
        if let playbackBridge, !isApplyingRemoteCommand {
            await playbackBridge.pause()
        }
        try await sendAction(.pause(positionSeconds: pos))
    }

    /// Resumes playback locally and broadcasts the resume command over SharePlay.
    public func broadcastResume() async throws {
        let pos = await playbackBridge?.positionSeconds ?? 0
        let rate = await playbackBridge?.playbackRate ?? 1.0
        if let playbackBridge, !isApplyingRemoteCommand {
            await playbackBridge.resume()
        }
        try await sendAction(.resume(positionSeconds: pos, playbackRate: rate))
    }

    /// Seeks playback locally and broadcasts the seek position over SharePlay.
    public func broadcastSeek(to positionSeconds: Double) async throws {
        if let playbackBridge, !isApplyingRemoteCommand {
            await playbackBridge.seek(to: positionSeconds)
        }
        try await sendAction(.seek(positionSeconds: positionSeconds))
    }

    /// Replaces the playback queue locally and broadcasts the queue update over SharePlay.
    public func broadcastReplaceQueue(_ tracks: [SocialTrackRef], startIndex: Int = 0) async throws {
        if let playbackBridge, !isApplyingRemoteCommand {
            try await playbackBridge.replaceQueue(tracks, startIndex: startIndex)
        }
        try await sendAction(.replaceQueue(tracks: tracks, startIndex: startIndex))
    }

    /// Appends tracks to the playback queue locally and broadcasts the update over SharePlay.
    public func broadcastAppendQueue(_ tracks: [SocialTrackRef]) async throws {
        if let playbackBridge, !isApplyingRemoteCommand {
            try await playbackBridge.appendToQueue(tracks)
        }
        try await sendAction(.appendQueue(tracks: tracks))
    }

    /// Requests a state snapshot from active SharePlay peers (e.g., immediately upon joining).
    public func requestSyncFromPeers() async throws {
        try await sendAction(.requestSync)
    }

    /// Sends the playback state this device is already in — a track change or a
    /// play/pause the user made here — to the rest of the group.
    ///
    /// Unlike ``broadcastPlay(track:positionSeconds:playbackRate:)`` and its
    /// siblings this never re-commands the local player, so mirroring local
    /// changes cannot restart the track the user is listening to.
    public func broadcastLocalState(
        track: SocialTrackRef?,
        isPlaying: Bool,
        positionSeconds: Double,
        playbackRate: Double
    ) async throws {
        guard isSharePlayActive else {
            throw SocialError.sessionNotFound("No active SharePlay session.")
        }
        guard let track else { return }
        if isPlaying {
            try await sendAction(
                .play(
                    track: track,
                    positionSeconds: positionSeconds,
                    playbackRate: playbackRate
                )
            )
        } else {
            try await sendAction(.pause(positionSeconds: positionSeconds))
        }
    }

    // MARK: - Private Session Management

    #if canImport(GroupActivities)
    private func configureSession(_ session: GroupSession<OpenTuneListeningActivity>) {
        teardownCurrentSession(finalStatus: .inactive)

        self.groupSession = session
        self.activeActivity = session.activity
        let messenger = GroupSessionMessenger(session: session)
        self.messenger = messenger

        self.sessionState = SharePlaySessionState(
            status: .waiting,
            activityId: OpenTuneListeningActivity.activityIdentifier,
            linkedSocialSessionId: session.activity.sessionId,
            participantCount: session.activeParticipants.count,
            updatedAt: Date()
        )

        session.$state
            .map { state -> SharePlaySessionState.Status in
                switch state {
                case .waiting:
                    return .waiting
                case .joined:
                    return .joined
                case .invalidated:
                    return .invalidated
                @unknown default:
                    return .inactive
                }
            }
            .sink { [weak self] mappedStatus in
                Task { @MainActor [weak self] in
                    self?.handleStateTransition(mappedStatus)
                }
            }
            .store(in: &cancellables)

        session.$activeParticipants
            .map { participants in
                participants.map { $0.id.uuidString }.sorted()
            }
            .sink { [weak self] participantIds in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeParticipantIds = participantIds
                    self.sessionState.participantCount = participantIds.count
                    self.sessionState.updatedAt = Date()
                }
            }
            .store(in: &cancellables)

        messageListenerTask = Task { @MainActor [weak self] in
            for await (message, _) in messenger.messages(of: SharePlayMessage.self) {
                guard let self, !Task.isCancelled else { break }
                await self.handleIncomingMessage(message)
            }
        }

        session.join()
    }

    private func handleStateTransition(_ status: SharePlaySessionState.Status) {
        sessionState.status = status
        sessionState.updatedAt = Date()

        switch status {
        case .joined:
            setSharePlayAuthority(active: true)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.isSessionInitiator else {
                    try? await self.requestSyncFromPeers()
                    return
                }
                // The host opens the session with what it is really playing, so
                // joiners never have to guess or adopt a peer's stale state.
                let bridge = self.playbackBridge
                let track = await bridge?.currentTrack
                let isPlaying = await bridge?.isPlaying ?? false
                let position = await bridge?.positionSeconds ?? 0
                let rate = await bridge?.playbackRate ?? 1
                try? await self.broadcastLocalState(
                    track: track,
                    isPlaying: isPlaying,
                    positionSeconds: position,
                    playbackRate: rate
                )
            }
        case .invalidated, .inactive:
            teardownCurrentSession(finalStatus: status)
        case .waiting:
            setSharePlayAuthority(active: false)
        }
    }

    private func teardownCurrentSession(finalStatus: SharePlaySessionState.Status) {
        messageListenerTask?.cancel()
        messageListenerTask = nil
        isSessionInitiator = false
        cancellables.removeAll()
        messenger = nil
        groupSession = nil
        activeParticipantIds = []
        activeActivity = nil
        seenMessageIds.removeAll()

        sessionState = SharePlaySessionState(
            status: finalStatus,
            activityId: nil,
            linkedSocialSessionId: nil,
            participantCount: 0,
            updatedAt: Date()
        )
        setSharePlayAuthority(active: false)
    }
    #endif

    private func setSharePlayAuthority(active: Bool) {
        guard isSharePlayActive != active else { return }
        isSharePlayActive = active
        onSharePlayAuthorityChanged?(active)
        for continuation in authorityContinuations.values {
            continuation.yield(active)
        }
        SocialLogger.sync.info("SharePlay playback authority changed: active=\(active, privacy: .public)")
    }

    private func sendAction(_ action: SharePlayMessage.Action) async throws {
        #if canImport(GroupActivities)
        guard let messenger else {
            throw SocialError.sessionNotFound("No active SharePlay session.")
        }
        outgoingSequence += 1
        let message = SharePlayMessage(
            senderId: localSenderId,
            sequence: outgoingSequence,
            action: action
        )
        seenMessageIds.insert(message.id)
        do {
            try await messenger.send(message)
        } catch {
            let socialError = SocialError.backendError(
                code: "shareplay-send",
                message: SocialLogger.redact(text: error.localizedDescription)
            )
            lastError = socialError
            throw socialError
        }
        #else
        throw SocialError.unsupportedPlatformFeature("SharePlay")
        #endif
    }

    private func handleIncomingMessage(_ message: SharePlayMessage) async {
        guard message.senderId != localSenderId else { return }
        guard !seenMessageIds.contains(message.id) else { return }
        seenMessageIds.insert(message.id)
        if seenMessageIds.count > 500 {
            seenMessageIds.removeAll(keepingCapacity: true)
            seenMessageIds.insert(message.id)
        }

        guard let playbackBridge else { return }

        if case .requestSync = message.action {
            guard isSessionInitiator else { return }
            let track = await playbackBridge.currentTrack
            let isPlaying = await playbackBridge.isPlaying
            let position = await playbackBridge.positionSeconds
            let rate = await playbackBridge.playbackRate
            try? await sendAction(
                .syncSnapshot(
                    track: track,
                    isPlaying: isPlaying,
                    positionSeconds: position,
                    playbackRate: rate
                )
            )
            return
        }

        isApplyingRemoteCommand = true
        defer { isApplyingRemoteCommand = false }

        let latencyCompensationSeconds: Double = {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let deltaMs = max(0, min(5_000, nowMs - message.sentAtMs))
            return Double(deltaMs) / 1000.0
        }()

        do {
            switch message.action {
            case .play(let track, let position, let rate):
                try await playbackBridge.play(
                    track: track,
                    at: position + latencyCompensationSeconds * rate,
                    rate: rate
                )
            case .pause(let position):
                await playbackBridge.pause()
                await playbackBridge.seek(to: position)
            case .resume(let position, let rate):
                await playbackBridge.setPlaybackRate(rate)
                await playbackBridge.seek(to: position + latencyCompensationSeconds * rate)
                await playbackBridge.resume()
            case .seek(let position):
                await playbackBridge.seek(to: position)
            case .changeTrack(let track, let position, let autoplay):
                try await playbackBridge.play(track: track, at: position, rate: 1.0)
                if !autoplay {
                    await playbackBridge.pause()
                }
            case .replaceQueue(let tracks, let startIndex):
                try await playbackBridge.replaceQueue(tracks, startIndex: startIndex)
            case .appendQueue(let tracks):
                try await playbackBridge.appendToQueue(tracks)
            case .syncSnapshot(let track, let isPlaying, let position, let rate):
                if let track {
                    let targetPos = isPlaying ? position + latencyCompensationSeconds * rate : position
                    try await playbackBridge.play(track: track, at: targetPos, rate: rate)
                    if !isPlaying {
                        await playbackBridge.pause()
                    }
                }
            case .requestSync:
                break
            }
        } catch {
            SocialLogger.sync.error("Failed applying SharePlay message: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }
}
