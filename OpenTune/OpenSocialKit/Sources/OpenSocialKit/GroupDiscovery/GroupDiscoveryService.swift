import Combine
import Foundation
@preconcurrency import FirebaseDatabase

// MARK: - Group Discovery Configuration & Recap Types

/// Preferences guiding a Group Discovery session's recommendation generation.
public struct GroupDiscoveryPreferences: Codable, Sendable, Hashable {
    public var seedGenres: [String]
    /// Controls novelty vs familiarity (`0.0...1.0`).
    public var discoveryIntensity: Double
    /// Controls preference for shared group anchors (`0.0...1.0`).
    public var familiarityBalance: Double
    public var targetQueueSize: Int

    public init(
        seedGenres: [String] = [],
        discoveryIntensity: Double = 0.65,
        familiarityBalance: Double = 0.45,
        targetQueueSize: Int = 25
    ) {
        self.seedGenres = seedGenres
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.discoveryIntensity = min(1.0, max(0.0, discoveryIntensity))
        self.familiarityBalance = min(1.0, max(0.0, familiarityBalance))
        self.targetQueueSize = max(5, min(100, targetQueueSize))
    }
}

/// Pair of participants with high voting agreement during a Group Discovery session.
public struct GroupDiscoveryVoterMatch: Codable, Sendable, Hashable {
    public var userIdA: String
    public var userIdB: String
    /// Fraction of mutually voted tracks where both users voted positively (`0.0...1.0`).
    public var agreementRate: Double
    public var sharedLikedCount: Int

    public init(
        userIdA: String,
        userIdB: String,
        agreementRate: Double,
        sharedLikedCount: Int
    ) {
        self.userIdA = userIdA
        self.userIdB = userIdB
        self.agreementRate = min(1.0, max(0.0, agreementRate))
        self.sharedLikedCount = max(0, sharedLikedCount)
    }
}

/// Rich post-session recap combining the persisted `GroupDiscoveryRecap` with voter matches
/// and explored genres.
public struct GroupDiscoveryRecapDetails: Codable, Sendable, Hashable {
    public var summary: GroupDiscoveryRecap
    public var approvedTracks: [SocialTrackRef]
    public var topVoterMatches: [GroupDiscoveryVoterMatch]
    public var genresExplored: [String]

    public init(
        summary: GroupDiscoveryRecap,
        approvedTracks: [SocialTrackRef] = [],
        topVoterMatches: [GroupDiscoveryVoterMatch] = [],
        genresExplored: [String] = []
    ) {
        self.summary = summary
        self.approvedTracks = approvedTracks
        self.topVoterMatches = topVoterMatches
        self.genresExplored = genresExplored
    }
}

/// Snapshot returned when a participant chooses to continue exploring solo after a group session.
public struct IndividualDiscoveryContinuation: Sendable, Hashable {
    public var sourceSessionId: String
    public var preferences: GroupDiscoveryPreferences
    public var approvedTracks: [SocialTrackRef]
    public var remainingQueue: [SocialTrackRef]

    public init(
        sourceSessionId: String,
        preferences: GroupDiscoveryPreferences,
        approvedTracks: [SocialTrackRef],
        remainingQueue: [SocialTrackRef]
    ) {
        self.sourceSessionId = sourceSessionId
        self.preferences = preferences
        self.approvedTracks = approvedTracks
        self.remainingQueue = remainingQueue
    }
}

// MARK: - Pure Group Discovery Ranker

/// Pure, deterministic real-time ranking engine for Group Discovery queues.
/// Combines live participant votes, skip signals, previously rejected track IDs,
/// artist diversity penalties, and per-participant fairness balancing.
public enum GroupDiscoveryRanker: Sendable {

    /// Tunable weights for real-time queue re-ranking.
    public struct RankingConfig: Sendable, Hashable {
        public var likeWeight: Double
        public var saveWeight: Double
        public var passWeight: Double
        public var skipPenalty: Double
        public var artistRepeatPenalty: Double
        public var fairnessStrength: Double
        /// Optional participant UID allowed to dominate queue weighting when explicitly configured.
        public var dominantUserId: String?

        public init(
            likeWeight: Double = 1.0,
            saveWeight: Double = 1.4,
            passWeight: Double = -1.25,
            skipPenalty: Double = -1.5,
            artistRepeatPenalty: Double = 0.45,
            fairnessStrength: Double = 0.65,
            dominantUserId: String? = nil
        ) {
            self.likeWeight = likeWeight
            self.saveWeight = saveWeight
            self.passWeight = passWeight
            self.skipPenalty = skipPenalty
            self.artistRepeatPenalty = max(0, artistRepeatPenalty)
            self.fairnessStrength = min(1.0, max(0.0, fairnessStrength))
            self.dominantUserId = dominantUserId
        }
    }

