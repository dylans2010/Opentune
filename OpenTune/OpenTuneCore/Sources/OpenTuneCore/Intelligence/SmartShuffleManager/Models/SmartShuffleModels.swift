import Foundation

// MARK: - Origin

/// Where a candidate came from. Smart Shuffle keeps context songs, library
/// songs and external recommendations apart so a playlist shuffle never
/// silently adds music the user did not put there.
public enum SmartShuffleOrigin: String, Codable, Hashable, Sendable {
    case context
    case library
    case recommendation
    case rediscovery

    public var isExternal: Bool { self == .recommendation }
}

// MARK: - Audio

/// The audio characteristics Smart Shuffle may use. Every field is optional:
/// a recording that has never been analysed contributes no audio terms instead
/// of a guessed BPM or energy value.
public struct SmartShuffleAudio: Codable, Hashable, Sendable {
    public var bpm: Double?
    public var energy: Double?
    public var loudnessLUFS: Double?
    public var leadingSilence: Double?
    public var trailingSilence: Double?
    public var duration: Double?

    public init(
        bpm: Double? = nil,
        energy: Double? = nil,
        loudnessLUFS: Double? = nil,
        leadingSilence: Double? = nil,
        trailingSilence: Double? = nil,
        duration: Double? = nil
    ) {
        self.bpm = bpm
        self.energy = energy.map { min(max($0, 0), 1) }
        self.loudnessLUFS = loudnessLUFS
        self.leadingSilence = leadingSilence
        self.trailingSilence = trailingSilence
        self.duration = duration
    }

    /// Copies only measured values from a real analysis result.
    public init(_ analysis: TrackAudioAnalysis) {
        self.init(
            bpm: analysis.tempoBPM,
            energy: analysis.energy,
            loudnessLUFS: analysis.integratedLoudnessLUFS,
            leadingSilence: analysis.leadingSilence,
            trailingSilence: analysis.trailingSilence,
            duration: analysis.durationSeconds
        )
    }

    public var hasEnergy: Bool { energy != nil }
    public var hasTempo: Bool { (bpm ?? 0) > 0 }
}

// MARK: - Signals

/// Real per-candidate signals. A `nil` optional means "unknown"; no component
/// substitutes a fabricated value for it.
public struct SmartShuffleSignals: Codable, Hashable, Sendable {
    public var memoryPreference: Double?
    public var recommendationScore: Double?
    public var recommendationConfidence: Double
    public var plays: Int
    public var completions: Int
    public var skips: Int
    public var listenedMs: Int64
    public var repeats: Int
    public var lateNightPlays: Int
    public var rediscoveredAt: Date?
    public var lastPlayedAt: Date?
    public var lastSkippedAt: Date?
    public var firstPlayedAt: Date?
    public var feedback: Int
    public var isLiked: Bool
    public var isDownloaded: Bool
    public var addedAt: Date?
    public var audio: SmartShuffleAudio?

