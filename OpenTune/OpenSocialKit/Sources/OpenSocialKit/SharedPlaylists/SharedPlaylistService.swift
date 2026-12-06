import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

// MARK: - Shared Playlists Types

/// Visibility setting for a live Shared Playlists session.
public enum SharedPlaylistVisibility: String, Codable, Sendable, Hashable, CaseIterable {
    case inviteOnly
    case friendsOnly
    case linkOnly
}

/// Playback synchronization mode for a Shared Playlists session.
public enum SharedPlaylistSyncMode: String, Codable, Sendable, Hashable, CaseIterable {
    /// Every participant plays audio in sync on their own device via `PlaybackSyncEngine`.
    case individualDevices
    /// The host outputs audio on a shared speaker while participants control the queue, votes, and reactions.
    case sharedSpeaker
}

/// Explicit playback authority owner to avoid competing controllers (e.g., SharePlay vs Shared Playlists).
public enum SharedPlaylistPlaybackAuthority: String, Codable, Sendable, Hashable {
    case sharedPlaylist
    case sharePlay
    case external
}

/// Configuration options for creating a new Shared Playlists session.
public struct SharedPlaylistSessionOptions: Sendable, Hashable {
    public var name: String
    public var visibility: SharedPlaylistVisibility
    public var playbackMode: SessionPlaybackMode
    public var syncMode: SharedPlaylistSyncMode
    /// Fraction of connected participants required to trigger an automatic skip (default: 50%).
    public var skipVoteThresholdRatio: Double
    public var requireHostApproval: Bool
    public var expiresInSeconds: TimeInterval

    public init(
        name: String,
        visibility: SharedPlaylistVisibility = .friendsOnly,
        playbackMode: SessionPlaybackMode = .collaborative,
        syncMode: SharedPlaylistSyncMode = .individualDevices,
        skipVoteThresholdRatio: Double = 0.5,
        requireHostApproval: Bool = false,
        expiresInSeconds: TimeInterval = 6 * 3600
    ) {
        self.name = name
        self.visibility = visibility
        self.playbackMode = playbackMode
        self.syncMode = syncMode
        self.skipVoteThresholdRatio = min(1.0, max(0.1, skipVoteThresholdRatio))
        self.requireHostApproval = requireHostApproval
        self.expiresInSeconds = max(300, expiresInSeconds)
    }
}

/// Metadata stored at `sessions/{sessionID}/metadata`.
public struct SharedPlaylistMetadata: Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var hostUserId: String
    public var joinCode: String
    public var opaqueToken: String
    public var visibility: SharedPlaylistVisibility
    public var playbackMode: SessionPlaybackMode
    public var syncMode: SharedPlaylistSyncMode
    public var skipVoteThresholdRatio: Double
    public var requireHostApproval: Bool
    public var isActive: Bool
    public var createdAtMs: Int64
    public var expiresAtMs: Int64?

    public var shareURL: URL? {
        var components = URLComponents()
        components.scheme = "opentune"
        components.host = "shared-playlist"
        components.path = "/\(id)"
        components.queryItems = [
            URLQueryItem(name: "code", value: joinCode),
            URLQueryItem(name: "token", value: opaqueToken),
        ]
        return components.url
    }

    public init(
        id: String,
        title: String,
        hostUserId: String,
        joinCode: String,
        opaqueToken: String,
        visibility: SharedPlaylistVisibility = .friendsOnly,
        playbackMode: SessionPlaybackMode = .collaborative,
        syncMode: SharedPlaylistSyncMode = .individualDevices,
        skipVoteThresholdRatio: Double = 0.5,
        requireHostApproval: Bool = false,
        isActive: Bool = true,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        expiresAtMs: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.hostUserId = hostUserId
        self.joinCode = joinCode
        self.opaqueToken = opaqueToken
        self.visibility = visibility
        self.playbackMode = playbackMode
        self.syncMode = syncMode
        self.skipVoteThresholdRatio = skipVoteThresholdRatio
        self.requireHostApproval = requireHostApproval
        self.isActive = isActive
        self.createdAtMs = createdAtMs
        self.expiresAtMs = expiresAtMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.hostUserId = try c.decode(String.self, forKey: .hostUserId)
        self.joinCode = try c.decodeIfPresent(String.self, forKey: .joinCode) ?? ""
        self.opaqueToken = try c.decodeIfPresent(String.self, forKey: .opaqueToken) ?? ""
        self.visibility = try c.decodeIfPresent(SharedPlaylistVisibility.self, forKey: .visibility) ?? .friendsOnly
        self.playbackMode = try c.decodeIfPresent(SessionPlaybackMode.self, forKey: .playbackMode) ?? .collaborative
        self.syncMode = try c.decodeIfPresent(SharedPlaylistSyncMode.self, forKey: .syncMode) ?? .individualDevices
        self.skipVoteThresholdRatio = try c.decodeIfPresent(Double.self, forKey: .skipVoteThresholdRatio) ?? 0.5
        self.requireHostApproval = try c.decodeIfPresent(Bool.self, forKey: .requireHostApproval) ?? false
        self.isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        self.createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0
        self.expiresAtMs = try c.decodeIfPresent(Int64.self, forKey: .expiresAtMs)
    }
}

/// Live vote tally snapshot under `sessions/{sessionID}/votes`.
public struct SharedPlaylistVoteState: Codable, Sendable, Hashable {
    /// Entry ID -> (User ID -> vote value: +1 upvote, -1 downvote).
    public var trackVotes: [String: [String: Int]]
    /// User IDs who voted to skip the current track.
    public var skipVoters: [String: Bool]

    public init(
        trackVotes: [String: [String: Int]] = [:],
        skipVoters: [String: Bool] = [:]
    ) {
        self.trackVotes = trackVotes
        self.skipVoters = skipVoters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.trackVotes = try c.decodeIfPresent([String: [String: Int]].self, forKey: .trackVotes) ?? [:]
        self.skipVoters = try c.decodeIfPresent([String: Bool].self, forKey: .skipVoters) ?? [:]
    }

    public func score(for entryId: String) -> Int {
        (trackVotes[entryId] ?? [:]).values.reduce(0, +)
    }

    public var activeSkipVoterIds: [String] {
        skipVoters.compactMap { $0.value ? $0.key : nil }.sorted()
    }
}