    /// Re-ranks candidate `GroupDiscoveryTrack` items in real time.
    ///
    /// - Parameters:
    ///   - tracks: Candidate discovery tracks with their live vote maps.
    ///   - skipCounts: Map of `trackId -> number of skips`.
    ///   - rejectedTrackIds: Track IDs explicitly rejected (filtered out from unplayed queue).
    ///   - participantIds: Active participant UIDs used for fairness normalization.
    ///   - config: Ranking weights and optional dominant-listener override.
    /// - Returns: Ranked tracks with unplayed, non-rejected tracks ordered first and already-played tracks preserved at the tail.
    public static func rank(
        tracks: [GroupDiscoveryTrack],
        skipCounts: [String: Int] = [:],
        rejectedTrackIds: Set<String> = [],
        participantIds: [String] = [],
        config: RankingConfig = RankingConfig()
    ) -> [GroupDiscoveryTrack] {
        guard !tracks.isEmpty else { return [] }

        var played: [GroupDiscoveryTrack] = []
        var candidates: [GroupDiscoveryTrack] = []

        for item in tracks {
            if item.playedAt != nil {
                played.append(item)
            } else if !rejectedTrackIds.contains(item.recommendation.track.id) && !rejectedTrackIds.contains(item.id) {
                candidates.append(item)
            }
        }

        // Seed contributor exposure counts from already-played tracks so fairness carries across the session.
        var contributorExposure: [String: Int] = Dictionary(
            uniqueKeysWithValues: participantIds.map { ($0, 0) }
        )
        for item in played {
            for uid in item.recommendation.contributorUserIds {
                contributorExposure[uid, default: 0] += 1
            }
        }

        // Compute base utility score for each candidate from recommendation score + votes + skips.
        func baseUtility(for item: GroupDiscoveryTrack) -> Double {
            var score = item.recommendation.score
            for vote in item.votes.values {
                switch vote {
                case .like:
                    score += config.likeWeight
                case .save:
                    score += config.saveWeight
                case .pass:
                    score += config.passWeight
                }
            }
            let skips = max(skipCounts[item.id, default: 0], skipCounts[item.recommendation.track.id, default: 0])
            if skips > 0 {
                score += Double(skips) * config.skipPenalty
            }
            if let dominant = config.dominantUserId, item.recommendation.contributorUserIds.contains(dominant) {
                score += 0.75
            }
            return score
        }

        // Greedy diversity + fairness selection so artist repetition and contributor dominance
        // are penalized dynamically at each queue slot.
        var remaining = candidates
        var ordered: [GroupDiscoveryTrack] = []
        var artistOccurrences: [String: Int] = [:]
        var lastArtistKey: String?

        while !remaining.isEmpty {
            let maxExposure = max(1, contributorExposure.values.max() ?? 1)
            var bestIndex = 0
            var bestComposite = -Double.infinity

            for (index, item) in remaining.enumerated() {
                var utility = baseUtility(for: item)

                // Artist diversity penalty: penalize repeated artists and back-to-back repeats.
                let artistKey = item.recommendation.track.artist
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if !artistKey.isEmpty {
                    let count = artistOccurrences[artistKey, default: 0]
                    if count > 0 {
                        utility -= Double(count) * config.artistRepeatPenalty
                    }
                    if artistKey == lastArtistKey {
                        utility -= config.artistRepeatPenalty * 0.75
                    }
                }

                // Participant fairness adjustment (skipped when a dominant user is explicitly configured).
                if config.dominantUserId == nil, !item.recommendation.contributorUserIds.isEmpty {
                    let avgExposure = item.recommendation.contributorUserIds
                        .map { Double(contributorExposure[$0, default: 0]) }
                        .reduce(0, +) / Double(item.recommendation.contributorUserIds.count)
                    let deficitRatio = 1.0 - min(1.0, avgExposure / Double(maxExposure))
                    utility += deficitRatio * config.fairnessStrength
                }

                if utility > bestComposite || (utility == bestComposite && item.id < remaining[bestIndex].id) {
                    bestComposite = utility
                    bestIndex = index
                }
            }

            let chosen = remaining.remove(at: bestIndex)
            ordered.append(chosen)

            let artistKey = chosen.recommendation.track.artist
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !artistKey.isEmpty {
                artistOccurrences[artistKey, default: 0] += 1
                lastArtistKey = artistKey
            }
            for uid in chosen.recommendation.contributorUserIds {
                contributorExposure[uid, default: 0] += 1
            }
        }

        let sortedPlayed = played.sorted { ($0.playedAt ?? .distantPast) < ($1.playedAt ?? .distantPast) }
        return ordered + sortedPlayed
    }