    public init(
        memoryPreference: Double? = nil,
        recommendationScore: Double? = nil,
        recommendationConfidence: Double = 0,
        plays: Int = 0,
        completions: Int = 0,
        skips: Int = 0,
        listenedMs: Int64 = 0,
        repeats: Int = 0,
        lateNightPlays: Int = 0,
        rediscoveredAt: Date? = nil,
        lastPlayedAt: Date? = nil,
        lastSkippedAt: Date? = nil,
        firstPlayedAt: Date? = nil,
        feedback: Int = 0,
        isLiked: Bool = false,
        isDownloaded: Bool = false,
        addedAt: Date? = nil,
        audio: SmartShuffleAudio? = nil
    ) {
        self.memoryPreference = memoryPreference
        self.recommendationScore = recommendationScore
        self.recommendationConfidence = min(max(recommendationConfidence, 0), 1)
        self.plays = plays
        self.completions = completions
        self.skips = skips
        self.listenedMs = listenedMs
        self.repeats = repeats
        self.lateNightPlays = lateNightPlays
        self.rediscoveredAt = rediscoveredAt
        self.lastPlayedAt = lastPlayedAt
        self.lastSkippedAt = lastSkippedAt
        self.firstPlayedAt = firstPlayedAt
        self.feedback = max(-1, min(1, feedback))
        self.isLiked = isLiked
        self.isDownloaded = isDownloaded
        self.addedAt = addedAt
        self.audio = audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            memoryPreference: try c.decodeIfPresent(Double.self, forKey: .memoryPreference),
            recommendationScore: try c.decodeIfPresent(Double.self, forKey: .recommendationScore),
            recommendationConfidence: try c.decodeIfPresent(Double.self, forKey: .recommendationConfidence) ?? 0,
            plays: try c.decodeIfPresent(Int.self, forKey: .plays) ?? 0,
            completions: try c.decodeIfPresent(Int.self, forKey: .completions) ?? 0,
            skips: try c.decodeIfPresent(Int.self, forKey: .skips) ?? 0,
            listenedMs: try c.decodeIfPresent(Int64.self, forKey: .listenedMs) ?? 0,
            repeats: try c.decodeIfPresent(Int.self, forKey: .repeats) ?? 0,
            lateNightPlays: try c.decodeIfPresent(Int.self, forKey: .lateNightPlays) ?? 0,
            rediscoveredAt: try c.decodeIfPresent(Date.self, forKey: .rediscoveredAt),
            lastPlayedAt: try c.decodeIfPresent(Date.self, forKey: .lastPlayedAt),
            lastSkippedAt: try c.decodeIfPresent(Date.self, forKey: .lastSkippedAt),
            firstPlayedAt: try c.decodeIfPresent(Date.self, forKey: .firstPlayedAt),
            feedback: try c.decodeIfPresent(Int.self, forKey: .feedback) ?? 0,
            isLiked: try c.decodeIfPresent(Bool.self, forKey: .isLiked) ?? false,
            isDownloaded: try c.decodeIfPresent(Bool.self, forKey: .isDownloaded) ?? false,
            addedAt: try c.decodeIfPresent(Date.self, forKey: .addedAt),
            audio: try c.decodeIfPresent(SmartShuffleAudio.self, forKey: .audio)
        )
    }

    /// Real listening history volume, used to judge how much a personalization
    /// score can be trusted.
    public var historyCount: Int { plays + skips }

    public var familiarity: Double {
        min(1, (Double(plays) + Double(completions) * 0.5) / 8)
    }

    public var completionRate: Double {
        plays == 0 ? 0 : Double(completions) / Double(plays)
    }

    public var skipRate: Double {
        let total = plays + skips
        return total == 0 ? 0 : Double(skips) / Double(total)
    }

    public var lateNightShare: Double {
        guard plays >= 3 else { return 0 }
        return Double(lateNightPlays) / Double(plays)
    }

    public func averageListenFraction(durationMs: Int64) -> Double? {
        guard plays > 0, durationMs > 0, listenedMs > 0 else { return nil }
        return min(1, Double(listenedMs) / (Double(plays) * Double(durationMs)))
    }

    public static func from(
        _ song: Song,
        memory: MusicMemorySnapshot,
        now: Date,
        isDownloaded: Bool = false,
        recommendationScore: Double? = nil,
        recommendationConfidence: Double = 0,
        addedAt: Date? = nil,
        audio: TrackAudioAnalysis? = nil,
        libraryPlays: Int? = nil,
        libraryLiked: Bool = false
    ) -> SmartShuffleSignals {
        let track = memory.isEnabled ? memory.tracks[song.videoId] : nil
        let plays: Int
        let completions: Int
        let skips: Int
        let isLiked: Bool
        if let track {
            plays = track.plays
            completions = track.completions
            skips = track.skips
            isLiked = track.isLiked
        } else {
            plays = libraryPlays ?? 0
            completions = 0
            skips = 0
            isLiked = libraryLiked
        }
        return SmartShuffleSignals(
            memoryPreference: memory.isEnabled ? memory.preference(for: song, now: now) : nil,
            recommendationScore: recommendationScore,
            recommendationConfidence: recommendationConfidence,
            plays: plays,
            completions: completions,
            skips: skips,
            listenedMs: track?.listenedMs ?? 0,
            repeats: track?.repeats ?? 0,
            lateNightPlays: track?.lateNightPlays ?? 0,
            rediscoveredAt: track?.rediscoveredAt,
            lastPlayedAt: track?.lastPlayedAt,
            lastSkippedAt: track?.lastSkippedAt,
            firstPlayedAt: track?.firstPlayedAt,
            feedback: track?.feedback ?? 0,
            isLiked: isLiked,
            isDownloaded: isDownloaded,
            addedAt: addedAt,
            audio: audio.map(SmartShuffleAudio.init)
        )
    }
}