/// Complete live state snapshot emitted by `SharedPlaylistService`.
public struct SharedPlaylistLiveState: Sendable, Hashable {
    public var session: SharedPlaylistSession?
    public var metadata: SharedPlaylistMetadata?
    public var votes: SharedPlaylistVoteState
    public var recentReactions: [SessionReaction]
    public var history: [SessionHistoryEntry]
    public var myRole: SessionRole?
    public var playbackAuthority: SharedPlaylistPlaybackAuthority
    public var isHostConnected: Bool

    public init(
        session: SharedPlaylistSession? = nil,
        metadata: SharedPlaylistMetadata? = nil,
        votes: SharedPlaylistVoteState = SharedPlaylistVoteState(),
        recentReactions: [SessionReaction] = [],
        history: [SessionHistoryEntry] = [],
        myRole: SessionRole? = nil,
        playbackAuthority: SharedPlaylistPlaybackAuthority = .sharedPlaylist,
        isHostConnected: Bool = true
    ) {
        self.session = session
        self.metadata = metadata
        self.votes = votes
        self.recentReactions = recentReactions
        self.history = history
        self.myRole = myRole
        self.playbackAuthority = playbackAuthority
        self.isHostConnected = isHostConnected
    }
}

// MARK: - SharedPlaylistService

