import Foundation

public enum DriftCorrectionAction: Sendable, Equatable, Hashable {
    case none
    case rateNudge(Float)
    case seek(Double)
}

public enum PlaybackRevisionValidation: Sendable, Equatable, Hashable {
    case accept
    case rejectedOutOfOrder(incomingSequence: Int64, currentSequence: Int64)
    case rejectedDuplicateOrStale(sequence: Int64, incomingTimestampMs: Int64, currentTimestampMs: Int64)

    public var isAccepted: Bool {
        if case .accept = self { return true }
        return false
    }
}

public enum PlaybackSyncMath {
    public static let deadbandSeconds: Double = 0.15
    public static let seekThresholdSeconds: Double = 0.80
    public static let maxRateNudgeDelta: Double = 0.06
    public static let minPlaybackRate: Double = 0.5
    public static let maxPlaybackRate: Double = 2.0

    public static func projectedPositionSeconds(
        for state: AuthoritativePlaybackState,
        estimatedServerTimeMs: Int64,
        scheduledStartServerMs: Int64? = nil
    ) -> Double {
        let basePosition = max(0, state.positionSeconds)
        let clampedPosition: Double
        if let duration = state.currentTrack?.durationSeconds, duration > 0 {
            clampedPosition = min(basePosition, duration)
        } else {
            clampedPosition = basePosition
        }

        guard state.isPlaying else {
            return clampedPosition
        }

        let anchorMs: Int64
        if let scheduledStartServerMs, scheduledStartServerMs > state.serverTimestampMs {
            if estimatedServerTimeMs < scheduledStartServerMs {
                return clampedPosition
            }
            anchorMs = scheduledStartServerMs
        } else {
            anchorMs = state.serverTimestampMs
        }

        let elapsedSeconds = max(0, Double(estimatedServerTimeMs - anchorMs) / 1000.0)
        let rate = state.playbackRate > 0 ? state.playbackRate : 1.0
        let projected = max(0, clampedPosition + elapsedSeconds * rate)

        if let duration = state.currentTrack?.durationSeconds, duration > 0 {
            return min(projected, duration)
        }
        return projected
    }

    public static func driftSeconds(
        expectedPositionSeconds: Double,
        actualPositionSeconds: Double
    ) -> Double {
        expectedPositionSeconds - actualPositionSeconds
    }

    public static func correctionAction(
        expectedPositionSeconds: Double,
        actualPositionSeconds: Double,
        basePlaybackRate: Double = 1.0
    ) -> DriftCorrectionAction {
        let drift = driftSeconds(
            expectedPositionSeconds: expectedPositionSeconds,
            actualPositionSeconds: actualPositionSeconds
        )
        let absDrift = abs(drift)

        if absDrift < deadbandSeconds {
            return .none
        }

        if absDrift >= seekThresholdSeconds {
            return .seek(max(0, expectedPositionSeconds))
        }

        let normalizedFraction = min(
            1.0,
            max(0.0, (absDrift - deadbandSeconds) / (seekThresholdSeconds - deadbandSeconds))
        )
        let nudgeMagnitude = 0.015 + normalizedFraction * (maxRateNudgeDelta - 0.015)
        let safeBaseRate = basePlaybackRate > 0 ? basePlaybackRate : 1.0
        let targetRate = drift > 0
            ? safeBaseRate + nudgeMagnitude
            : safeBaseRate - nudgeMagnitude
        let clampedRate = min(maxPlaybackRate, max(minPlaybackRate, targetRate))
        return .rateNudge(Float(clampedRate))
    }

    public static func validateRevision(
        incoming: AuthoritativePlaybackState,
        current: AuthoritativePlaybackState?
    ) -> PlaybackRevisionValidation {
        guard let current else {
            return .accept
        }

        if incoming.sequenceNumber < current.sequenceNumber {
            return .rejectedOutOfOrder(
                incomingSequence: incoming.sequenceNumber,
                currentSequence: current.sequenceNumber
            )
        }

        if incoming.sequenceNumber == current.sequenceNumber {
            if incoming.serverTimestampMs <= current.serverTimestampMs {
                return .rejectedDuplicateOrStale(
                    sequence: incoming.sequenceNumber,
                    incomingTimestampMs: incoming.serverTimestampMs,
                    currentTimestampMs: current.serverTimestampMs
                )
            }
        }

        return .accept
    }
}