// MARK: - Candidate

public struct SmartShuffleCandidate: Identifiable, Hashable, Sendable {
    public var song: Song
    public var origin: SmartShuffleOrigin
    public var signals: SmartShuffleSignals

    public var id: String { song.videoId }

    public init(song: Song, origin: SmartShuffleOrigin, signals: SmartShuffleSignals) {
        self.song = song
        self.origin = origin
        self.signals = signals
    }
}

// MARK: - Context

public enum SmartShufflePlaybackSource: String, Codable, Hashable, Sendable {
    case library
    case playlist
    case album
    case artist
    case favorites
    case search
    case mix
    case radio
    case station
    case recentlyPlayed
    case downloads
    case other
}

public struct SmartShuffleContext: Codable, Hashable, Sendable {
    public var source: SmartShufflePlaybackSource
    public var playlistName: String?
    public var hour: Int
    public var weekday: Int
    public var isOffline: Bool
    public var contextArtistKeys: Set<String>
    public var contextGenreKeys: Set<String>
    /// Every song of the list the user actually chose to shuffle. Used by the
    /// playlist-only rule and to tell original entries from recommendations.
    public var contextVideoIds: Set<String>
    public var downloadedIds: Set<String>
    public var unavailableIds: Set<String>

    public init(
        source: SmartShufflePlaybackSource = .library,
        playlistName: String? = nil,
        hour: Int = Calendar.current.component(.hour, from: Date()),
        weekday: Int = Calendar.current.component(.weekday, from: Date()) - 1,
        isOffline: Bool = false,
        contextArtistKeys: Set<String> = [],
        contextGenreKeys: Set<String> = [],
        contextVideoIds: Set<String> = [],
        downloadedIds: Set<String> = [],
        unavailableIds: Set<String> = []
    ) {
        self.source = source
        self.playlistName = playlistName
        self.hour = min(max(hour, 0), 23)
        self.weekday = min(max(weekday, 0), 6)
        self.isOffline = isOffline
        self.contextArtistKeys = contextArtistKeys
        self.contextGenreKeys = contextGenreKeys
        self.contextVideoIds = contextVideoIds
        self.downloadedIds = downloadedIds
        self.unavailableIds = unavailableIds
    }

    public func isInPlaybackContext(_ song: Song) -> Bool {
        contextVideoIds.isEmpty || contextVideoIds.contains(song.videoId)
    }
}

// MARK: - Session

/// One Smart Shuffle listening session. Everything here is derived from real
/// playback events; nothing is pre-seeded with a fictional profile.
public struct SmartShuffleSession: Codable, Equatable, Sendable {
    public static let maxRememberedSongs = 200

    public var startedAt: Date?
    public var lastActivityAt: Date?
    public var playedSongIds: [String]
    public var playedArtistKeys: [String]
    public var playedGenreKeys: [String]
    public var completedArtistKeys: [String]
    public var completedGenreKeys: [String]
    public var skippedSongIds: Set<String>
    public var rejectedSongIds: Set<String>
    public var completedCount: Int
    public var skipCount: Int
    public var energyTotal: Double
    public var energySamples: Int
    public var familiarityBias: Double
    public var tracksPlayed: Int

    public static let idle = SmartShuffleSession()

