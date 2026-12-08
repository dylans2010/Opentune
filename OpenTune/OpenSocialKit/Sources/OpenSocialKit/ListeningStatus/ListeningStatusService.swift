import Foundation
@preconcurrency import FirebaseDatabase

public enum ListeningStatusVisibility: String, Codable, Sendable, Hashable, CaseIterable {
    case everyone
    case friendsOnly
    case nobody
    case invisible

    public var permitsBroadcast: Bool {
        switch self {
        case .everyone, .friendsOnly:
            return true
        case .nobody, .invisible:
            return false
        }
    }

    public init(visibilityScope: VisibilityScope) {
        switch visibilityScope {
        case .everyone:
            self = .everyone
        case .friendsOnly:
            self = .friendsOnly
        case .nobody:
            self = .nobody
        }
    }
}

private struct MeaningfulListeningSignature: Equatable, Sendable {
    var trackId: String?
    var isPlaying: Bool
    var activeSessionId: String?
}

public actor ListeningStatusService {
    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let clockSync: ServerClockSync
    private let diagnostics: SocialDiagnostics

    private var isOptedIn: Bool = false
    private var isIncognitoEnabled: Bool = false
    private var visibility: ListeningStatusVisibility = .friendsOnly
    private var temporarySharingExpiresAt: Date?
    private var expirationTask: Task<Void, Never>?

    private var lastPublishedSignature: MeaningfulListeningSignature?
    private var lastPublishedSnapshot: ListeningStatusSnapshot?
    private var currentActiveSessionId: String?

    private var playbackObserverTask: Task<Void, Never>?
    private var friendStatuses: [String: ListeningStatusSnapshot] = [:]
    private var friendStatusContinuations: [UUID: AsyncStream<[String: ListeningStatusSnapshot]>.Continuation] = [:]

    public static let defaultFriendsScope = "foreground:listeningStatus"

    public init(
        bootstrap: FirebaseBootstrap,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        clockSync: ServerClockSync,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.clockSync = clockSync
        self.diagnostics = diagnostics
    }

    public func configure(
        isOptedIn: Bool,
        visibility: ListeningStatusVisibility,
        isIncognitoEnabled: Bool = false
    ) async {
        self.isOptedIn = isOptedIn
        self.visibility = visibility
        self.isIncognitoEnabled = isIncognitoEnabled

        if !canBroadcastNow() {
            await clearPublishedStatus()
        }
    }

    public func setIncognitoEnabled(_ enabled: Bool) async {
        isIncognitoEnabled = enabled
        if enabled {
            await clearPublishedStatus()
        }
    }

    public func setVisibility(_ newVisibility: ListeningStatusVisibility) async {
        visibility = newVisibility
        if !newVisibility.permitsBroadcast {
            await clearPublishedStatus()
        }
    }

    public func enableTemporarySharing(
        duration: TimeInterval,
        visibility: ListeningStatusVisibility = .friendsOnly
    ) async {
        guard duration > 0 else {
            await disableTemporarySharing()
            return
        }
        self.isOptedIn = true
        self.visibility = visibility
        let expiry = Date().addingTimeInterval(duration)
        self.temporarySharingExpiresAt = expiry

        expirationTask?.cancel()
        expirationTask = Task { [weak self] in
            let sleepNanos = UInt64(max(0.1, duration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: sleepNanos)
            guard !Task.isCancelled, let self else { return }
            await self.handleTemporarySharingExpired()
        }
    }

    public func disableTemporarySharing() async {
        expirationTask?.cancel()
        expirationTask = nil
        temporarySharingExpiresAt = nil
        isOptedIn = false
        await clearPublishedStatus()
    }

    public func canBroadcastNow() -> Bool {
        guard isOptedIn, !isIncognitoEnabled, visibility.permitsBroadcast else {
            return false
        }
        if let expiresAt = temporarySharingExpiresAt, Date() >= expiresAt {
            return false
        }
        return true
    }

    public func currentPublishedStatus() -> ListeningStatusSnapshot? {
        lastPublishedSnapshot
    }

    public func attachToPlaybackBridge(_ bridge: any SocialPlaybackBridge) {
        playbackObserverTask?.cancel()
        let stream = bridge.playbackEvents()
        playbackObserverTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                await self.handlePlaybackEvent(event)
            }
        }
    }

    public func detachPlaybackBridge() {
        playbackObserverTask?.cancel()
        playbackObserverTask = nil
    }

    public func handlePlaybackEvent(_ event: SocialPlaybackEvent) async {
        await publishIfMeaningful(
            track: event.currentTrack,
            isPlaying: event.isPlaying,
            positionSeconds: event.positionSeconds,
            activeSessionId: currentActiveSessionId
        )
    }

    public func updateActiveSession(
        sessionId: String?,
        track: SocialTrackRef? = nil,
        isPlaying: Bool? = nil,
        positionSeconds: Double? = nil
    ) async {
        currentActiveSessionId = sessionId
        let resolvedTrack = track ?? lastPublishedSnapshot?.track
        let resolvedIsPlaying = isPlaying ?? lastPublishedSnapshot?.isPlaying ?? false
        let resolvedPosition = positionSeconds ?? lastPublishedSnapshot?.positionSeconds ?? 0
        await publishIfMeaningful(
            track: resolvedTrack,
            isPlaying: resolvedIsPlaying,
            positionSeconds: resolvedPosition,
            activeSessionId: sessionId
        )
    }

    public func clearPublishedStatus() async {
        lastPublishedSignature = nil
        lastPublishedSnapshot = nil

        guard let user = await currentUser(),
              let database = await currentDatabase() else {
            return
        }

        let ref = database.reference(withPath: "listeningStatus/\(user.uid)")
        _ = try? await ref.cancelDisconnectOperations()
        _ = try? await ref.removeValue()
        await diagnostics.recordRTDBWrite()
    }

    public func observeFriendsListeningStatus(
        friendUserIds: [String],
        scope: String = ListeningStatusService.defaultFriendsScope
    ) async {
        await listenerRegistry.removeScope(scope)

        let uniqueIds = Array(Set(friendUserIds)).sorted()
        let allowedSet = Set(uniqueIds)
        friendStatuses = friendStatuses.filter { allowedSet.contains($0.key) }

        guard !uniqueIds.isEmpty, let database = await currentDatabase() else {
            broadcastFriendStatuses()
            return
        }

        for friendId in uniqueIds {
            let ref = database.reference(withPath: "listeningStatus/\(friendId)")
            let handle = ref.observe(.value) { [weak self] snapshot in
                let decoded = RTDBCodec.decode(ListeningStatusSnapshot.self, from: snapshot)
                Task { [weak self] in
                    await self?.handleFriendStatusUpdate(userId: friendId, snapshot: decoded)
                }
            }
            await listenerRegistry.registerDatabaseObserver(scope: scope, reference: ref, handle: handle)
        }
    }

    public func stopObservingFriends(scope: String = ListeningStatusService.defaultFriendsScope) async {
        await listenerRegistry.removeScope(scope)
        friendStatuses.removeAll()
        broadcastFriendStatuses()
    }

    public func fetchListeningStatus(for userId: String) async throws -> ListeningStatusSnapshot? {
        let database = try await MainActor.run { try bootstrap.database() }
        let snapshot = try await database.reference(withPath: "listeningStatus/\(userId)").getData()
        await diagnostics.recordRTDBRead()
        return RTDBCodec.decode(ListeningStatusSnapshot.self, from: snapshot)
    }

    public func currentFriendStatuses() -> [String: ListeningStatusSnapshot] {
        friendStatuses
    }

    public func friendStatusStream() -> AsyncStream<[String: ListeningStatusSnapshot]> {
        let id = UUID()
        let current = friendStatuses
        return AsyncStream { continuation in
            continuation.yield(current)
            self.friendStatusContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeFriendStatusContinuation(id: id)
                }
            }
        }
    }

    private func publishIfMeaningful(
        track: SocialTrackRef?,
        isPlaying: Bool,
        positionSeconds: Double,
        activeSessionId: String?
    ) async {
        guard canBroadcastNow() else {
            if lastPublishedSnapshot != nil {
                await clearPublishedStatus()
            }
            return
        }

        let signature = MeaningfulListeningSignature(
            trackId: track?.id,
            isPlaying: isPlaying,
            activeSessionId: activeSessionId
        )

        guard signature != lastPublishedSignature else {
            return
        }

        if track == nil && activeSessionId == nil {
            await clearPublishedStatus()
            return
        }

        guard let user = await currentUser(),
              let database = await currentDatabase() else {
            return
        }

        let nowMs = await clockSync.estimatedServerTimeMs()
        let snapshot = ListeningStatusSnapshot(
            track: track,
            isPlaying: isPlaying,
            positionSeconds: max(0, positionSeconds),
            updatedAtMs: nowMs,
            activeSessionId: activeSessionId
        )

        do {
            let ref = database.reference(withPath: "listeningStatus/\(user.uid)")
            let encoded = try RTDBCodec.encode(snapshot)
            _ = try await ref.setValue(encoded)
            _ = try? await ref.onDisconnectRemoveValue()
            await diagnostics.recordRTDBWrite()
            lastPublishedSignature = signature
            lastPublishedSnapshot = snapshot
        } catch {
            SocialLogger.rtdb.warning("Failed publishing listening status: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleTemporarySharingExpired() async {
        temporarySharingExpiresAt = nil
        isOptedIn = false
        expirationTask = nil
        await clearPublishedStatus()
        SocialLogger.rtdb.info("Temporary listening status sharing expired and cleared.")
    }

    private func handleFriendStatusUpdate(userId: String, snapshot: ListeningStatusSnapshot?) async {
        await diagnostics.recordRTDBRead()
        if let snapshot {
            friendStatuses[userId] = snapshot
        } else {
            friendStatuses.removeValue(forKey: userId)
        }
        broadcastFriendStatuses()
    }

    private func broadcastFriendStatuses() {
        let current = friendStatuses
        for continuation in friendStatusContinuations.values {
            continuation.yield(current)
        }
    }

    private func removeFriendStatusContinuation(id: UUID) {
        friendStatusContinuations.removeValue(forKey: id)
    }

    private func currentUser() async -> SocialAuthUser? {
        await MainActor.run { authService.currentUser }
    }

    private func currentDatabase() async -> Database? {
        await MainActor.run { try? bootstrap.database() }
    }
}