public enum PlaybackSyncStatus: Sendable, Equatable {
    case idle
    case syncing(sessionId: String)
    case inSync(sessionId: String, driftMs: Double)
    case correcting(sessionId: String, action: DriftCorrectionAction)
    case buffering(sessionId: String)
    case reconnecting(sessionId: String)
    case hostDisconnected(sessionId: String, hostUserId: String)
    case trackUnavailable(sessionId: String, trackId: String, reason: String?)
    case yieldedToExternalAuthority(reason: String)
}

public actor PlaybackSyncEngine {
    private var playbackBridge: (any SocialPlaybackBridge)?
    private let clockSync: ServerClockSync
    private let diagnostics: SocialDiagnostics

    public let echoSuppressionWindowSeconds: TimeInterval

    public let driftPollIntervalSeconds: TimeInterval

    private var activeSessionId: String?
    private var currentAuthoritativeState: AuthoritativePlaybackState?
    private var currentScheduledStartServerMs: Int64?
    private var isBuffering: Bool = false
    private var isHostDisconnected: Bool = false
    private var externalAuthorityReason: String?
    private var isRateNudgeActive: Bool = false

    private var echoSuppressionUntilNanos: UInt64 = 0
    private var unavailableTrackIds: Set<String> = []

    private var driftMonitorTask: Task<Void, Never>?
    private var scheduledStartTask: Task<Void, Never>?
    private var localEventsTask: Task<Void, Never>?

    private var status: PlaybackSyncStatus = .idle
    private var statusContinuations: [UUID: AsyncStream<PlaybackSyncStatus>.Continuation] = [:]

    private var onUnavailableTrack: (@Sendable (String, String?) -> Void)?
    private var onLocalPlaybackIntent: (@Sendable (SocialPlaybackEvent) -> Void)?

    public init(
        playbackBridge: (any SocialPlaybackBridge)?,
        clockSync: ServerClockSync,
        diagnostics: SocialDiagnostics = .shared,
        echoSuppressionWindowSeconds: TimeInterval = 0.65,
        driftPollIntervalSeconds: TimeInterval = 1.0
    ) {
        self.playbackBridge = playbackBridge
        self.clockSync = clockSync
        self.diagnostics = diagnostics
        self.echoSuppressionWindowSeconds = max(0.1, echoSuppressionWindowSeconds)
        self.driftPollIntervalSeconds = max(0.25, driftPollIntervalSeconds)
    }

    public func updatePlaybackBridge(_ bridge: (any SocialPlaybackBridge)?) {
        self.playbackBridge = bridge
    }

    public func start(sessionId: String) {
        if activeSessionId != sessionId {
            stopInternal()
            activeSessionId = sessionId
            currentAuthoritativeState = nil
            currentScheduledStartServerMs = nil
            isBuffering = false
            isHostDisconnected = false
            unavailableTrackIds.removeAll()
        }

        if let reason = externalAuthorityReason {
            updateStatus(.yieldedToExternalAuthority(reason: reason))
        } else {
            updateStatus(.syncing(sessionId: sessionId))
        }

        startLocalEventObserverIfNeeded()
        startDriftMonitorIfNeeded()
    }

    public func stop() {
        stopInternal()
        updateStatus(.idle)
    }

    public func currentStatus() -> PlaybackSyncStatus {
        status
    }

    public func latestAuthoritativeState() -> AuthoritativePlaybackState? {
        currentAuthoritativeState
    }

    public func unavailableTracks() -> Set<String> {
        unavailableTrackIds
    }

    public func isSuppressingLocalEcho() -> Bool {
        DispatchTime.now().uptimeNanoseconds < echoSuppressionUntilNanos
    }

    public func setOnUnavailableTrack(_ handler: (@Sendable (String, String?) -> Void)?) {
        self.onUnavailableTrack = handler
    }

    public func setOnLocalPlaybackIntent(_ handler: (@Sendable (SocialPlaybackEvent) -> Void)?) {
        self.onLocalPlaybackIntent = handler
    }

    public func statusStream() -> AsyncStream<PlaybackSyncStatus> {
        let id = UUID()
        let current = status
        return AsyncStream { continuation in
            continuation.yield(current)
            self.statusContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeStatusContinuation(id: id)
                }
            }
        }
    }

    public func yieldAuthority(reason: String) {
        externalAuthorityReason = reason
        scheduledStartTask?.cancel()
        scheduledStartTask = nil
        updateStatus(.yieldedToExternalAuthority(reason: reason))
        SocialLogger.sync.info("PlaybackSyncEngine yielded authority: \(reason, privacy: .public)")
    }

    public func resumeAuthority() async {
        externalAuthorityReason = nil
        if let state = currentAuthoritativeState {
            await applyStateToPlayer(
                state,
                previousState: nil,
                scheduledStartServerMs: currentScheduledStartServerMs,
                forceReconcile: true
            )
        } else if let sessionId = activeSessionId {
            updateStatus(.syncing(sessionId: sessionId))
        }
    }

    @discardableResult
    public func applyAuthoritativeState(
        _ incoming: AuthoritativePlaybackState,
        scheduledStartServerMs: Int64? = nil,
        force: Bool = false
    ) async -> PlaybackRevisionValidation {
        if !force {
            let validation = PlaybackSyncMath.validateRevision(
                incoming: incoming,
                current: currentAuthoritativeState
            )
            guard validation.isAccepted else {
                SocialLogger.sync.debug("Ignored stale/duplicate playback state seq=\(incoming.sequenceNumber)")
                return validation
            }
        }

        let previous = currentAuthoritativeState
        currentAuthoritativeState = incoming
        currentScheduledStartServerMs = scheduledStartServerMs
        isHostDisconnected = false

        guard externalAuthorityReason == nil else {
            return .accept
        }

        await applyStateToPlayer(
            incoming,
            previousState: previous,
            scheduledStartServerMs: scheduledStartServerMs,
            forceReconcile: force
        )
        return .accept
    }

    public func setBuffering(_ buffering: Bool) async {
        guard isBuffering != buffering else { return }
        isBuffering = buffering

        guard let sessionId = activeSessionId else { return }
        if buffering {
            updateStatus(.buffering(sessionId: sessionId))
        } else if externalAuthorityReason == nil, let state = currentAuthoritativeState {
            await applyStateToPlayer(
                state,
                previousState: state,
                scheduledStartServerMs: currentScheduledStartServerMs,
                forceReconcile: true
            )
        }
    }

    public func handleReconnection(latestState: AuthoritativePlaybackState?) async {
        guard let sessionId = activeSessionId else { return }
        isBuffering = false
        updateStatus(.reconnecting(sessionId: sessionId))

        guard let latestState else { return }
        await applyAuthoritativeState(latestState, scheduledStartServerMs: nil, force: true)
    }

    public func handleHostDisconnected(hostUserId: String, pauseLocalPlayback: Bool = false) async {
        guard let sessionId = activeSessionId else { return }
        isHostDisconnected = true
        updateStatus(.hostDisconnected(sessionId: sessionId, hostUserId: hostUserId))

        if pauseLocalPlayback, externalAuthorityReason == nil, let bridge = playbackBridge {
            armEchoSuppression()
            await bridge.pause()
        }
        SocialLogger.sync.notice("Host disconnected in session \(sessionId, privacy: .public)")
    }

    public func handleHostMigrated(
        newHostUserId: String,
        latestState: AuthoritativePlaybackState?
    ) async {
        guard let sessionId = activeSessionId else { return }
        isHostDisconnected = false
        SocialLogger.sync.info("Host migrated to \(SocialLogger.redact(userId: newHostUserId), privacy: .public) in session \(sessionId, privacy: .public)")

        if let latestState {
            await applyAuthoritativeState(latestState, scheduledStartServerMs: nil, force: true)
        } else {
            updateStatus(.syncing(sessionId: sessionId))
        }
    }

    public func reportUnavailableTrack(trackId: String, reason: String? = nil) {
        unavailableTrackIds.insert(trackId)
        if let sessionId = activeSessionId {
            updateStatus(.trackUnavailable(sessionId: sessionId, trackId: trackId, reason: reason))
        }
        onUnavailableTrack?(trackId, reason)
        SocialLogger.sync.warning("Track unavailable during sync: \(trackId, privacy: .public)")
    }

    @discardableResult
    public func evaluateAndCorrectDrift() async -> DriftCorrectionAction {
        guard externalAuthorityReason == nil,
              !isBuffering,
              !isHostDisconnected,
              let sessionId = activeSessionId,
              let state = currentAuthoritativeState,
              state.currentTrack != nil,
              let bridge = playbackBridge else {
            return .none
        }

        let serverNowMs = await clockSync.estimatedServerTimeMs()
        if let scheduledStart = currentScheduledStartServerMs, serverNowMs < scheduledStart {
            return .none
        }

        let expectedPosition = PlaybackSyncMath.projectedPositionSeconds(
            for: state,
            estimatedServerTimeMs: serverNowMs,
            scheduledStartServerMs: currentScheduledStartServerMs
        )
        let actualPosition = await bridge.positionSeconds
        let drift = PlaybackSyncMath.driftSeconds(
            expectedPositionSeconds: expectedPosition,
            actualPositionSeconds: actualPosition
        )
        let driftMs = drift * 1000.0
        await diagnostics.recordSyncDrift(milliseconds: driftMs)

        if !state.isPlaying {
            if abs(drift) >= PlaybackSyncMath.seekThresholdSeconds {
                armEchoSuppression()
                await bridge.seek(to: expectedPosition)
                updateStatus(.correcting(sessionId: sessionId, action: .seek(expectedPosition)))
                return .seek(expectedPosition)
            }
            updateStatus(.inSync(sessionId: sessionId, driftMs: driftMs))
            return .none
        }

        let action = PlaybackSyncMath.correctionAction(
            expectedPositionSeconds: expectedPosition,
            actualPositionSeconds: actualPosition,
            basePlaybackRate: state.playbackRate
        )

        switch action {
        case .none:
            if isRateNudgeActive {
                isRateNudgeActive = false
                armEchoSuppression()
                await bridge.setPlaybackRate(state.playbackRate)
            }
            updateStatus(.inSync(sessionId: sessionId, driftMs: driftMs))

        case .rateNudge(let nudgedRate):
            isRateNudgeActive = true
            armEchoSuppression()
            await bridge.setPlaybackRate(Double(nudgedRate))
            updateStatus(.correcting(sessionId: sessionId, action: action))

        case .seek(let targetPosition):
            isRateNudgeActive = false
            armEchoSuppression()
            await bridge.seek(to: targetPosition)
            await bridge.setPlaybackRate(state.playbackRate)
            updateStatus(.correcting(sessionId: sessionId, action: action))
        }

        return action
    }

    private func applyStateToPlayer(
        _ state: AuthoritativePlaybackState,
        previousState: AuthoritativePlaybackState?,
        scheduledStartServerMs: Int64?,
        forceReconcile: Bool
    ) async {
        scheduledStartTask?.cancel()
        scheduledStartTask = nil

        guard let sessionId = activeSessionId, let bridge = playbackBridge else {
            return
        }

        guard let track = state.currentTrack else {
            armEchoSuppression()
            await bridge.pause()
            updateStatus(.inSync(sessionId: sessionId, driftMs: 0))
            return
        }

        let serverNowMs = await clockSync.estimatedServerTimeMs()
        let expectedPosition = PlaybackSyncMath.projectedPositionSeconds(
            for: state,
            estimatedServerTimeMs: serverNowMs,
            scheduledStartServerMs: scheduledStartServerMs
        )

        let localTrackId = await bridge.currentTrack?.id
        let trackChanged = forceReconcile
            || previousState?.currentTrack?.id != track.id
            || previousState?.currentEntryId != state.currentEntryId
            || localTrackId != track.id

        if state.isPlaying, let scheduledStartServerMs, scheduledStartServerMs > serverNowMs {
            let delaySeconds = Double(scheduledStartServerMs - serverNowMs) / 1000.0
            do {
                armEchoSuppression()
                try await bridge.play(track: track, at: expectedPosition, rate: state.playbackRate)
                armEchoSuppression()
                await bridge.pause()
            } catch {
                reportUnavailableTrack(trackId: track.id, reason: error.localizedDescription)
                return
            }

            scheduledStartTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, delaySeconds) * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                await self.executeScheduledResume(expectedSequence: state.sequenceNumber)
            }
            updateStatus(.syncing(sessionId: sessionId))
            return
        }

        if trackChanged {
            do {
                armEchoSuppression()
                try await bridge.play(track: track, at: expectedPosition, rate: state.playbackRate)
                if !state.isPlaying {
                    armEchoSuppression()
                    await bridge.pause()
                }
                isRateNudgeActive = false
                updateStatus(.inSync(sessionId: sessionId, driftMs: 0))
            } catch {
                reportUnavailableTrack(trackId: track.id, reason: error.localizedDescription)
            }
            return
        }

        let localIsPlaying = await bridge.isPlaying
        if state.isPlaying && !localIsPlaying {
            armEchoSuppression()
            await bridge.resume()
        } else if !state.isPlaying && localIsPlaying {
            armEchoSuppression()
            await bridge.pause()
        }

        let localRate = await bridge.playbackRate
        if abs(localRate - state.playbackRate) > 0.001 && !isRateNudgeActive {
            armEchoSuppression()
            await bridge.setPlaybackRate(state.playbackRate)
        }

        _ = await evaluateAndCorrectDrift()
    }

    private func executeScheduledResume(expectedSequence: Int64) async {
        guard externalAuthorityReason == nil,
              let state = currentAuthoritativeState,
              state.sequenceNumber == expectedSequence,
              state.isPlaying,
              let bridge = playbackBridge else {
            return
        }
        armEchoSuppression()
        await bridge.resume()
        if let sessionId = activeSessionId {
            updateStatus(.inSync(sessionId: sessionId, driftMs: 0))
        }
    }

    private func armEchoSuppression() {
        let windowNanos = UInt64(echoSuppressionWindowSeconds * 1_000_000_000)
        echoSuppressionUntilNanos = DispatchTime.now().uptimeNanoseconds + windowNanos
    }

    private func startDriftMonitorIfNeeded() {
        driftMonitorTask?.cancel()
        let intervalNanos = UInt64(driftPollIntervalSeconds * 1_000_000_000)
        driftMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNanos)
                guard !Task.isCancelled, let self else { break }
                _ = await self.evaluateAndCorrectDrift()
            }
        }
    }

    private func startLocalEventObserverIfNeeded() {
        localEventsTask?.cancel()
        guard let bridge = playbackBridge else { return }
        let stream = bridge.playbackEvents()
        localEventsTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                await self.handleLocalPlaybackEvent(event)
            }
        }
    }

    private func handleLocalPlaybackEvent(_ event: SocialPlaybackEvent) {
        guard !isSuppressingLocalEcho() else {
            return
        }
        guard externalAuthorityReason == nil else {
            return
        }
        onLocalPlaybackIntent?(event)
    }

    private func stopInternal() {
        driftMonitorTask?.cancel()
        driftMonitorTask = nil
        scheduledStartTask?.cancel()
        scheduledStartTask = nil
        localEventsTask?.cancel()
        localEventsTask = nil
        activeSessionId = nil
        currentAuthoritativeState = nil
        currentScheduledStartServerMs = nil
        isBuffering = false
        isHostDisconnected = false
        isRateNudgeActive = false
        echoSuppressionUntilNanos = 0
        unavailableTrackIds.removeAll()
    }

    private func updateStatus(_ newStatus: PlaybackSyncStatus) {
        guard status != newStatus else { return }
        status = newStatus
        for continuation in statusContinuations.values {
            continuation.yield(newStatus)
        }
    }

    private func removeStatusContinuation(id: UUID) {
        statusContinuations.removeValue(forKey: id)
    }
}