    public init(
        startedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        playedSongIds: [String] = [],
        playedArtistKeys: [String] = [],
        playedGenreKeys: [String] = [],
        completedArtistKeys: [String] = [],
        completedGenreKeys: [String] = [],
        skippedSongIds: Set<String> = [],
        rejectedSongIds: Set<String> = [],
        completedCount: Int = 0,
        skipCount: Int = 0,
        energyTotal: Double = 0,
        energySamples: Int = 0,
        familiarityBias: Double = 0,
        tracksPlayed: Int = 0
    ) {
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.playedSongIds = playedSongIds
        self.playedArtistKeys = playedArtistKeys
        self.playedGenreKeys = playedGenreKeys
        self.completedArtistKeys = completedArtistKeys
        self.completedGenreKeys = completedGenreKeys
        self.skippedSongIds = skippedSongIds
        self.rejectedSongIds = rejectedSongIds
        self.completedCount = completedCount
        self.skipCount = skipCount
        self.energyTotal = energyTotal
        self.energySamples = energySamples
        self.familiarityBias = familiarityBias
        self.tracksPlayed = tracksPlayed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            startedAt: try c.decodeIfPresent(Date.self, forKey: .startedAt),
            lastActivityAt: try c.decodeIfPresent(Date.self, forKey: .lastActivityAt),
            playedSongIds: try c.decodeIfPresent([String].self, forKey: .playedSongIds) ?? [],
            playedArtistKeys: try c.decodeIfPresent([String].self, forKey: .playedArtistKeys) ?? [],
            playedGenreKeys: try c.decodeIfPresent([String].self, forKey: .playedGenreKeys) ?? [],
            completedArtistKeys: try c.decodeIfPresent([String].self, forKey: .completedArtistKeys) ?? [],
            completedGenreKeys: try c.decodeIfPresent([String].self, forKey: .completedGenreKeys) ?? [],
            skippedSongIds: try c.decodeIfPresent(Set<String>.self, forKey: .skippedSongIds) ?? [],
            rejectedSongIds: try c.decodeIfPresent(Set<String>.self, forKey: .rejectedSongIds) ?? [],
            completedCount: try c.decodeIfPresent(Int.self, forKey: .completedCount) ?? 0,
            skipCount: try c.decodeIfPresent(Int.self, forKey: .skipCount) ?? 0,
            energyTotal: try c.decodeIfPresent(Double.self, forKey: .energyTotal) ?? 0,
            energySamples: try c.decodeIfPresent(Int.self, forKey: .energySamples) ?? 0,
            familiarityBias: try c.decodeIfPresent(Double.self, forKey: .familiarityBias) ?? 0,
            tracksPlayed: try c.decodeIfPresent(Int.self, forKey: .tracksPlayed) ?? 0
        )
    }

    public var isActive: Bool { startedAt != nil }

    public var averageEnergy: Double? {
        energySamples > 0 ? energyTotal / Double(energySamples) : nil
    }

    public var recentArtistKeys: [String] { Array(playedArtistKeys.suffix(6)) }
    public var recentGenreKeys: [String] { Array(playedGenreKeys.suffix(6)) }

    public var recentCompletedArtistKeys: [String] { Array(completedArtistKeys.suffix(6)) }
    public var recentCompletedGenreKeys: [String] { Array(completedGenreKeys.suffix(6)) }

    public func playedRecently(_ videoId: String) -> Bool {
        playedSongIds.suffix(40).contains(videoId)
    }

    public mutating func begin(at date: Date) {
        self = SmartShuffleSession(startedAt: date, lastActivityAt: date)
    }

    /// Ends the session, keeping nothing that describes the listener beyond
    /// this sitting. Account-level learning lives in Music Memory and
    /// RecommendationKit, not here.
    public mutating func end() {
        self = .idle
    }

    public mutating func recordPlayback(
        song: Song,
        energy: Double?,
        at date: Date
    ) {
        if startedAt == nil { begin(at: date) }
        lastActivityAt = date
        playedSongIds.append(song.videoId)
        if playedSongIds.count > Self.maxRememberedSongs {
            playedSongIds.removeFirst(playedSongIds.count - Self.maxRememberedSongs)
        }
        playedArtistKeys.append(MusicMemorySnapshot.artistKey(for: song))
        if let genre = song.genre, !genre.isEmpty {
            playedGenreKeys.append(MusicMemorySnapshot.key(genre))
        }
        if playedArtistKeys.count > Self.maxRememberedSongs {
            playedArtistKeys.removeFirst(playedArtistKeys.count - Self.maxRememberedSongs)
        }
        if playedGenreKeys.count > Self.maxRememberedSongs {
            playedGenreKeys.removeFirst(playedGenreKeys.count - Self.maxRememberedSongs)
        }
        tracksPlayed += 1
        if let energy, energy.isFinite {
            energyTotal += min(max(energy, 0), 1)
            energySamples += 1
        }
    }

    /// The session adapts slowly: one skip never flips the listener's taste,
    /// but a run of skips should make the next picks safer while a run of
    /// completions can open the session up.
    public mutating func recordSkip(early: Bool, adaptation: Double) {
        skipCount += 1
        familiarityBias = min(0.25, familiarityBias + (early ? 0.06 : 0.03) * adaptation)
    }

    public mutating func recordCompletion(adaptation: Double) {
        completedCount += 1
        familiarityBias = max(-0.2, familiarityBias - 0.015 * adaptation)
    }

    public mutating func recordCompletedSong(_ song: Song) {
        completedArtistKeys.append(MusicMemorySnapshot.artistKey(for: song))
        if let genre = song.genre, !genre.isEmpty {
            completedGenreKeys.append(MusicMemorySnapshot.key(genre))
        }
        if completedArtistKeys.count > Self.maxRememberedSongs {
            completedArtistKeys.removeFirst(completedArtistKeys.count - Self.maxRememberedSongs)
        }
        if completedGenreKeys.count > Self.maxRememberedSongs {
            completedGenreKeys.removeFirst(completedGenreKeys.count - Self.maxRememberedSongs)
        }
    }
}