    /// Returns tracks that achieved net positive approval from the group.
    public static func approvedTracks(from tracks: [GroupDiscoveryTrack]) -> [SocialTrackRef] {
        tracks
            .compactMap { item -> (SocialTrackRef, Int, Int)? in
                let positives = item.votes.values.filter { $0 == .like || $0 == .save }.count
                let passes = item.votes.values.filter { $0 == .pass }.count
                let saves = item.votes.values.filter { $0 == .save }.count
                guard positives > passes else { return nil }
                return (item.recommendation.track, positives - passes, saves)
            }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
                return lhs.0.id < rhs.0.id
            }
            .map(\.0)
    }

    /// Builds a complete `GroupDiscoveryRecapDetails` from the session's tracks, votes,
    /// and participant taste summaries.
    public static func buildRecap(
        session: GroupDiscoverySession,
        participantTastes: [String: SocialTasteSummary] = [:],
        seedGenres: [String] = [],
        now: Date = Date()
    ) -> GroupDiscoveryRecapDetails {
        let approved = approvedTracks(from: session.tracks)
        let totalSaves = session.tracks.reduce(0) { partial, item in
            partial + item.votes.values.filter { $0 == .save }.count
        }
        let exploredCount = session.tracks.filter { $0.playedAt != nil || !$0.votes.isEmpty }.count

        // Compute top voter agreement matches across all participant pairs.
        let voters = Array(Set(session.participantIds + session.tracks.flatMap { $0.votes.keys })).sorted()
        var matches: [GroupDiscoveryVoterMatch] = []
        if voters.count >= 2 {
            for i in 0..<voters.count {
                for j in (i + 1)..<voters.count {
                    let uidA = voters[i]
                    let uidB = voters[j]
                    var mutualCount = 0
                    var sharedPositive = 0
                    for track in session.tracks {
                        guard let va = track.votes[uidA], let vb = track.votes[uidB] else { continue }
                        mutualCount += 1
                        let aPos = (va == .like || va == .save)
                        let bPos = (vb == .like || vb == .save)
                        if aPos && bPos {
                            sharedPositive += 1
                        }
                    }
                    if mutualCount > 0 && sharedPositive > 0 {
                        matches.append(
                            GroupDiscoveryVoterMatch(
                                userIdA: uidA,
                                userIdB: uidB,
                                agreementRate: Double(sharedPositive) / Double(mutualCount),
                                sharedLikedCount: sharedPositive
                            )
                        )
                    }
                }
            }
        }
        matches.sort { lhs, rhs in
            if lhs.sharedLikedCount != rhs.sharedLikedCount { return lhs.sharedLikedCount > rhs.sharedLikedCount }
            return lhs.agreementRate > rhs.agreementRate
        }

        // Collect explored genres grounded in seed genres and participating taste summaries.
        var genreWeightSums: [String: Double] = [:]
        var canonicalDisplay: [String: String] = [:]
        for seed in seedGenres {
            let key = seed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty else { continue }
            canonicalDisplay[key] = canonicalDisplay[key] ?? seed
            genreWeightSums[key, default: 0] += 1.5
        }
        for summary in participantTastes.values {
            for (genre, weight) in summary.topGenres where weight > 0 {
                let key = genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !key.isEmpty else { continue }
                canonicalDisplay[key] = canonicalDisplay[key] ?? genre
                genreWeightSums[key, default: 0] += weight
            }
        }
        let genresExplored = genreWeightSums
            .sorted { $0.value > $1.value }
            .prefix(10)
            .compactMap { canonicalDisplay[$0.key] }

        let recap = GroupDiscoveryRecap(
            sessionId: session.id,
            topVotedTracks: Array(approved.prefix(20)),
            totalTracksExplored: max(exploredCount, approved.count),
            totalSaves: totalSaves,
            generatedAt: now
        )

        return GroupDiscoveryRecapDetails(
            summary: recap,
            approvedTracks: approved,
            topVoterMatches: Array(matches.prefix(5)),
            genresExplored: genresExplored
        )
    }
}

// MARK: - Group Discovery Service (RTDB-backed)

