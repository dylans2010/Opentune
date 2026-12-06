import Foundation

// MARK: - Drift Correction & Revision Validation

/// Action recommended by `PlaybackSyncMath` to align local playback with authoritative session state.
public enum DriftCorrectionAction: Sendable, Equatable, Hashable {
    /// Drift is within the acceptable deadband (`|drift| < 0.15s`); no correction required.
    case none
    /// Mild drift (`0.15s <= |drift| < 0.80s`); temporarily adjust playback rate to converge smoothly.
    case rateNudge(Float)
    /// Large drift (`|drift| >= 0.80s`); perform a direct seek to the projected target position.
    case seek(Double)
}

/// Outcome of validating an incoming `AuthoritativePlaybackState` against the last applied revision.
public enum PlaybackRevisionValidation: Sendable, Equatable, Hashable {
    case accept
    case rejectedOutOfOrder(incomingSequence: Int64, currentSequence: Int64)
    case rejectedDuplicateOrStale(sequence: Int64, incomingTimestampMs: Int64, currentTimestampMs: Int64)

    public var isAccepted: Bool {
        if case .accept = self { return true }
        return false
    }
}

/// Pure, deterministic synchronization math helpers for `PlaybackSyncEngine`.
public enum PlaybackSyncMath {
    /// Below 150ms drift, no playback correction is applied.
    public static let deadbandSeconds: Double = 0.15
    /// At or above 800ms drift, hard seek to the projected position.
    public static let seekThresholdSeconds: Double = 0.80
    /// Maximum rate delta applied during smooth rate nudging.
    public static let maxRateNudgeDelta: Double = 0.06
    /// Minimum allowed playback rate after nudging.
    public static let minPlaybackRate: Double = 0.5
    /// Maximum allowed playback rate after nudging.
    public static let maxPlaybackRate: Double = 2.0

    /// Projects the expected track position in seconds for `state` at `estimatedServerTimeMs`.
    /// - Parameters:
    ///   - state: Authoritative playback state anchored to server time.
    ///   - estimatedServerTimeMs: Estimated current server epoch time in milliseconds.
    ///   - scheduledStartServerMs: Optional future server timestamp at which playback is scheduled to begin.
    /// - Returns: Clamped expected position in seconds.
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

    /// Computes signed drift in seconds (`expected - actual`).
    /// Positive drift means local playback is behind the authoritative clock; negative means ahead.
    public static func driftSeconds(
        expectedPositionSeconds: Double,
        actualPositionSeconds: Double
    ) -> Double {
        expectedPositionSeconds - actualPositionSeconds
    }

    /// Evaluates the drift correction action for the given expected and actual positions.
    /// - `|drift| < 0.15s` -> `.none`
    /// - `0.15s <= |drift| < 0.80s` -> `.rateNudge(Float)`
    /// - `|drift| >= 0.80s` -> `.seek(Double)`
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

    /// Validates whether an incoming `AuthoritativePlaybackState` should be applied over `current`.
    /// Rejects out-of-order (lower sequence) and duplicate/stale revisions.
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

// MARK: - Sync Status

/// High-level synchronization status exposed by `PlaybackSyncEngine`.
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

// MARK: - PlaybackSyncEngine

/// Actor coordinating synchronized playback against an `AuthoritativePlaybackState` stream,
/// `ServerClockSync`, and a host-app `SocialPlaybackBridge`.
public actor PlaybackSyncEngine {
    private var playbackBridge: (any SocialPlaybackBridge)?
    private let clockSync: ServerClockSync
    private let diagnostics: SocialDiagnostics

    /// Duration after any programmatic playback command during which local observer callbacks
    /// are suppressed to prevent echo loops back to Firebase.
    public let echoSuppressionWindowSeconds: TimeInterval

    /// Interval between periodic drift evaluations while actively playing.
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

    /// Updates the host playback bridge if initialized lazily.
    public func updatePlaybackBridge(_ bridge: (any SocialPlaybackBridge)?) {
        self.playbackBridge = bridge
    }

    // MARK: - Lifecycle

    /// Begins synchronizing local playback for `sessionId`.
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

    /// Stops all synchronization timers, scheduled starts, and local event observation.
    public func stop() {
        stopInternal()
        updateStatus(.idle)
    }

    /// Current sync status snapshot.
    public func currentStatus() -> PlaybackSyncStatus {
        status
    }

    /// Last accepted authoritative playback state.
    public func latestAuthoritativeState() -> AuthoritativePlaybackState? {
        currentAuthoritativeState
    }

    /// Set of track IDs reported unavailable during the active session.
    public func unavailableTracks() -> Set<String> {
        unavailableTrackIds
    }

    /// Returns true if local playback observer events are currently within the echo-suppression window.
    public func isSuppressingLocalEcho() -> Bool {
        DispatchTime.now().uptimeNanoseconds < echoSuppressionUntilNanos
    }

    /// Configures a callback invoked whenever a track fails to load or is reported unavailable.
    public func setOnUnavailableTrack(_ handler: (@Sendable (String, String?) -> Void)?) {
        self.onUnavailableTrack = handler
    }

    /// Configures a callback invoked for genuine user-initiated local playback events
    /// (never fired during programmatic sync commands inside the echo-suppression window).
    public func setOnLocalPlaybackIntent(_ handler: (@Sendable (SocialPlaybackEvent) -> Void)?) {
        self.onLocalPlaybackIntent = handler
    }

    /// Stream emitting the current sync status and all subsequent transitions.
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

    // MARK: - Authority Coordination

    /// Yields local playback authority to an external coordinator (such as Apple SharePlay).
    /// Incoming authoritative states are still recorded so resuming later reconciles cleanly.
    public func yieldAuthority(reason: String) {
        externalAuthorityReason = reason
        scheduledStartTask?.cancel()
        scheduledStartTask = nil
        updateStatus(.yieldedToExternalAuthority(reason: reason))
        SocialLogger.sync.info("PlaybackSyncEngine yielded authority: \(reason, privacy: .public)")
    }

    /// Reclaims local playback authority and immediately reconciles against the latest state.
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

    // MARK: - Authoritative State Application

    /// Validates and applies an incoming authoritative playback state transition.
    /// Returns the revision validation result so callers and tests can inspect acceptance/rejection.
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

    // MARK: - Buffering, Reconnection, Host Lifecycle

    /// Updates local buffering status. Drift corrections pause while buffering and reconcile on exit.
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

    /// Reconciles playback after a network disconnection/reconnection event.
    public func handleReconnection(latestState: AuthoritativePlaybackState?) async {
        guard let sessionId = activeSessionId else { return }
        isBuffering = false
        updateStatus(.reconnecting(sessionId: sessionId))

        guard let latestState else { return }
        await applyAuthoritativeState(latestState, scheduledStartServerMs: nil, force: true)
    }

    /// Handles host disconnection by updating sync status and optionally pausing playback.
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

    /// Handles host migration to a new host and reconciles with the latest playback state.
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

    /// Records that a track is unavailable on this device/region and notifies observers.
    public func reportUnavailableTrack(trackId: String, reason: String? = nil) {
        unavailableTrackIds.insert(trackId)
        if let sessionId = activeSessionId {
            updateStatus(.trackUnavailable(sessionId: sessionId, trackId: trackId, reason: reason))
        }
        onUnavailableTrack?(trackId, reason)
        SocialLogger.sync.warning("Track unavailable during sync: \(trackId, privacy: .public)")
    }

    /// Performs an immediate drift check against the local playback bridge.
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

    // MARK: - Private Helpers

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

        // Handle scheduled future start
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

        // Same track: apply play/pause, rate, and position reconciliation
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