// MARK: - Request

public struct SmartShuffleRequest: Sendable {
    public var current: Song?
    public var candidates: [SmartShuffleCandidate]
    public var preferences: SmartShufflePreferences
    public var session: SmartShuffleSession
    public var context: SmartShuffleContext
    public var learned: SmartShuffleLearnedState
    public var now: Date
    public var seed: UInt64
    public var alreadyQueued: Set<String>
    /// Time-of-day affinity computed by the caller from the real Music Memory
    /// snapshot. `nil` means "no history to judge", which scores neutral.
    public var contextTimeAffinity: Double?
    public var discoveryRate: Double?

    public init(
        current: Song?,
        candidates: [SmartShuffleCandidate],
        preferences: SmartShufflePreferences,
        session: SmartShuffleSession,
        context: SmartShuffleContext,
        learned: SmartShuffleLearnedState = .empty,
        now: Date = Date(),
        seed: UInt64 = UInt64.random(in: 1...UInt64.max),
        alreadyQueued: Set<String> = [],
        contextTimeAffinity: Double? = nil,
        discoveryRate: Double? = nil
    ) {
        self.current = current
        self.candidates = candidates
        self.preferences = preferences
        self.session = session
        self.context = context
        self.learned = learned
        self.now = now
        self.seed = seed
        self.alreadyQueued = alreadyQueued
        self.contextTimeAffinity = contextTimeAffinity
        self.discoveryRate = discoveryRate
    }
}

// MARK: - Score

public struct SmartShuffleScoreBreakdown: Hashable, Sendable {
    public var personalization: Double
    public var engagement: Double
    public var discoveryFit: Double
    public var context: Double
    public var audio: Double?
    public var transition: Double?
    public var rediscovery: Double
    public var freshness: Double?
    public var repetitionPenalty: Double
    public var diversityPenalty: Double
    public var exploration: Double
    public var total: Double

    public init(
        personalization: Double = 0,
        engagement: Double = 0,
        discoveryFit: Double = 0,
        context: Double = 0,
        audio: Double? = nil,
        transition: Double? = nil,
        rediscovery: Double = 0,
        freshness: Double? = nil,
        repetitionPenalty: Double = 0,
        diversityPenalty: Double = 0,
        exploration: Double = 0,
        total: Double = 0
    ) {
        self.personalization = personalization
        self.engagement = engagement
        self.discoveryFit = discoveryFit
        self.context = context
        self.audio = audio
        self.transition = transition
        self.rediscovery = rediscovery
        self.freshness = freshness
        self.repetitionPenalty = repetitionPenalty
        self.diversityPenalty = diversityPenalty
        self.exploration = exploration
        self.total = total
    }
}

public struct SmartShuffleRankedCandidate: Sendable {
    public var candidate: SmartShuffleCandidate
    public var score: SmartShuffleScoreBreakdown
    public var reasons: [String]

    public init(candidate: SmartShuffleCandidate, score: SmartShuffleScoreBreakdown, reasons: [String]) {
        self.candidate = candidate
        self.score = score
        self.reasons = reasons
    }
}

public struct SmartShuffleResult: Sendable {
    public var songs: [Song]
    public var ranked: [SmartShuffleRankedCandidate]
    public var excludedCount: Int
    public var coldStart: Bool

    public init(songs: [Song], ranked: [SmartShuffleRankedCandidate], excludedCount: Int, coldStart: Bool) {
        self.songs = songs
        self.ranked = ranked
        self.excludedCount = excludedCount
        self.coldStart = coldStart
    }
}