/// Live Shared Playlists session service backed by Firebase Realtime Database and `PlaybackSyncEngine`.
public actor SharedPlaylistService {
    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let clockSync: ServerClockSync
    private let diagnostics: SocialDiagnostics
    private let syncEngine: PlaybackSyncEngine
    private var libraryBridge: (any SocialLibraryBridge)?
    private var recommendationBridge: (any SocialRecommendationBridge)?

    private var activeSessionId: String?
    private var currentUserId: String?
    private var metadata: SharedPlaylistMetadata?
    private var participantsById: [String: SessionParticipant] = [:]
    private var playbackState: AuthoritativePlaybackState = AuthoritativePlaybackState()
    private var queueById: [String: SharedQueueEntry] = [:]
    private var voteState: SharedPlaylistVoteState = SharedPlaylistVoteState()
    private var recentReactions: [SessionReaction] = []
    private var playedHistory: [SessionHistoryEntry] = []
    private var playbackAuthority: SharedPlaylistPlaybackAuthority = .sharedPlaylist
    private var lastKnownHostUserId: String?

    private var stateContinuations: [UUID: AsyncStream<SharedPlaylistLiveState>.Continuation] = [:]

    public init(
        bootstrap: FirebaseBootstrap,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        clockSync: ServerClockSync,
        syncEngine: PlaybackSyncEngine,
        libraryBridge: (any SocialLibraryBridge)? = nil,
        recommendationBridge: (any SocialRecommendationBridge)? = nil,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.clockSync = clockSync
        self.syncEngine = syncEngine
        self.libraryBridge = libraryBridge
        self.recommendationBridge = recommendationBridge
        self.diagnostics = diagnostics
    }

    /// Updates host bridges when they become available lazily.
    public func updateBridges(
        library: (any SocialLibraryBridge)?,
        recommendation: (any SocialRecommendationBridge)?
    ) {
        self.libraryBridge = library
        self.recommendationBridge = recommendation
    }

    // MARK: - Observation

    /// Current live snapshot of the active Shared Playlists session.
    public func currentState() -> SharedPlaylistLiveState {
        buildLiveState()
    }

    /// Async stream emitting the current state immediately and all subsequent live updates.
    public func stateStream() -> AsyncStream<SharedPlaylistLiveState> {
        let id = UUID()
        let snapshot = buildLiveState()
        return AsyncStream { continuation in
            continuation.yield(snapshot)
            self.stateContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeStateContinuation(id: id)
                }
            }
        }
    }

    /// Exposes the underlying `PlaybackSyncEngine` for callers such as `ListenAlongService`.
    public nonisolated var playbackSyncEngine: PlaybackSyncEngine {
        syncEngine
    }

    // MARK: - Session Lifecycle

    /// Creates a new Shared Playlists session, registers the current user as host,
    /// publishes a 6-character join code, and attaches real-time RTDB listeners.
    @discardableResult
    public func createSession(
        options: SharedPlaylistSessionOptions,
        initialTrack: SocialTrackRef? = nil,
        initialQueue: [SocialTrackRef] = []
    ) async throws -> SharedPlaylistSession {
        let user = try await requireUser(allowAnonymous: true)
        let database = try await requireDatabase()

        if activeSessionId != nil {
            try await leaveSession()
        }

        let sessionId = UUID().uuidString
        let joinCode = UsernameValidator.generateJoinCode(length: 6)
        let opaqueToken = UsernameValidator.generateOpaqueToken(byteCount: 24)
        let nowMs = await clockSync.estimatedServerTimeMs()
        let expiresAtMs = nowMs + Int64(options.expiresInSeconds * 1000)

        let sessionMetadata = SharedPlaylistMetadata(
            id: sessionId,
            title: options.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Shared Playlist"
                : options.name.trimmingCharacters(in: .whitespacesAndNewlines),
            hostUserId: user.uid,
            joinCode: joinCode,
            opaqueToken: opaqueToken,
            visibility: options.visibility,
            playbackMode: options.playbackMode,
            syncMode: options.syncMode,
            skipVoteThresholdRatio: options.skipVoteThresholdRatio,
            requireHostApproval: options.requireHostApproval,
            isActive: true,
            createdAtMs: nowMs,
            expiresAtMs: expiresAtMs
        )

        let hostParticipant = SessionParticipant(
            userId: user.uid,
            displayName: user.displayName ?? "Host",
            avatarURL: user.photoURL,
            role: .host,
            isConnected: true,
            joinedAt: Date(),
            lastHeartbeatMs: nowMs
        )

        var entries: [SharedQueueEntry] = []
        let allInitialTracks = (initialTrack.map { [$0] } ?? []) + initialQueue
        if !allInitialTracks.isEmpty {
            let keys = try FractionalOrderIndex.generateKeys(count: allInitialTracks.count, between: nil, and: nil)
            for (track, key) in zip(allInitialTracks, keys) {
                entries.append(
                    SharedQueueEntry(
                        track: track,
                        addedByUserId: user.uid,
                        orderKey: key
                    )
                )
            }
        }

        let firstEntry = entries.first
        let initialPlayback = AuthoritativePlaybackState(
            currentEntryId: firstEntry?.id,
            currentTrack: firstEntry?.track,
            isPlaying: firstEntry != nil,
            positionSeconds: 0,
            playbackRate: 1.0,
            serverTimestampMs: nowMs,
            sequenceNumber: 1,
            updatedByUserId: user.uid
        )

        let sessionRef = database.reference(withPath: "sessions/\(sessionId)")
        _ = try await sessionRef.child("metadata").setValue(RTDBCodec.encode(sessionMetadata))
        _ = try await sessionRef.child("participants/\(user.uid)").setValue(RTDBCodec.encode(hostParticipant))
        _ = try await sessionRef.child("playback").setValue(RTDBCodec.encode(initialPlayback))

        if !entries.isEmpty {
            var queueMap: [String: Any] = [:]
            for entry in entries {
                queueMap[entry.id] = try RTDBCodec.encode(entry)
            }
            _ = try await sessionRef.child("queue").setValue(queueMap)
        }

        _ = try await database.reference(withPath: "sessionCodes/\(joinCode)").setValue([
            "sessionId": sessionId,
            "expiresAtMs": expiresAtMs,
        ])
        await diagnostics.recordRTDBWrite(count: 5)

        _ = try? await sessionRef.child("participants/\(user.uid)/isConnected").onDisconnectSetValue(false)

        self.activeSessionId = sessionId
        self.currentUserId = user.uid
        self.metadata = sessionMetadata
        self.lastKnownHostUserId = user.uid
        self.participantsById = [user.uid: hostParticipant]
        self.playbackState = initialPlayback
        self.queueById = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        self.voteState = SharedPlaylistVoteState()
        self.recentReactions = []
        self.playedHistory = []

        if let firstEntry {
            playedHistory.append(SessionHistoryEntry(track: firstEntry.track, addedByUserId: firstEntry.addedByUserId))
        }

        await attachSessionListeners(sessionId: sessionId, database: database)
        await configureSyncEngine(for: sessionId, metadata: sessionMetadata, initialPlayback: initialPlayback)
        await persistSessionHistory(for: user.uid)
        broadcastState()

        guard let session = buildSessionModel() else {
            throw SocialError.invalidPayload("Failed to materialize created Shared Playlist session.")
        }
        SocialLogger.rtdb.info("Created Shared Playlist session \(sessionId, privacy: .public) code=\(joinCode, privacy: .public)")
        return session
    }

    /// Joins an active Shared Playlists session by its 6-character session code.
    @discardableResult
    public func joinSession(
        code: String,
        role: SessionRole = .contributor
    ) async throws -> SharedPlaylistSession {
        let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalizedCode.count == 6 else {
            throw SocialError.invalidPayload("Session code must be 6 characters.")
        }

        let database = try await requireDatabase()
        let snapshot = try await database.reference(withPath: "sessionCodes/\(normalizedCode)").getData()
        await diagnostics.recordRTDBRead()

        guard let dict = snapshot.value as? [String: Any],
              let sessionId = dict["sessionId"] as? String,
              !sessionId.isEmpty else {
            throw SocialError.sessionNotFound("No Shared Playlist found for code \(normalizedCode).")
        }

        if let expiresAtMs = dict["expiresAtMs"] as? Int64 {
            let nowMs = await clockSync.estimatedServerTimeMs()
            if expiresAtMs > 0 && nowMs > expiresAtMs {
                throw SocialError.sessionExpired("Session code \(normalizedCode) has expired.")
            }
        }

        return try await joinSession(sessionId: sessionId, role: role)
    }

    /// Joins an active Shared Playlists session by its session ID.
    @discardableResult
    public func joinSession(
        sessionId: String,
        role: SessionRole = .contributor
    ) async throws -> SharedPlaylistSession {
        let user = try await requireUser(allowAnonymous: true)
        let database = try await requireDatabase()

        if let current = activeSessionId, current != sessionId {
            try await leaveSession()
        }

        let sessionRef = database.reference(withPath: "sessions/\(sessionId)")
        let metadataSnapshot = try await sessionRef.child("metadata").getData()
        await diagnostics.recordRTDBRead()

        guard let fetchedMetadata: SharedPlaylistMetadata = RTDBCodec.decode(SharedPlaylistMetadata.self, from: metadataSnapshot) else {
            throw SocialError.sessionNotFound("Shared Playlist session \(sessionId) does not exist.")
        }
        guard fetchedMetadata.isActive else {
            throw SocialError.sessionExpired("This Shared Playlist session has ended.")
        }

        let nowMs = await clockSync.estimatedServerTimeMs()
        if let expiresAtMs = fetchedMetadata.expiresAtMs, nowMs > expiresAtMs {
            throw SocialError.sessionExpired("This Shared Playlist session has expired.")
        }

        let resolvedRole: SessionRole = fetchedMetadata.hostUserId == user.uid ? .host : role
        let participant = SessionParticipant(
            userId: user.uid,
            displayName: user.displayName ?? "Listener",
            avatarURL: user.photoURL,
            role: resolvedRole,
            isConnected: true,
            joinedAt: Date(),
            lastHeartbeatMs: nowMs
        )

        _ = try await sessionRef.child("participants/\(user.uid)").setValue(RTDBCodec.encode(participant))
        await diagnostics.recordRTDBWrite()
        _ = try? await sessionRef.child("participants/\(user.uid)/isConnected").onDisconnectSetValue(false)

        let playbackSnapshot = try await sessionRef.child("playback").getData()
        await diagnostics.recordRTDBRead()
        let fetchedPlayback = RTDBCodec.decode(AuthoritativePlaybackState.self, from: playbackSnapshot) ?? AuthoritativePlaybackState()

        self.activeSessionId = sessionId
        self.currentUserId = user.uid
        self.metadata = fetchedMetadata
        self.lastKnownHostUserId = fetchedMetadata.hostUserId
        self.participantsById = [user.uid: participant]
        self.playbackState = fetchedPlayback
        self.queueById = [:]
        self.voteState = SharedPlaylistVoteState()
        self.recentReactions = []
        self.playedHistory = []

        await attachSessionListeners(sessionId: sessionId, database: database)
        await configureSyncEngine(for: sessionId, metadata: fetchedMetadata, initialPlayback: fetchedPlayback)
        await persistSessionHistory(for: user.uid)
        broadcastState()

        guard let session = buildSessionModel() else {
            throw SocialError.invalidPayload("Failed to materialize joined Shared Playlist session.")
        }
        SocialLogger.rtdb.info("Joined Shared Playlist session \(sessionId, privacy: .public) as \(resolvedRole.rawValue, privacy: .public)")
        return session
    }

    /// Leaves the currently active Shared Playlists session and tears down listeners.
    public func leaveSession() async throws {
        guard let sessionId = activeSessionId else { return }

        if let user = try? await requireUser(allowAnonymous: true) {
            await persistSessionHistory(for: user.uid)
            if let database = try? await requireDatabase() {
                let participantRef = database.reference(withPath: "sessions/\(sessionId)/participants/\(user.uid)")
                _ = try? await participantRef.child("isConnected").setValue(false)
                _ = try? await participantRef.child("isConnected").cancelDisconnectOperations()
                await diagnostics.recordRTDBWrite()
            }
        }

        await teardownActiveSession(sessionId: sessionId)
    }

    /// Ends the active Shared Playlists session (host only).
    public func endSession() async throws {
        let user = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId, let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        guard meta.hostUserId == user.uid else {
            throw SocialError.permissionDenied("Only the host can end this Shared Playlist session.")
        }

        let database = try await requireDatabase()
        let sessionRef = database.reference(withPath: "sessions/\(sessionId)")
        _ = try await sessionRef.child("metadata/isActive").setValue(false)
        _ = try await sessionRef.child("playback/isPlaying").setValue(false)
        if !meta.joinCode.isEmpty {
            _ = try? await database.reference(withPath: "sessionCodes/\(meta.joinCode)").removeValue()
        }
        await diagnostics.recordRTDBWrite(count: 3)

        await persistSessionHistory(for: user.uid)
        await teardownActiveSession(sessionId: sessionId)
    }

    // MARK: - Playback Controls (Discrete Event Writes Only)

    /// Starts playing a specific track/entry and broadcasts authoritative state.
    public func play(
        track: SocialTrackRef,
        entryId: String? = nil,
        positionSeconds: Double = 0,
        rate: Double = 1.0
    ) async throws {
        try await assertCanControlPlayback()
        try await writePlaybackTransition(
            currentEntryId: entryId,
            currentTrack: track,
            isPlaying: true,
            positionSeconds: max(0, positionSeconds),
            playbackRate: rate > 0 ? rate : 1.0
        )
        let addedBy: String
        if let entryAddedBy = entryId.flatMap({ queueById[$0]?.addedByUserId }) {
            addedBy = entryAddedBy
        } else {
            addedBy = (try? await requireUser(allowAnonymous: true).uid) ?? ""
        }
        playedHistory.append(SessionHistoryEntry(track: track, addedByUserId: addedBy))
        broadcastState()
    }

    /// Pauses authoritative playback at the projected current position.
    public func pause() async throws {
        try await assertCanControlPlayback()
        let nowMs = await clockSync.estimatedServerTimeMs()
        let projected = PlaybackSyncMath.projectedPositionSeconds(for: playbackState, estimatedServerTimeMs: nowMs)
        try await writePlaybackTransition(
            currentEntryId: playbackState.currentEntryId,
            currentTrack: playbackState.currentTrack,
            isPlaying: false,
            positionSeconds: projected,
            playbackRate: playbackState.playbackRate
        )
    }

    /// Resumes authoritative playback from the current paused position.
    public func resume() async throws {
        try await assertCanControlPlayback()
        try await writePlaybackTransition(
            currentEntryId: playbackState.currentEntryId,
            currentTrack: playbackState.currentTrack,
            isPlaying: true,
            positionSeconds: playbackState.positionSeconds,
            playbackRate: playbackState.playbackRate
        )
    }

    /// Seeks authoritative playback to `positionSeconds`.
    public func seek(to positionSeconds: Double) async throws {
        try await assertCanControlPlayback()
        try await writePlaybackTransition(
            currentEntryId: playbackState.currentEntryId,
            currentTrack: playbackState.currentTrack,
            isPlaying: playbackState.isPlaying,
            positionSeconds: max(0, positionSeconds),
            playbackRate: playbackState.playbackRate
        )
    }

    /// Updates authoritative playback rate.
    public func setPlaybackRate(_ rate: Double) async throws {
        try await assertCanControlPlayback()
        let clampedRate = min(PlaybackSyncMath.maxPlaybackRate, max(PlaybackSyncMath.minPlaybackRate, rate))
        let nowMs = await clockSync.estimatedServerTimeMs()
        let projected = PlaybackSyncMath.projectedPositionSeconds(for: playbackState, estimatedServerTimeMs: nowMs)
        try await writePlaybackTransition(
            currentEntryId: playbackState.currentEntryId,
            currentTrack: playbackState.currentTrack,
            isPlaying: playbackState.isPlaying,
            positionSeconds: projected,
            playbackRate: clampedRate
        )
    }

    /// Advances playback to the next unplayed entry in the shared queue and resets skip votes.
    public func skipToNext() async throws {
        try await assertCanControlPlayback()
        try await advanceToNextQueueEntry()
    }

    // MARK: - Shared Queue Operations

    /// Appends a track to the end of the shared queue using `FractionalOrderIndex`.
    @discardableResult
    public func addSong(_ track: SocialTrackRef) async throws -> SharedQueueEntry {
        let user = try await requireUser(allowAnonymous: true)
        try assertCanEditQueue(userId: user.uid)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }

        let sorted = sortedQueue()
        let orderKey = try FractionalOrderIndex.between(sorted.last?.orderKey, nil)
        let entry = SharedQueueEntry(
            track: track,
            addedByUserId: user.uid,
            orderKey: orderKey
        )

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/queue/\(entry.id)")
            .setValue(RTDBCodec.encode(entry))
        await diagnostics.recordRTDBWrite()

        queueById[entry.id] = entry
        broadcastState()
        return entry
    }

    /// Inserts a track immediately after the currently playing entry in the shared queue.
    @discardableResult
    public func playNext(_ track: SocialTrackRef) async throws -> SharedQueueEntry {
        let user = try await requireUser(allowAnonymous: true)
        try assertCanEditQueue(userId: user.uid)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }

        let sorted = sortedQueue()
        let lowerKey: String?
        let upperKey: String?

        if let currentId = playbackState.currentEntryId,
           let idx = sorted.firstIndex(where: { $0.id == currentId }) {
            lowerKey = sorted[idx].orderKey
            upperKey = (idx + 1 < sorted.count) ? sorted[idx + 1].orderKey : nil
        } else {
            lowerKey = nil
            upperKey = sorted.first?.orderKey
        }

        let orderKey = try FractionalOrderIndex.between(lowerKey, upperKey)
        let entry = SharedQueueEntry(
            track: track,
            addedByUserId: user.uid,
            orderKey: orderKey
        )

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/queue/\(entry.id)")
            .setValue(RTDBCodec.encode(entry))
        await diagnostics.recordRTDBWrite()

        queueById[entry.id] = entry
        broadcastState()
        return entry
    }

    /// Removes a track entry from the shared queue.
    public func removeSong(entryId: String) async throws {
        let user = try await requireUser(allowAnonymous: true)
        try assertCanEditQueue(userId: user.uid)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/queue/\(entryId)").removeValue()
        await diagnostics.recordRTDBWrite()

        queueById.removeValue(forKey: entryId)
        broadcastState()
    }

    /// Reorders a queue entry between optional `afterEntryId` and `beforeEntryId` using `FractionalOrderIndex`.
    public func reorderSong(
        entryId: String,
        afterEntryId: String?,
        beforeEntryId: String?
    ) async throws {
        let user = try await requireUser(allowAnonymous: true)
        try assertCanEditQueue(userId: user.uid)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        guard var entry = queueById[entryId] else {
            throw SocialError.notFound("Queue entry \(entryId) not found.")
        }

        let lowerKey = afterEntryId.flatMap { queueById[$0]?.orderKey }
        let upperKey = beforeEntryId.flatMap { queueById[$0]?.orderKey }
        let newKey = try FractionalOrderIndex.between(lowerKey, upperKey)
        entry.orderKey = newKey

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/queue/\(entryId)/orderKey").setValue(newKey)
        await diagnostics.recordRTDBWrite()

        queueById[entryId] = entry
        broadcastState()
    }

    // MARK: - Votes & Reactions

    /// Upvotes a track in the shared queue (+1).
    public func upvoteSong(entryId: String) async throws {
        try await setTrackVote(entryId: entryId, value: 1)
    }

    /// Downvotes a track in the shared queue (-1).
    public func downvoteSong(entryId: String) async throws {
        try await setTrackVote(entryId: entryId, value: -1)
    }

    /// Casts a vote to skip the current track. Automatically advances when the session threshold is met.
    @discardableResult
    public func castSkipVote() async throws -> Bool {
        let user = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId, let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/votes/skipVoters/\(user.uid)").setValue(true)
        await diagnostics.recordRTDBWrite()

        voteState.skipVoters[user.uid] = true

        let connectedCount = max(1, participantsById.values.filter(\.isConnected).count)
        let requiredVotes = max(1, Int(ceil(Double(connectedCount) * meta.skipVoteThresholdRatio)))
        let currentVotes = voteState.activeSkipVoterIds.count

        if currentVotes >= requiredVotes {
            try await advanceToNextQueueEntry()
            return true
        }
        broadcastState()
        return false
    }

    /// Emits a live emoji reaction into `sessions/{sessionID}/reactions`.
    public func sendReaction(emoji: String, trackId: String? = nil) async throws {
        let trimmed = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("Reaction emoji cannot be empty.")
        }
        let user = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }

        let nowMs = await clockSync.estimatedServerTimeMs()
        let reaction = SessionReaction(
            userId: user.uid,
            emoji: trimmed,
            trackId: trackId ?? playbackState.currentTrack?.id,
            createdAtMs: nowMs
        )

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/reactions/\(reaction.id)")
            .setValue(RTDBCodec.encode(reaction))
        await diagnostics.recordRTDBWrite()
    }

    // MARK: - Participant & Host Governance

    /// Promotes a participant to co-host (host only).
    public func promoteToCoHost(userId targetUserId: String) async throws {
        try await updateParticipantRole(targetUserId: targetUserId, newRole: .coHost)
    }

    /// Demotes a co-host back to contributor (host only).
    public func demoteCoHost(userId targetUserId: String) async throws {
        try await updateParticipantRole(targetUserId: targetUserId, newRole: .contributor)
    }

    /// Removes a participant from the active session (host or co-host only).
    public func removeParticipant(userId targetUserId: String) async throws {
        let actor = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId, let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        let actorRole = participantsById[actor.uid]?.role
        guard meta.hostUserId == actor.uid || actorRole == .coHost else {
            throw SocialError.permissionDenied("Only the host or a co-host can remove participants.")
        }
        guard targetUserId != meta.hostUserId else {
            throw SocialError.permissionDenied("Cannot remove the session host.")
        }

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/participants/\(targetUserId)").removeValue()
        await diagnostics.recordRTDBWrite()
        participantsById.removeValue(forKey: targetUserId)
        broadcastState()
    }

    /// Transfers host ownership to another connected participant (host only).
    public func transferHostOwnership(to newHostUserId: String) async throws {
        let actor = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId, let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        guard meta.hostUserId == actor.uid else {
            throw SocialError.permissionDenied("Only the current host can transfer ownership.")
        }
        guard participantsById[newHostUserId] != nil else {
            throw SocialError.notFound("Target user is not a participant in this session.")
        }

        let database = try await requireDatabase()
        let sessionRef = database.reference(withPath: "sessions/\(sessionId)")
        _ = try await sessionRef.child("metadata/hostUserId").setValue(newHostUserId)
        _ = try await sessionRef.child("participants/\(newHostUserId)/role").setValue(SessionRole.host.rawValue)
        _ = try await sessionRef.child("participants/\(actor.uid)/role").setValue(SessionRole.coHost.rawValue)
        await diagnostics.recordRTDBWrite(count: 3)

        metadata?.hostUserId = newHostUserId
        participantsById[newHostUserId]?.role = .host
        participantsById[actor.uid]?.role = .coHost
        lastKnownHostUserId = newHostUserId
        await syncEngine.handleHostMigrated(newHostUserId: newHostUserId, latestState: playbackState)
        broadcastState()
    }

    // MARK: - Persistence, Local Playlist Export, & Group DJ

    /// Loads recently joined/hosted Shared Playlists sessions from Firestore
    /// (`users/{uid}/sharedPlaylists`). Session history is backend-owned; nothing is read from disk.
    public func recentSessions() async throws -> [SharedPlaylistSession] {
        let user = try await requireUser(allowAnonymous: true)
        let firestore = try await requireFirestore()
        let snapshot = try await firestore
            .collection("users")
            .document(user.uid)
            .collection("sharedPlaylists")
            .order(by: "createdAtMs", descending: true)
            .limit(to: 25)
            .getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(max(1, snapshot.documents.count)))
        return snapshot.documents.compactMap { doc in
            try? FirestoreCodableHelpers.decode(SharedPlaylistSession.self, from: doc)
        }
    }

    /// Saves the active session's queue (and played history) as a normal local playlist via `SocialLibraryBridge`.
    @discardableResult
    public func saveQueueAsLocalPlaylist(
        title: String? = nil,
        description: String? = nil
    ) async throws -> String {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        let tracks = sortedQueue().map(\.track)
        let resolvedTracks: [SocialTrackRef]
        if tracks.isEmpty {
            resolvedTracks = playedHistory.map(\.track)
        } else {
            resolvedTracks = tracks
        }
        guard !resolvedTracks.isEmpty else {
            throw SocialError.invalidPayload("No tracks in the Shared Playlist to save.")
        }
        let playlistTitle = title ?? metadata?.title ?? "Shared Playlist"
        return try await libraryBridge.createLocalPlaylist(
            title: playlistTitle,
            description: description,
            tracks: resolvedTracks
        )
    }

    /// Fills the shared queue with Group DJ recommendations via `SocialRecommendationBridge`.
    @discardableResult
    public func fillQueueWithGroupDJ(
        participantTastes: [SocialTasteSummary] = [],
        limit: Int = 10
    ) async throws -> [SharedQueueEntry] {
        guard let recommendationBridge else {
            throw SocialError.unconfigured(reason: "SocialRecommendationBridge is not configured.")
        }
        let user = try await requireUser(allowAnonymous: true)
        try assertCanEditQueue(userId: user.uid)

        let seedTracks = sortedQueue().map(\.track) + (playbackState.currentTrack.map { [$0] } ?? [])
        var tastes = participantTastes
        if tastes.isEmpty {
            tastes = [await recommendationBridge.localTasteProfile()]
        }

        let generated = try await recommendationBridge.generateGroupDJTracks(
            seedTracks: seedTracks,
            participants: tastes,
            limit: max(1, limit)
        )
        var addedEntries: [SharedQueueEntry] = []
        for track in generated {
            let entry = try await addSong(track)
            addedEntries.append(entry)
        }
        return addedEntries
    }

    // MARK: - Playback Authority Coordination

    /// Yields local playback authority (e.g., when SharePlay becomes active).
    public func yieldPlaybackAuthority(to authority: SharedPlaylistPlaybackAuthority, reason: String = "External session active") async {
        playbackAuthority = authority
        if authority != .sharedPlaylist {
            await syncEngine.yieldAuthority(reason: reason)
        }
        broadcastState()
    }

    /// Reclaims local playback authority for Shared Playlists and reconciles playback.
    public func reclaimPlaybackAuthority() async {
        playbackAuthority = .sharedPlaylist
        if metadata?.syncMode == .individualDevices {
            await syncEngine.resumeAuthority()
        }
        broadcastState()
    }

    // MARK: - Private RTDB Wiring & Helpers

    private func attachSessionListeners(sessionId: String, database: Database) async {
        let scope = Self.listenerScope(for: sessionId)
        await listenerRegistry.removeScope(scope)

        let sessionRef = database.reference(withPath: "sessions/\(sessionId)")

        // 1. Metadata
        let metaRef = sessionRef.child("metadata")
        let metaHandle = metaRef.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decode(SharedPlaylistMetadata.self, from: snapshot)
            Task { [weak self] in
                await self?.handleMetadataSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: metaRef, handle: metaHandle)

        // 2. Participants
        let participantsRef = sessionRef.child("participants")
        let participantsHandle = participantsRef.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decodeMap(SessionParticipant.self, from: snapshot)
            Task { [weak self] in
                await self?.handleParticipantsSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: participantsRef, handle: participantsHandle)

        // 3. Playback
        let playbackRef = sessionRef.child("playback")
        let playbackHandle = playbackRef.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decode(AuthoritativePlaybackState.self, from: snapshot)
            Task { [weak self] in
                await self?.handlePlaybackSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: playbackRef, handle: playbackHandle)

        // 4. Queue
        let queueRef = sessionRef.child("queue")
        let queueHandle = queueRef.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decodeMap(SharedQueueEntry.self, from: snapshot)
            Task { [weak self] in
                await self?.handleQueueSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: queueRef, handle: queueHandle)

        // 5. Votes
        let votesRef = sessionRef.child("votes")
        let votesHandle = votesRef.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decode(SharedPlaylistVoteState.self, from: snapshot) ?? SharedPlaylistVoteState()
            Task { [weak self] in
                await self?.handleVotesSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: votesRef, handle: votesHandle)

        // 6. Reactions
        let reactionsRef = sessionRef.child("reactions")
        let reactionsHandle = reactionsRef.observe(.value) { [weak self] snapshot in
            let decoded = RTDBCodec.decodeMap(SessionReaction.self, from: snapshot)
            Task { [weak self] in
                await self?.handleReactionsSnapshot(decoded)
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: reactionsRef, handle: reactionsHandle)
    }

    private func handleMetadataSnapshot(_ newMetadata: SharedPlaylistMetadata?) async {
        await diagnostics.recordRTDBRead()
        guard let newMetadata else { return }

        let previousHost = lastKnownHostUserId
        metadata = newMetadata
        lastKnownHostUserId = newMetadata.hostUserId

        if let previousHost, previousHost != newMetadata.hostUserId {
            await syncEngine.handleHostMigrated(
                newHostUserId: newMetadata.hostUserId,
                latestState: playbackState
            )
        }

        if !newMetadata.isActive {
            await syncEngine.stop()
        }
        broadcastState()
    }

    private func handleParticipantsSnapshot(_ newParticipants: [String: SessionParticipant]) async {
        await diagnostics.recordRTDBRead()
        participantsById = newParticipants

        if let hostId = metadata?.hostUserId, let host = newParticipants[hostId] {
            if !host.isConnected {
                await syncEngine.handleHostDisconnected(hostUserId: hostId, pauseLocalPlayback: false)
            }
        }
        broadcastState()
    }

    private func handlePlaybackSnapshot(_ newPlayback: AuthoritativePlaybackState?) async {
        await diagnostics.recordRTDBRead()
        guard let newPlayback else { return }

        let validation = PlaybackSyncMath.validateRevision(incoming: newPlayback, current: playbackState)
        guard validation.isAccepted else { return }

        playbackState = newPlayback

        if metadata?.syncMode == .individualDevices && playbackAuthority == .sharedPlaylist {
            _ = await syncEngine.applyAuthoritativeState(newPlayback)
        }
        broadcastState()
    }

    private func handleQueueSnapshot(_ newQueue: [String: SharedQueueEntry]) async {
        await diagnostics.recordRTDBRead()
        queueById = newQueue
        broadcastState()
    }

    private func handleVotesSnapshot(_ newVotes: SharedPlaylistVoteState) async {
        await diagnostics.recordRTDBRead()
        voteState = newVotes
        broadcastState()
    }

    private func handleReactionsSnapshot(_ newReactions: [String: SessionReaction]) async {
        await diagnostics.recordRTDBRead()
        let sorted = newReactions.values.sorted { $0.createdAtMs < $1.createdAtMs }
        recentReactions = Array(sorted.suffix(40))
        broadcastState()
    }

    private func configureSyncEngine(
        for sessionId: String,
        metadata: SharedPlaylistMetadata,
        initialPlayback: AuthoritativePlaybackState
    ) async {
        await syncEngine.start(sessionId: sessionId)
        if metadata.syncMode == .sharedSpeaker {
            await syncEngine.yieldAuthority(reason: "Shared speaker mode active")
        } else if playbackAuthority != .sharedPlaylist {
            await syncEngine.yieldAuthority(reason: "External authority (\(playbackAuthority.rawValue)) active")
        } else {
            await syncEngine.resumeAuthority()
            _ = await syncEngine.applyAuthoritativeState(initialPlayback, force: true)
        }
    }

    private func writePlaybackTransition(
        currentEntryId: String?,
        currentTrack: SocialTrackRef?,
        isPlaying: Bool,
        positionSeconds: Double,
        playbackRate: Double
    ) async throws {
        let user = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }

        let nowMs = await clockSync.estimatedServerTimeMs()
        let nextState = AuthoritativePlaybackState(
            currentEntryId: currentEntryId,
            currentTrack: currentTrack,
            isPlaying: isPlaying,
            positionSeconds: max(0, positionSeconds),
            playbackRate: playbackRate,
            serverTimestampMs: nowMs,
            sequenceNumber: playbackState.sequenceNumber + 1,
            updatedByUserId: user.uid
        )

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/playback")
            .setValue(RTDBCodec.encode(nextState))
        await diagnostics.recordRTDBWrite()

        playbackState = nextState
        if metadata?.syncMode == .individualDevices && playbackAuthority == .sharedPlaylist {
            _ = await syncEngine.applyAuthoritativeState(nextState)
        }
        broadcastState()
    }

    private func advanceToNextQueueEntry() async throws {
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        let sorted = sortedQueue()
        let nextEntry: SharedQueueEntry?
        if let currentId = playbackState.currentEntryId,
           let idx = sorted.firstIndex(where: { $0.id == currentId }) {
            let remaining = sorted[(idx + 1)...].filter { !$0.isPlayed }
            nextEntry = remaining.first
        } else {
            nextEntry = sorted.first(where: { !$0.isPlayed })
        }

        let database = try await requireDatabase()
        if let currentId = playbackState.currentEntryId {
            _ = try? await database.reference(withPath: "sessions/\(sessionId)/queue/\(currentId)/isPlayed").setValue(true)
            queueById[currentId]?.isPlayed = true
        }
        _ = try? await database.reference(withPath: "sessions/\(sessionId)/votes/skipVoters").removeValue()
        voteState.skipVoters.removeAll()
        await diagnostics.recordRTDBWrite(count: 2)

        if let nextEntry {
            try await writePlaybackTransition(
                currentEntryId: nextEntry.id,
                currentTrack: nextEntry.track,
                isPlaying: true,
                positionSeconds: 0,
                playbackRate: playbackState.playbackRate
            )
            playedHistory.append(SessionHistoryEntry(track: nextEntry.track, addedByUserId: nextEntry.addedByUserId))
        } else {
            try await writePlaybackTransition(
                currentEntryId: nil,
                currentTrack: nil,
                isPlaying: false,
                positionSeconds: 0,
                playbackRate: playbackState.playbackRate
            )
        }
    }

    private func setTrackVote(entryId: String, value: Int) async throws {
        let user = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        guard queueById[entryId] != nil else {
            throw SocialError.notFound("Queue entry \(entryId) not found.")
        }

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/votes/trackVotes/\(entryId)/\(user.uid)")
            .setValue(value)
        await diagnostics.recordRTDBWrite()

        var entryVotes = voteState.trackVotes[entryId] ?? [:]
        entryVotes[user.uid] = value
        voteState.trackVotes[entryId] = entryVotes

        let upvoters = entryVotes.compactMap { $0.value > 0 ? $0.key : nil }.sorted()
        _ = try? await database.reference(withPath: "sessions/\(sessionId)/queue/\(entryId)/upvoterIds")
            .setValue(upvoters)
        queueById[entryId]?.upvoterIds = upvoters
        broadcastState()
    }

    private func updateParticipantRole(targetUserId: String, newRole: SessionRole) async throws {
        let actor = try await requireUser(allowAnonymous: true)
        guard let sessionId = activeSessionId, let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        guard meta.hostUserId == actor.uid else {
            throw SocialError.permissionDenied("Only the host can change participant roles.")
        }
        guard participantsById[targetUserId] != nil else {
            throw SocialError.notFound("Participant not found.")
        }

        let database = try await requireDatabase()
        _ = try await database.reference(withPath: "sessions/\(sessionId)/participants/\(targetUserId)/role")
            .setValue(newRole.rawValue)
        await diagnostics.recordRTDBWrite()
        participantsById[targetUserId]?.role = newRole
        broadcastState()
    }

    private func assertCanControlPlayback() async throws {
        let user = try await requireUser(allowAnonymous: true)
        guard let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        let role = participantsById[user.uid]?.role ?? (meta.hostUserId == user.uid ? .host : .listener)
        switch meta.playbackMode {
        case .hostControlled:
            guard role == .host || role == .coHost else {
                throw SocialError.permissionDenied("Only the host or a co-host can control playback in this session.")
            }
        case .collaborative, .democratic:
            guard role != .listener else {
                throw SocialError.permissionDenied("Listeners are in read-only mode and cannot control playback.")
            }
        }
    }

    private func assertCanEditQueue(userId: String) throws {
        guard let meta = metadata else {
            throw SocialError.sessionNotFound("No active Shared Playlist session.")
        }
        let role = participantsById[userId]?.role ?? (meta.hostUserId == userId ? .host : .listener)
        if role == .listener {
            throw SocialError.permissionDenied("Listeners cannot modify the Shared Playlist queue.")
        }
    }

    private func sortedQueue() -> [SharedQueueEntry] {
        queueById.values.sorted { lhs, rhs in
            if lhs.orderKey != rhs.orderKey {
                return FractionalOrderIndex.isOrderedBefore(lhs.orderKey, rhs.orderKey)
            }
            return lhs.id < rhs.id
        }
    }

    private func buildSessionModel() -> SharedPlaylistSession? {
        guard let meta = metadata else { return nil }
        return SharedPlaylistSession(
            id: meta.id,
            title: meta.title,
            hostUserId: meta.hostUserId,
            joinCode: meta.joinCode,
            playbackMode: meta.playbackMode,
            isActive: meta.isActive,
            playbackState: playbackState,
            participants: participantsById.values.sorted { $0.joinedAt < $1.joinedAt },
            queue: sortedQueue(),
            createdAt: Date(timeIntervalSince1970: Double(meta.createdAtMs) / 1000.0),
            expiresAt: meta.expiresAtMs.map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
        )
    }

    private func buildLiveState() -> SharedPlaylistLiveState {
        let session = buildSessionModel()
        let hostConnected = metadata.flatMap { participantsById[$0.hostUserId]?.isConnected } ?? true
        return SharedPlaylistLiveState(
            session: session,
            metadata: metadata,
            votes: voteState,
            recentReactions: recentReactions,
            history: playedHistory,
            myRole: currentUserId.flatMap { participantsById[$0]?.role },
            playbackAuthority: playbackAuthority,
            isHostConnected: hostConnected
        )
    }

    private func persistSessionHistory(for uid: String) async {
        guard let session = buildSessionModel() else { return }
        do {
            let firestore = try await requireFirestore()
            let encoded = try FirestoreCodableHelpers.encodeToDictionary(session)
            try await firestore
                .collection("users")
                .document(uid)
                .collection("sharedPlaylists")
                .document(session.id)
                .setData(encoded, merge: true)
            await diagnostics.recordFirestoreWrite()
        } catch {
            SocialLogger.firestore.warning("Failed persisting Shared Playlist session history: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }

    private func teardownActiveSession(sessionId: String) async {
        await listenerRegistry.removeScope(Self.listenerScope(for: sessionId))
        await syncEngine.stop()
        activeSessionId = nil
        currentUserId = nil
        metadata = nil
        lastKnownHostUserId = nil
        participantsById.removeAll()
        playbackState = AuthoritativePlaybackState()
        queueById.removeAll()
        voteState = SharedPlaylistVoteState()
        recentReactions.removeAll()
        playedHistory.removeAll()
        broadcastState()
    }

    private func broadcastState() {
        let snapshot = buildLiveState()
        for continuation in stateContinuations.values {
            continuation.yield(snapshot)
        }
    }

    private func removeStateContinuation(id: UUID) {
        stateContinuations.removeValue(forKey: id)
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

    /// `FirebaseBootstrap` is main-actor isolated, so Firestore is handed to this actor in a
    /// box. The SDK's own instance is thread-safe.
    private struct FirestoreBox: @unchecked Sendable {
        let value: Firestore
    }

    private func requireFirestore() async throws -> Firestore {
        try await MainActor.run { FirestoreBox(value: try bootstrap.firestore()) }.value
    }

    private static func listenerScope(for sessionId: String) -> String {
        "session:\(sessionId)"
    }
}

// MARK: - Internal RTDB Codec

enum RTDBCodec {
    static func encode<T: Encodable>(_ value: T) throws -> Any {
        let data = try FirestoreCodableHelpers.makeJSONEncoder().encode(value)
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func decode<T: Decodable>(_ type: T.Type, from snapshot: DataSnapshot) -> T? {
        guard snapshot.exists(), let rawValue = snapshot.value, !(rawValue is NSNull) else {
            return nil
        }
        guard JSONSerialization.isValidJSONObject(rawValue),
              let data = try? JSONSerialization.data(withJSONObject: rawValue, options: []) else {
            return nil
        }
        return try? FirestoreCodableHelpers.makeJSONDecoder().decode(type, from: data)
    }

    static func decodeMap<T: Decodable>(_ type: T.Type, from snapshot: DataSnapshot) -> [String: T] {
        guard snapshot.exists(), let dict = snapshot.value as? [String: Any] else {
            return [:]
        }
        let decoder = FirestoreCodableHelpers.makeJSONDecoder()
        var result: [String: T] = [:]
        result.reserveCapacity(dict.count)
        for (key, value) in dict {
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: []),
                  let decoded = try? decoder.decode(type, from: data) else {
                continue
            }
            result[key] = decoded
        }
        return result
    }
}
