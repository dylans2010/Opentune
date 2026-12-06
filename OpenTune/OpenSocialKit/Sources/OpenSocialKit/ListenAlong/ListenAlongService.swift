import Foundation
@preconcurrency import FirebaseDatabase

// MARK: - Listen Along Models

/// Mode requested when joining a friend's live listening session via Listen Along.
public enum ListenAlongMode: String, Codable, Sendable, Hashable {
    /// Read-only synchronized listening (`.listener` role).
    case readOnlyListener
    /// Collaborative mode allowing queue contributions (`.contributor` role).
    case collaborative

    public var sessionRole: SessionRole {
        switch self {
        case .readOnlyListener:
            return .listener
        case .collaborative:
            return .contributor
        }
    }
}

/// Lifecycle status of a host-gated Listen Along request.
public enum ListenAlongRequestStatus: String, Codable, Sendable, Hashable {
    case pending
    case approved
    case declined
    case cancelled
    case expired
}

/// Persisted/RTDB request sent to a host when host approval is required to listen along.
public struct ListenAlongRequest: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var requesterUserId: String
    public var requesterDisplayName: String
    public var hostUserId: String
    public var sessionId: String?
    public var requestedMode: ListenAlongMode
    public var status: ListenAlongRequestStatus
    public var createdAtMs: Int64
    public var resolvedAtMs: Int64?

    public init(
        id: String = UUID().uuidString,
        requesterUserId: String,
        requesterDisplayName: String,
        hostUserId: String,
        sessionId: String? = nil,
        requestedMode: ListenAlongMode = .readOnlyListener,
        status: ListenAlongRequestStatus = .pending,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        resolvedAtMs: Int64? = nil
    ) {
        self.id = id
        self.requesterUserId = requesterUserId
        self.requesterDisplayName = requesterDisplayName
        self.hostUserId = hostUserId
        self.sessionId = sessionId
        self.requestedMode = requestedMode
        self.status = status
        self.createdAtMs = createdAtMs
        self.resolvedAtMs = resolvedAtMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.requesterUserId = try c.decode(String.self, forKey: .requesterUserId)
        self.requesterDisplayName = try c.decodeIfPresent(String.self, forKey: .requesterDisplayName) ?? ""
        self.hostUserId = try c.decode(String.self, forKey: .hostUserId)
        self.sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
        self.requestedMode = try c.decodeIfPresent(ListenAlongMode.self, forKey: .requestedMode) ?? .readOnlyListener
        self.status = try c.decodeIfPresent(ListenAlongRequestStatus.self, forKey: .status) ?? .pending
        self.createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0
        self.resolvedAtMs = try c.decodeIfPresent(Int64.self, forKey: .resolvedAtMs)
    }
}

/// High-level state of `ListenAlongService`.
public enum ListenAlongState: Sendable, Equatable {
    case idle
    case awaitingApproval(requestId: String, hostUserId: String)
    case listening(sessionId: String, hostUserId: String, mode: ListenAlongMode)
    case trackUnavailable(sessionId: String, trackId: String, reason: String?)
    case hostEndedSession(sessionId: String, hostUserId: String)
    case declined(hostUserId: String)
    case failed(String)
}

// MARK: - ListenAlongService