/// Interactive real-time Group Discovery session coordinator backed by Firebase Realtime Database
/// at `discoverySessions/{sessionID}` (`metadata`, `participants`, `recommendations`, `votes`).
@MainActor
public final class GroupDiscoveryService: ObservableObject {
    @Published public private(set) var activeSession: GroupDiscoverySession?
    @Published public private(set) var preferences: GroupDiscoveryPreferences = GroupDiscoveryPreferences()
    @Published public private(set) var participantTastes: [String: SocialTasteSummary] = [:]
    @Published public private(set) var rankedTracks: [GroupDiscoveryTrack] = []
    @Published public private(set) var latestRecap: GroupDiscoveryRecapDetails?
    @Published public private(set) var isBusy: Bool = false

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let diagnostics: SocialDiagnostics
    private var recommendationBridge: (any SocialRecommendationBridge)?
    private var libraryBridge: (any SocialLibraryBridge)?
    private var playbackBridge: (any SocialPlaybackBridge)?

    private var rawRecommendations: [GroupDiscoveryTrack] = []
    private var liveVotesByTrack: [String: [String: GroupDiscoveryTrack.Vote]] = [:]
    private var skipCountsByTrack: [String: Int] = [:]
    private var rejectedTrackIds: Set<String> = []
    private var rankingConfig: GroupDiscoveryRanker.RankingConfig = GroupDiscoveryRanker.RankingConfig()

    private static let rootPath = "discoverySessions"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        diagnostics: SocialDiagnostics = .shared,
        recommendationBridge: (any SocialRecommendationBridge)? = nil,
        libraryBridge: (any SocialLibraryBridge)? = nil,
        playbackBridge: (any SocialPlaybackBridge)? = nil
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.diagnostics = diagnostics
        self.recommendationBridge = recommendationBridge
        self.libraryBridge = libraryBridge
        self.playbackBridge = playbackBridge
    }

    public convenience init(ecosystem: SocialEcosystem) {
        self.init(
            bootstrap: ecosystem.bootstrap,
            authService: ecosystem.authService,
            listenerRegistry: ecosystem.listenerRegistry,
            diagnostics: ecosystem.diagnostics,
            recommendationBridge: ecosystem.bridges.recommendation,
            libraryBridge: ecosystem.bridges.library,
            playbackBridge: ecosystem.bridges.playback
        )
    }

    public func updateBridges(
        recommendation: (any SocialRecommendationBridge)?,
        library: (any SocialLibraryBridge)?,
        playback: (any SocialPlaybackBridge)?
    ) {
        self.recommendationBridge = recommendation
        self.libraryBridge = library
        self.playbackBridge = playback
    }

    public func updateRankingConfig(_ config: GroupDiscoveryRanker.RankingConfig) {
        self.rankingConfig = config
        recomputeRankedTracks()
    }

    // MARK: - Session Lifecycle

    /// Creates a new Group Discovery session in RTDB under `discoverySessions/{sessionID}`,
    /// writes the host's minimal taste summary, and starts observing live updates.
    public func createSession(
        title: String,
        preferences: GroupDiscoveryPreferences = GroupDiscoveryPreferences()
    ) async throws -> GroupDiscoverySession {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let database = try bootstrap.database()
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else {
            throw SocialError.invalidPayload("Discovery session title cannot be empty.")
        }

        isBusy = true
        defer { isBusy = false }

        let sessionId = UUID().uuidString
        let now = Date()
        let session = GroupDiscoverySession(
            id: sessionId,
            title: cleanedTitle,
            hostUserId: user.uid,
            participantIds: [user.uid],
            discoveryIntensity: preferences.discoveryIntensity,
            familiarityBalance: preferences.familiarityBalance,
            tracks: [],
            isActive: true,
            recap: nil,
            createdAt: now,
            endedAt: nil
        )

        let metadataPayload = SessionMetadataRecord(
            session: session,
            seedGenres: preferences.seedGenres,
            targetQueueSize: preferences.targetQueueSize,
            rejectedTrackIds: [],
            skipCounts: [:]
        )

        let sessionRef = database.reference(withPath: Self.rootPath).child(sessionId)
        try await sessionRef.child("metadata").setValue(try Self.encodeRTDBObject(metadataPayload))
        await diagnostics.recordRTDBWrite()

        try await writeLocalParticipantTaste(uid: user.uid, sessionRef: sessionRef)

        self.activeSession = session
        self.preferences = preferences
        self.rawRecommendations = []
        self.liveVotesByTrack = [:]
        self.skipCountsByTrack = [:]
        self.rejectedTrackIds = []
        self.latestRecap = nil

        try await observeSession(sessionId: sessionId)
        return session
    }

    /// Joins an existing Group Discovery session, uploads the current user's minimal taste summary,
    /// and begins observing real-time changes.
    public func joinSession(sessionId: String) async throws -> GroupDiscoverySession {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let database = try bootstrap.database()

        isBusy = true
        defer { isBusy = false }

        let sessionRef = database.reference(withPath: Self.rootPath).child(sessionId)
        let metadataSnapshot = try await sessionRef.child("metadata").getData()
        await diagnostics.recordRTDBRead()

        guard var metadata: SessionMetadataRecord = Self.decodeRTDBObject(from: metadataSnapshot.value) else {
            throw SocialError.sessionNotFound("Discovery session \(sessionId) does not exist.")
        }
        guard metadata.isActive else {
            throw SocialError.sessionExpired("This discovery session has already ended.")
        }

        if !metadata.participantIds.contains(user.uid) {
            metadata.participantIds.append(user.uid)
            try await sessionRef.child("metadata/participantIds").setValue(metadata.participantIds)
            await diagnostics.recordRTDBWrite()
        }

        try await writeLocalParticipantTaste(uid: user.uid, sessionRef: sessionRef)

        let session = metadata.toSession(tracks: [])
        self.activeSession = session
        self.preferences = GroupDiscoveryPreferences(
            seedGenres: metadata.seedGenres,
            discoveryIntensity: metadata.discoveryIntensity,
            familiarityBalance: metadata.familiarityBalance,
            targetQueueSize: metadata.targetQueueSize
        )
        self.rejectedTrackIds = Set(metadata.rejectedTrackIds)
        self.skipCountsByTrack = metadata.skipCounts

        try await observeSession(sessionId: sessionId)
        return session
    }

    /// Updates discovery preferences (seed genres, discovery intensity, familiarity balance).
    public func updatePreferences(_ newPreferences: GroupDiscoveryPreferences) async throws {
        guard let session = activeSession else {
            throw SocialError.sessionNotFound("No active discovery session.")
        }
        let database = try bootstrap.database()
        let metadataRef = database.reference(withPath: Self.rootPath).child(session.id).child("metadata")
        try await metadataRef.updateChildValues([
            "seedGenres": newPreferences.seedGenres,
            "discoveryIntensity": newPreferences.discoveryIntensity,
            "familiarityBalance": newPreferences.familiarityBalance,
            "targetQueueSize": newPreferences.targetQueueSize,
        ])
        await diagnostics.recordRTDBWrite()

        self.preferences = newPreferences
        self.activeSession?.discoveryIntensity = newPreferences.discoveryIntensity
        self.activeSession?.familiarityBalance = newPreferences.familiarityBalance
    }

    // MARK: - Recommendation Generation & Real-Time Voting

    /// Generates a shared recommendation queue via `SocialRecommendationBridge` using all
    /// participating taste summaries and the session's discovery preferences.
    @discardableResult
    public func generateRecommendations(limit: Int? = nil) async throws -> [GroupDiscoveryTrack] {
        guard let session = activeSession else {
            throw SocialError.sessionNotFound("No active discovery session.")
        }
        guard let recommendationBridge else {
            throw SocialError.unconfigured(reason: "SocialRecommendationBridge is not configured.")
        }
        let database = try bootstrap.database()

        isBusy = true
        defer { isBusy = false }

        var summaries = Array(participantTastes.values)
        if summaries.isEmpty, let uid = authService.currentUser?.uid {
            let local = BlendService.sanitizeTasteSummary(await recommendationBridge.localTasteProfile(), userId: uid)
            summaries = [local]
        }

        // Inject seed genres as lightweight guidance on copies of the taste summaries when configured.
        let seededSummaries: [SocialTasteSummary] = summaries.map { summary in
            guard !preferences.seedGenres.isEmpty else { return summary }
            var copy = summary
            for genre in preferences.seedGenres {
                copy.topGenres[genre] = max(copy.topGenres[genre] ?? 0, 1.0)
            }
            return copy
        }

        let excludedIds = rejectedTrackIds.union(rawRecommendations.map(\.recommendation.track.id))
        let requestedLimit = max(5, min(60, limit ?? preferences.targetQueueSize))

        let recommended = try await recommendationBridge.recommendTracks(
            for: seededSummaries,
            excluding: excludedIds,
            discoveryIntensity: preferences.discoveryIntensity,
            familiarityBalance: preferences.familiarityBalance,
            limit: requestedLimit
        )

        let discoveryTracks: [GroupDiscoveryTrack] = recommended.map { rec in
            GroupDiscoveryTrack(
                id: rec.track.id,
                recommendation: rec,
                votes: liveVotesByTrack[rec.track.id] ?? [:],
                playedAt: nil
            )
        }

        let encodedTracks = try Self.encodeRTDBObject(discoveryTracks)
        try await database.reference(withPath: Self.rootPath)
            .child(session.id)
            .child("recommendations")
            .setValue(encodedTracks)
        await diagnostics.recordRTDBWrite()

        self.rawRecommendations = discoveryTracks
        recomputeRankedTracks()
        return self.rankedTracks
    }

    /// Submits a positive (`.like`, `.save`) or negative (`.pass`) vote for a track in real time.
    public func vote(trackId: String, vote: GroupDiscoveryTrack.Vote) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard let session = activeSession else {
            throw SocialError.sessionNotFound("No active discovery session.")
        }
        let database = try bootstrap.database()

        let voteRef = database.reference(withPath: Self.rootPath)
            .child(session.id)
            .child("votes")
            .child(trackId)
            .child(user.uid)

        try await voteRef.setValue(vote.rawValue)
        await diagnostics.recordRTDBWrite()

        liveVotesByTrack[trackId, default: [:]][user.uid] = vote

        // If every active participant passed on the track, add it to rejectedTrackIds.
        let trackVotes = liveVotesByTrack[trackId] ?? [:]
        let activeCount = max(1, session.participantIds.count)
        let passCount = trackVotes.values.filter { $0 == .pass }.count
        if passCount >= activeCount {
            rejectedTrackIds.insert(trackId)
            _ = try? await database.reference(withPath: Self.rootPath)
                .child(session.id)
                .child("metadata/rejectedTrackIds")
                .setValue(Array(rejectedTrackIds))
            await diagnostics.recordRTDBWrite()
        }

        recomputeRankedTracks()
    }

    /// Records a skip signal on a track, marks it played, and immediately re-ranks the remaining queue.
    public func skipTrack(trackId: String) async throws {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard let session = activeSession else {
            throw SocialError.sessionNotFound("No active discovery session.")
        }
        let database = try bootstrap.database()

        let updatedSkipCount = skipCountsByTrack[trackId, default: 0] + 1
        skipCountsByTrack[trackId] = updatedSkipCount

        let sessionRef = database.reference(withPath: Self.rootPath).child(session.id)
        try await sessionRef.child("metadata/skipCounts/\(trackId)").setValue(updatedSkipCount)
        await diagnostics.recordRTDBWrite()

        if let idx = rawRecommendations.firstIndex(where: { $0.id == trackId || $0.recommendation.track.id == trackId }) {
            rawRecommendations[idx].playedAt = Date()
            let encoded = try Self.encodeRTDBObject(rawRecommendations)
            try await sessionRef.child("recommendations").setValue(encoded)
            await diagnostics.recordRTDBWrite()
        }

        recomputeRankedTracks()
    }

    // MARK: - Saving, Exporting, Recap & Solo Continuation

    /// Saves a single discovered track to the user's local library.
    public func saveTrack(_ track: SocialTrackRef) async throws {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        try await libraryBridge.addTracksToLibrary([track])
    }

    /// Saves all collectively approved tracks from the current session to the user's local library.
    @discardableResult
    public func saveApprovedTracks() async throws -> [SocialTrackRef] {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        let approved = GroupDiscoveryRanker.approvedTracks(from: rankedTracks)
        guard !approved.isEmpty else { return [] }
        try await libraryBridge.addTracksToLibrary(approved)
        return approved
    }

    /// Generates a local playlist from the session's collectively approved tracks via `SocialLibraryBridge`.
    @discardableResult
    public func exportDiscoveryPlaylist(title: String? = nil) async throws -> String {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        let approved = GroupDiscoveryRanker.approvedTracks(from: rankedTracks)
        guard !approved.isEmpty else {
            throw SocialError.invalidPayload("No collectively approved tracks are available to export yet.")
        }
        let playlistTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? title!
            : "\(activeSession?.title ?? "Group Discovery") Picks"
        return try await libraryBridge.createLocalPlaylist(
            title: playlistTitle,
            description: "Created from OpenTune Group Discovery",
            tracks: approved
        )
    }

    /// Computes a `GroupDiscoveryRecapDetails` snapshot for the current session.
    public func buildRecap() -> GroupDiscoveryRecapDetails? {
        guard var session = activeSession else { return nil }
        session.tracks = rankedTracks
        let recap = GroupDiscoveryRanker.buildRecap(
            session: session,
            participantTastes: participantTastes,
            seedGenres: preferences.seedGenres
        )
        self.latestRecap = recap
        return recap
    }

    /// Ends the active discovery session, persists the final `GroupDiscoveryRecap` in RTDB,
    /// and tears down live listeners.
    @discardableResult
    public func endSession() async throws -> GroupDiscoveryRecapDetails? {
        guard let session = activeSession else { return nil }
        let recapDetails = buildRecap()
        let database = try bootstrap.database()
        let sessionRef = database.reference(withPath: Self.rootPath).child(session.id)

        var updates: [String: Any] = [
            "isActive": false,
            "endedAt": Date().timeIntervalSince1970 * 1000.0,
        ]
        if let recap = recapDetails?.summary {
            updates["recap"] = try Self.encodeRTDBObject(recap)
        }
        try await sessionRef.child("metadata").updateChildValues(updates)
        await diagnostics.recordRTDBWrite()

        await leaveSession()
        return recapDetails
    }

    /// Leaves the current discovery session and tears down its RTDB observers.
    public func leaveSession() async {
        if let sessionId = activeSession?.id {
            await listenerRegistry.removeScope(Self.scopeKey(for: sessionId))
        }
        activeSession = nil
        participantTastes = [:]
        rawRecommendations = []
        liveVotesByTrack = [:]
        skipCountsByTrack = [:]
        rejectedTrackIds = []
        rankedTracks = []
    }

    /// Leaves the group session and returns an `IndividualDiscoveryContinuation` containing the
    /// approved tracks, remaining ranked queue, and preferences so the user can continue solo.
    /// Optionally queues the remaining tracks on `SocialPlaybackBridge`.
    public func continueIndividually(queueOnPlaybackBridge: Bool = false) async throws -> IndividualDiscoveryContinuation {
        guard let session = activeSession else {
            throw SocialError.sessionNotFound("No active discovery session to continue from.")
        }
        let approved = GroupDiscoveryRanker.approvedTracks(from: rankedTracks)
        let remaining = rankedTracks
            .filter { $0.playedAt == nil }
            .map(\.recommendation.track)

        let continuation = IndividualDiscoveryContinuation(
            sourceSessionId: session.id,
            preferences: preferences,
            approvedTracks: approved,
            remainingQueue: remaining
        )

        if queueOnPlaybackBridge, let playbackBridge, !remaining.isEmpty {
            try await playbackBridge.replaceQueue(remaining, startIndex: 0)
        }

        await leaveSession()
        return continuation
    }

    // MARK: - Private RTDB Observation & Helpers

    private static func scopeKey(for sessionId: String) -> String {
        "discovery:\(sessionId)"
    }

    private func observeSession(sessionId: String) async throws {
        let database = try bootstrap.database()
        let scope = Self.scopeKey(for: sessionId)
        await listenerRegistry.removeScope(scope)

        let sessionRef = database.reference(withPath: Self.rootPath).child(sessionId)

        let metadataRef = sessionRef.child("metadata")
        let metadataHandle = metadataRef.observe(.value) { [weak self] snapshot in
            guard let record: SessionMetadataRecord = Self.decodeRTDBObject(from: snapshot.value) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeSession = record.toSession(tracks: self.rankedTracks)
                self.preferences = GroupDiscoveryPreferences(
                    seedGenres: record.seedGenres,
                    discoveryIntensity: record.discoveryIntensity,
                    familiarityBalance: record.familiarityBalance,
                    targetQueueSize: record.targetQueueSize
                )
                self.rejectedTrackIds = Set(record.rejectedTrackIds)
                self.skipCountsByTrack = record.skipCounts
                self.recomputeRankedTracks()
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: metadataRef, handle: metadataHandle)

        let participantsRef = sessionRef.child("participants")
        let participantsHandle = participantsRef.observe(.value) { [weak self] snapshot in
            let decoded: [String: SocialTasteSummary] = Self.decodeRTDBObject(from: snapshot.value) ?? [:]
            Task { @MainActor [weak self] in
                self?.participantTastes = decoded
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: participantsRef, handle: participantsHandle)

        let recsRef = sessionRef.child("recommendations")
        let recsHandle = recsRef.observe(.value) { [weak self] snapshot in
            let decoded: [GroupDiscoveryTrack] = Self.decodeRTDBObject(from: snapshot.value) ?? []
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.rawRecommendations = decoded
                self.recomputeRankedTracks()
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: recsRef, handle: recsHandle)

        let votesRef = sessionRef.child("votes")
        let votesHandle = votesRef.observe(.value) { [weak self] snapshot in
            let rawMap: [String: [String: String]] = Self.decodeRTDBObject(from: snapshot.value) ?? [:]
            var parsed: [String: [String: GroupDiscoveryTrack.Vote]] = [:]
            for (trackId, userVotes) in rawMap {
                var trackMap: [String: GroupDiscoveryTrack.Vote] = [:]
                for (uid, rawVote) in userVotes {
                    if let v = GroupDiscoveryTrack.Vote(rawValue: rawVote) {
                        trackMap[uid] = v
                    }
                }
                parsed[trackId] = trackMap
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.liveVotesByTrack = parsed
                self.recomputeRankedTracks()
            }
        }
        await listenerRegistry.registerDatabaseObserver(scope: scope, reference: votesRef, handle: votesHandle)
    }

    private func writeLocalParticipantTaste(uid: String, sessionRef: DatabaseReference) async throws {
        let minimal: SocialTasteSummary
        if let recommendationBridge {
            let profile = await recommendationBridge.localTasteProfile()
            minimal = BlendService.sanitizeTasteSummary(profile, userId: uid)
        } else {
            minimal = SocialTasteSummary(userId: uid)
        }
        let encoded = try Self.encodeRTDBObject(minimal)
        try await sessionRef.child("participants").child(uid).setValue(encoded)
        await diagnostics.recordRTDBWrite()
        participantTastes[uid] = minimal
    }

    private func recomputeRankedTracks() {
        let merged: [GroupDiscoveryTrack] = rawRecommendations.map { item in
            var copy = item
            if let liveVotes = liveVotesByTrack[item.id] ?? liveVotesByTrack[item.recommendation.track.id] {
                copy.votes = liveVotes
            }
            return copy
        }
        let ranked = GroupDiscoveryRanker.rank(
            tracks: merged,
            skipCounts: skipCountsByTrack,
            rejectedTrackIds: rejectedTrackIds,
            participantIds: activeSession?.participantIds ?? Array(participantTastes.keys),
            config: rankingConfig
        )
        self.rankedTracks = ranked
        self.activeSession?.tracks = ranked
    }

    private static func encodeRTDBObject<T: Encodable>(_ value: T) throws -> Any {
        do {
            let data = try FirestoreCodableHelpers.makeJSONEncoder().encode(value)
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw SocialError.encodingError(error.localizedDescription)
        }
    }

    private nonisolated static func decodeRTDBObject<T: Decodable>(from rawValue: Any?) -> T? {
        guard let rawValue, !(rawValue is NSNull) else { return nil }
        guard JSONSerialization.isValidJSONObject(rawValue) else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: rawValue, options: []) else { return nil }
        return try? FirestoreCodableHelpers.makeJSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Internal RTDB Metadata Record

private struct SessionMetadataRecord: Codable, Sendable {
    var id: String
    var title: String
    var hostUserId: String
    var participantIds: [String]
    var seedGenres: [String]
    var discoveryIntensity: Double
    var familiarityBalance: Double
    var targetQueueSize: Int
    var isActive: Bool
    var recap: GroupDiscoveryRecap?
    var createdAt: Date
    var endedAt: Date?
    var rejectedTrackIds: [String]
    var skipCounts: [String: Int]

    init(
        session: GroupDiscoverySession,
        seedGenres: [String],
        targetQueueSize: Int,
        rejectedTrackIds: [String],
        skipCounts: [String: Int]
    ) {
        self.id = session.id
        self.title = session.title
        self.hostUserId = session.hostUserId
        self.participantIds = session.participantIds
        self.seedGenres = seedGenres
        self.discoveryIntensity = session.discoveryIntensity
        self.familiarityBalance = session.familiarityBalance
        self.targetQueueSize = targetQueueSize
        self.isActive = session.isActive
        self.recap = session.recap
        self.createdAt = session.createdAt
        self.endedAt = session.endedAt
        self.rejectedTrackIds = rejectedTrackIds
        self.skipCounts = skipCounts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.hostUserId = try c.decode(String.self, forKey: .hostUserId)
        self.participantIds = try c.decodeIfPresent([String].self, forKey: .participantIds) ?? []
        self.seedGenres = try c.decodeIfPresent([String].self, forKey: .seedGenres) ?? []
        self.discoveryIntensity = try c.decodeIfPresent(Double.self, forKey: .discoveryIntensity) ?? 0.5
        self.familiarityBalance = try c.decodeIfPresent(Double.self, forKey: .familiarityBalance) ?? 0.5
        self.targetQueueSize = try c.decodeIfPresent(Int.self, forKey: .targetQueueSize) ?? 25
        self.isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        self.recap = try c.decodeIfPresent(GroupDiscoveryRecap.self, forKey: .recap)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        self.rejectedTrackIds = try c.decodeIfPresent([String].self, forKey: .rejectedTrackIds) ?? []
        self.skipCounts = try c.decodeIfPresent([String: Int].self, forKey: .skipCounts) ?? [:]
    }

    func toSession(tracks: [GroupDiscoveryTrack]) -> GroupDiscoverySession {
        GroupDiscoverySession(
            id: id,
            title: title,
            hostUserId: hostUserId,
            participantIds: participantIds,
            discoveryIntensity: discoveryIntensity,
            familiarityBalance: familiarityBalance,
            tracks: tracks,
            isActive: isActive,
            recap: recap,
            createdAt: createdAt,
            endedAt: endedAt
        )
    }
}