/// Friend-to-friend Listen Along service built directly on top of `SharedPlaylistService`
/// and its `PlaybackSyncEngine` (no duplicate playback sync engine).
public actor ListenAlongService {
    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let clockSync: ServerClockSync
    private let sharedPlaylistService: SharedPlaylistService
    private let listeningStatusService: ListeningStatusService
    private let diagnostics: SocialDiagnostics

    private var state: ListenAlongState = .idle
    private var activeHostUserId: String?
    private var activeSessionId: String?
    private var activeMode: ListenAlongMode = .readOnlyListener
    private var pendingOutgoingRequest: ListenAlongRequest?
    private var incomingRequests: [String: ListenAlongRequest] = [:]

    private var sessionMonitorTask: Task<Void, Never>?
    private var syncStatusMonitorTask: Task<Void, Never>?

    private var stateContinuations: [UUID: AsyncStream<ListenAlongState>.Continuation] = [:]
    private var incomingRequestContinuations: [UUID: AsyncStream<[ListenAlongRequest]>.Continuation] = [:]

    private static let outgoingRequestScope = "listenAlong:outgoingRequest"
    private static let incomingRequestsScope = "listenAlong:incomingRequests"

    public init(
        bootstrap: FirebaseBootstrap,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        clockSync: ServerClockSync,
        sharedPlaylistService: SharedPlaylistService,
        listeningStatusService: ListeningStatusService,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.clockSync = clockSync
        self.sharedPlaylistService = sharedPlaylistService
        self.listeningStatusService = listeningStatusService
        self.diagnostics = diagnostics
    }

    // MARK: - Observation

    public func currentState() -> ListenAlongState {
        state
    }

    public func stateStream() -> AsyncStream<ListenAlongState> {
        let id = UUID()
        let current = state
        return AsyncStream { continuation in
            continuation.yield(current)
            self.stateContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeStateContinuation(id: id)
                }
            }
        }
    }

    public func incomingRequestsStream() -> AsyncStream<[ListenAlongRequest]> {
        let id = UUID()
        let current = sortedIncomingRequests()
        return AsyncStream { continuation in
            continuation.yield(current)
            self.incomingRequestContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeIncomingRequestContinuation(id: id)
                }
            }
        }
    }

    // MARK: - Listener Flow

    /// Initiates Listen Along with a friend using their `ListeningStatusSnapshot` or profile user ID.
    /// Joins immediately if an active session exists and does not require approval, or opens a
    /// host-approval request in RTDB when approval is required or no session exists yet.
    @discardableResult
    public func requestListenAlong(
        hostUserId: String,
        statusSnapshot: ListeningStatusSnapshot? = nil,
        mode: ListenAlongMode = .readOnlyListener,
        requireApproval: Bool = false
    ) async throws -> ListenAlongState {
        let user = try await requireUser(allowAnonymous: false)
        guard hostUserId != user.uid else {
            throw SocialError.invalidPayload("Cannot listen along with yourself.")
        }

        // Cleanly leave any prior session or pending request before starting a new one.
        if activeSessionId != nil || pendingOutgoingRequest != nil {
            await leave()
        }

        let resolvedStatus: ListeningStatusSnapshot?
        if let statusSnapshot {
            resolvedStatus = statusSnapshot
        } else {
            resolvedStatus = try? await listeningStatusService.fetchListeningStatus(for: hostUserId)
        }

        let sessionId = resolvedStatus?.activeSessionId

        if let sessionId, !requireApproval {
            let needsApproval = await sessionRequiresHostApproval(sessionId: sessionId)
            if !needsApproval {
                return try await joinHostSession(hostUserId: hostUserId, sessionId: sessionId, mode: mode)
            }
        }

        // Host approval gate path
        let database = try await requireDatabase()
        let nowMs = await clockSync.estimatedServerTimeMs()
        let request = ListenAlongRequest(
            requesterUserId: user.uid,
            requesterDisplayName: user.displayName ?? "Friend",
            hostUserId: hostUserId,
            sessionId: sessionId,
            requestedMode: mode,
            status: .pending,
            createdAtMs: nowMs
        )

        let requestRef = database.reference(withPath: "listenAlongRequests/\(hostUserId)/\(request.id)")
        _ = try await requestRef.setValue(RTDBCodec.encode(request))
        _ = try? await requestRef.onDisconnectRemoveValue()
        await diagnostics.recordRTDBWrite()

        pendingOutgoingRequest = request
        activeHostUserId = hostUserId
        activeMode = mode
        updateState(.awaitingApproval(requestId: request.id, hostUserId: hostUserId))

        await observeOutgoingRequest(request: request, database: database)
        return state
    }

    /// Cleanly switches from the current Listen Along session to another friend's active session.
    @discardableResult
    public func switchSession(
        toHostUserId hostUserId: String,
        sessionId: String,
        mode: ListenAlongMode = .readOnlyListener
    ) async throws -> ListenAlongState {
        await leave()
        return try await joinHostSession(hostUserId: hostUserId, sessionId: sessionId, mode: mode)
    }

    /// Leaves the active Listen Along session or cancels a pending approval request.
    public func leave() async {
        sessionMonitorTask?.cancel()
        sessionMonitorTask = nil
        syncStatusMonitorTask?.cancel()
        syncStatusMonitorTask = nil
        await listenerRegistry.removeScope(Self.outgoingRequestScope)

        if let pending = pendingOutgoingRequest,
           let database = try? await requireDatabase() {
            let ref = database.reference(withPath: "listenAlongRequests/\(pending.hostUserId)/\(pending.id)")
            _ = try? await ref.child("status").setValue(ListenAlongRequestStatus.cancelled.rawValue)
            _ = try? await ref.cancelDisconnectOperations()
            await diagnostics.recordRTDBWrite()
        }
        pendingOutgoingRequest = nil

        if activeSessionId != nil {
            try? await sharedPlaylistService.leaveSession()
        }
        activeSessionId = nil
        activeHostUserId = nil
        updateState(.idle)
    }

    // MARK: - Host Approval Gate

    /// Begins observing incoming Listen Along requests addressed to the signed-in host.
    public func startObservingIncomingRequests() async throws {
        let user = try await requireUser(allowAnonymous: false)
        let database = try await requireDatabase()

        await listenerRegistry.removeScope(Self.incomingRequestsScope)
        let ref = database.reference(withPath: "listenAlongRequests/\(user.uid)")
        let handle = ref.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decodeMap(ListenAlongRequest.self, from: snapshot)
            Task { [weak self] in
                await self?.handleIncomingRequestsSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(
            scope: Self.incomingRequestsScope,
            reference: ref,
            handle: handle
        )
    }

    /// Stops observing incoming Listen Along requests.
    public func stopObservingIncomingRequests() async {
        await listenerRegistry.removeScope(Self.incomingRequestsScope)
        incomingRequests.removeAll()
        broadcastIncomingRequests()
    }

    /// Approves an incoming Listen Along request and attaches the host's active Shared Playlists session ID.
    /// If the host does not yet have a Shared Playlists session running, one is created automatically.
    @discardableResult
    public func approveRequest(
        requestId: String,
        existingSessionId: String? = nil,
        defaultSessionName: String = "Listen Along"
    ) async throws -> String {
        let user = try await requireUser(allowAnonymous: false)
        let database = try await requireDatabase()

        let resolvedSessionId: String
        if let existingSessionId, !existingSessionId.isEmpty {
            resolvedSessionId = existingSessionId
        } else if let liveId = await sharedPlaylistService.currentState().session?.id {
            resolvedSessionId = liveId
        } else {
            let currentStatus = await listeningStatusService.currentPublishedStatus()
            let created = try await sharedPlaylistService.createSession(
                options: SharedPlaylistSessionOptions(
                    name: defaultSessionName,
                    visibility: .friendsOnly,
                    playbackMode: .hostControlled,
                    syncMode: .individualDevices
                ),
                initialTrack: currentStatus?.track
            )
            resolvedSessionId = created.id
            await listeningStatusService.updateActiveSession(sessionId: created.id, track: currentStatus?.track)
        }

        let nowMs = await clockSync.estimatedServerTimeMs()
        let reqRef = database.reference(withPath: "listenAlongRequests/\(user.uid)/\(requestId)")
        _ = try await reqRef.updateChildValues([
            "status": ListenAlongRequestStatus.approved.rawValue,
            "sessionId": resolvedSessionId,
            "resolvedAtMs": nowMs,
        ])
        await diagnostics.recordRTDBWrite()
        return resolvedSessionId
    }

    /// Declines an incoming Listen Along request.
    public func declineRequest(requestId: String) async throws {
        let user = try await requireUser(allowAnonymous: false)
        let database = try await requireDatabase()
        let nowMs = await clockSync.estimatedServerTimeMs()

        let reqRef = database.reference(withPath: "listenAlongRequests/\(user.uid)/\(requestId)")
        _ = try await reqRef.updateChildValues([
            "status": ListenAlongRequestStatus.declined.rawValue,
            "resolvedAtMs": nowMs,
        ])
        await diagnostics.recordRTDBWrite()
    }

    // MARK: - Private Helpers

    private func joinHostSession(
        hostUserId: String,
        sessionId: String,
        mode: ListenAlongMode
    ) async throws -> ListenAlongState {
        _ = try await sharedPlaylistService.joinSession(
            sessionId: sessionId,
            role: mode.sessionRole
        )
        activeSessionId = sessionId
        activeHostUserId = hostUserId
        activeMode = mode
        pendingOutgoingRequest = nil

        updateState(.listening(sessionId: sessionId, hostUserId: hostUserId, mode: mode))
        startMonitoringActiveSession(sessionId: sessionId, hostUserId: hostUserId)
        startMonitoringSyncEngine(sessionId: sessionId, hostUserId: hostUserId, mode: mode)
        return state
    }

    private func observeOutgoingRequest(request: ListenAlongRequest, database: Database) async {
        await listenerRegistry.removeScope(Self.outgoingRequestScope)
        let ref = database.reference(withPath: "listenAlongRequests/\(request.hostUserId)/\(request.id)")
        let handle = ref.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decode(ListenAlongRequest.self, from: snapshot)
            Task { [weak self] in
                await self?.handleOutgoingRequestUpdate(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(
            scope: Self.outgoingRequestScope,
            reference: ref,
            handle: handle
        )
    }

    private func handleOutgoingRequestUpdate(_ updated: ListenAlongRequest?) async {
        await diagnostics.recordRTDBRead()
        guard let updated, updated.id == pendingOutgoingRequest?.id else { return }

        switch updated.status {
        case .pending:
            break
        case .approved:
            await listenerRegistry.removeScope(Self.outgoingRequestScope)
            guard let sessionId = updated.sessionId, !sessionId.isEmpty else {
                pendingOutgoingRequest = nil
                updateState(.failed("Host approved the request without an active session."))
                return
            }
            do {
                _ = try await joinHostSession(
                    hostUserId: updated.hostUserId,
                    sessionId: sessionId,
                    mode: updated.requestedMode
                )
            } catch {
                pendingOutgoingRequest = nil
                updateState(.failed(error.localizedDescription))
            }
        case .declined:
            await listenerRegistry.removeScope(Self.outgoingRequestScope)
            pendingOutgoingRequest = nil
            updateState(.declined(hostUserId: updated.hostUserId))
        case .cancelled, .expired:
            await listenerRegistry.removeScope(Self.outgoingRequestScope)
            pendingOutgoingRequest = nil
            updateState(.idle)
        }
    }

    private func startMonitoringActiveSession(sessionId: String, hostUserId: String) {
        sessionMonitorTask?.cancel()
        sessionMonitorTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.sharedPlaylistService.stateStream()
            for await liveState in stream {
                guard !Task.isCancelled else { break }
                await self.handleSessionLiveUpdate(liveState, expectedSessionId: sessionId, hostUserId: hostUserId)
            }
        }
    }

    private func handleSessionLiveUpdate(
        _ liveState: SharedPlaylistLiveState,
        expectedSessionId: String,
        hostUserId: String
    ) async {
        guard activeSessionId == expectedSessionId else { return }
        if let meta = liveState.metadata, !meta.isActive {
            try? await sharedPlaylistService.leaveSession()
            activeSessionId = nil
            updateState(.hostEndedSession(sessionId: expectedSessionId, hostUserId: hostUserId))
            sessionMonitorTask?.cancel()
            sessionMonitorTask = nil
            syncStatusMonitorTask?.cancel()
            syncStatusMonitorTask = nil
        }
    }

    private func startMonitoringSyncEngine(
        sessionId: String,
        hostUserId: String,
        mode: ListenAlongMode
    ) {
        syncStatusMonitorTask?.cancel()
        syncStatusMonitorTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.sharedPlaylistService.playbackSyncEngine.statusStream()
            for await syncStatus in stream {
                guard !Task.isCancelled else { break }
                await self.handleSyncStatusUpdate(
                    syncStatus,
                    sessionId: sessionId,
                    hostUserId: hostUserId,
                    mode: mode
                )
            }
        }
    }

    private func handleSyncStatusUpdate(
        _ syncStatus: PlaybackSyncStatus,
        sessionId: String,
        hostUserId: String,
        mode: ListenAlongMode
    ) {
        guard activeSessionId == sessionId else { return }
        switch syncStatus {
        case .trackUnavailable(let unavailableSessionId, let trackId, let reason)
            where unavailableSessionId == sessionId:
            updateState(.trackUnavailable(sessionId: sessionId, trackId: trackId, reason: reason))
        case .inSync(let syncedSessionId, _) where syncedSessionId == sessionId:
            if case .trackUnavailable = state {
                updateState(.listening(sessionId: sessionId, hostUserId: hostUserId, mode: mode))
            }
        default:
            break
        }
    }

    private func sessionRequiresHostApproval(sessionId: String) async -> Bool {
        guard let database = try? await requireDatabase() else { return false }
        guard let snap = try? await database.reference(withPath: "sessions/\(sessionId)/metadata/requireHostApproval").getData() else {
            return false
        }
        await diagnostics.recordRTDBRead()
        return (snap.value as? Bool) ?? false
    }

    private func handleIncomingRequestsSnapshot(_ map: [String: ListenAlongRequest]) async {
        await diagnostics.recordRTDBRead()
        incomingRequests = map.filter { $0.value.status == .pending }
        broadcastIncomingRequests()
    }

    private func sortedIncomingRequests() -> [ListenAlongRequest] {
        incomingRequests.values.sorted { $0.createdAtMs < $1.createdAtMs }
    }

    private func updateState(_ newState: ListenAlongState) {
        guard state != newState else { return }
        state = newState
        for continuation in stateContinuations.values {
            continuation.yield(newState)
        }
    }

    private func broadcastIncomingRequests() {
        let sorted = sortedIncomingRequests()
        for continuation in incomingRequestContinuations.values {
            continuation.yield(sorted)
        }
    }

    private func removeStateContinuation(id: UUID) {
        stateContinuations.removeValue(forKey: id)
    }

    private func removeIncomingRequestContinuation(id: UUID) {
        incomingRequestContinuations.removeValue(forKey: id)
    }

    private func requireUser(allowAnonymous: Bool) async throws -> SocialAuthUser {
        try await MainActor.run {
            try authService.requireAuthenticatedUser(allowAnonymous: allowAnonymous)
        }
    }

    private func requireDatabase() async throws -> Database {
        try await MainActor.run {
            try bootstrap.database()
        }
    }
}
