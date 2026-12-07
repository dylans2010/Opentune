import Foundation

/// The scoring pipeline: eligibility, personalized and contextual scoring,
/// audio/transition terms, repetition penalties, controlled exploration and
/// finally diversity scheduling. Every term is normalized to 0...1 and a
/// component with no real data is removed from the weighted average.
public enum SmartShuffleRankingPipeline {
    public static func rank(_ request: SmartShuffleRequest) -> SmartShuffleResult {
        let preferences = request.preferences.normalized(for: request.context)
        let weights = SmartShuffleWeights.forPreferences(preferences)
        let timeAffinity = request.contextTimeAffinity ?? 0.5

        var excluded = 0
        var historyVolume = 0
        var bestByKey: [String: SmartShuffleRankedCandidate] = [:]
        let bounded = request.candidates.prefix(SmartShuffleConfiguration.maximumCandidatePool)

        for candidate in bounded {
            historyVolume += candidate.signals.historyCount
            guard isEligible(candidate, request: request, preferences: preferences) else {
                excluded += 1
                continue
            }
            let ranked = score(candidate, request: request, preferences: preferences, weights: weights, timeAffinity: timeAffinity)
            let key = recordingKey(candidate.song)
            if let existing = bestByKey[key] {
                if ranked.score.total > existing.score.total { bestByKey[key] = ranked }
            } else {
                bestByKey[key] = ranked
            }
        }

        var ranked = bestByKey.values.sorted {
            if abs($0.score.total - $1.score.total) > 1e-9 { return $0.score.total > $1.score.total }
            return $0.candidate.song.videoId < $1.candidate.song.videoId
        }
        let coldStart = historyVolume < SmartShuffleConfiguration.coldStartPlayThreshold
        ranked = SmartShuffleExploration.apply(
            ranked,
            seed: request.seed,
            preferences: preferences,
            session: request.session,
            coldStart: coldStart
        )
        let scheduled = SmartShuffleDiversityScheduler.schedule(ranked, request: request, preferences: preferences)
        return SmartShuffleResult(
            songs: scheduled.map(\.candidate.song),
            ranked: scheduled,
            excludedCount: excluded,
            coldStart: coldStart
        )
    }

    // MARK: Eligibility

    private static func isEligible(
        _ candidate: SmartShuffleCandidate,
        request: SmartShuffleRequest,
        preferences: SmartShufflePreferences
    ) -> Bool {
        let song = candidate.song
        let context = request.context
        if song.videoId.isEmpty { return false }
        if context.unavailableIds.contains(song.videoId) { return false }
        if !preferences.allowExplicit, song.isExplicit == true { return false }

        let available = candidate.signals.isDownloaded || song.isLocalTrack
        if context.isOffline, !available { return false }
        if preferences.offlineOnly, !available { return false }

        if candidate.origin.isExternal {
            // External songs are an explicit opt-in and never enter a playlist
            // the user asked to keep intact.
            if !preferences.allowExternalDiscovery { return false }
            if preferences.playlistOnly { return false }
        }
        if preferences.playlistOnly,
           (context.source == .playlist || context.source == .album || context.source == .artist),
           !context.isInPlaybackContext(song) {
            return false
        }
        return true
    }

    // MARK: Scoring

    private static func score(
        _ candidate: SmartShuffleCandidate,
        request: SmartShuffleRequest,
        preferences: SmartShufflePreferences,
        weights: SmartShuffleWeights,
        timeAffinity: Double
    ) -> SmartShuffleRankedCandidate {
        var reasons: [String] = []
        let personal = SmartShufflePersonalization.score(candidate, request: request)
        if personal.isColdStart, candidate.signals.historyCount == 0 {
            reasons.append("New to your listening history")
        }
        if candidate.signals.isLiked, candidate.signals.historyCount == 0 {
            reasons.append("Liked, not yet played in a shuffle")
        }

        let discoveryFit = SmartShufflePersonalization.discoveryFit(candidate, discovery: effectiveDiscovery(preferences, request: request))
        let context = SmartShuffleContextAnalysis.score(candidate, request: request, timeAffinity: timeAffinity)
        let rediscovery = SmartShufflePersonalization.rediscovery(candidate, now: request.now)
        let freshness = SmartShufflePersonalization.freshness(candidate, now: request.now)
        let audio = SmartShuffleAudioCompatibility.score(
            candidate,
            current: request.currentCandidate,
            session: request.session
        )
        let transition = SmartShuffleAudioCompatibility.transition(
            candidate,
            current: request.currentCandidate,
            preferences: preferences
        )
        let penalty = SmartShuffleRepetitionPrevention.penalty(candidate, request: request)
        let concentration = concentrationPenalty(candidate, session: request.session)
        let exploration = SmartShuffleExploration.noise(seed: request.seed, id: candidate.song.videoId)

        if penalty > 0.7 { reasons.append("Played or skipped recently") }
        if rediscovery > 0.55 { reasons.append("Rediscovered from your library") }
        if candidate.origin == .recommendation { reasons.append("Related to your current listening") }

        var numerator = weights.personalization * personal.score
            + weights.discoveryFit * discoveryFit
            + weights.context * context
            + weights.rediscovery * rediscovery
        var denominator = weights.personalization + weights.discoveryFit + weights.context + weights.rediscovery

        if let freshness {
            numerator += weights.freshness * freshness
            denominator += weights.freshness
        }
        if let audio {
            numerator += weights.audio * audio
            denominator += weights.audio
        }
        if let transition, preferences.transitionCompatibility > 0 {
            numerator += weights.transition * transition
            denominator += weights.transition
        }

        let base = denominator > 0 ? numerator / denominator : 0.5
        let total = base
            - weights.repetition * penalty
            - weights.diversity * concentration
            + weights.exploration * (exploration - 0.5) * 2

        let breakdown = SmartShuffleScoreBreakdown(
            personalization: personal.score,
            engagement: personal.engagement,
            discoveryFit: discoveryFit,
            context: context,
            audio: audio,
            transition: transition,
            rediscovery: rediscovery,
            freshness: freshness,
            repetitionPenalty: penalty,
            diversityPenalty: concentration,
            exploration: exploration,
            total: total
        )
        return SmartShuffleRankedCandidate(candidate: candidate, score: breakdown, reasons: reasons)
    }

    /// Session adaptation: the opening of a sitting leans slightly familiar and
    /// opens up after completions, while early skips pull it back to comfort.
    static func effectiveDiscovery(_ preferences: SmartShufflePreferences, request: SmartShuffleRequest) -> Double {
        var discovery = preferences.discovery
        if preferences.sessionAdaptation > 0 {
            let bias = request.session.familiarityBias * preferences.sessionAdaptation
            discovery = (discovery - bias).clamped01
        }
        if let measured = request.discoveryRate {
            discovery = (discovery * 0.85 + measured.clamped01 * 0.15).clamped01
        }
        return discovery
    }

    private static func concentrationPenalty(_ candidate: SmartShuffleCandidate, session: SmartShuffleSession) -> Double {
        guard session.tracksPlayed >= 4 else { return 0 }
        let artist = MusicMemorySnapshot.artistKey(for: candidate.song)
        let artists = Array(session.playedArtistKeys.suffix(12))
        guard !artists.isEmpty else { return 0 }
        let artistShare = Double(artists.filter { $0 == artist }.count) / Double(artists.count)
        var penalty = 0.0
        if artistShare > SmartShuffleConfiguration.maxArtistShare {
            penalty += min(0.3, (artistShare - SmartShuffleConfiguration.maxArtistShare) * 1.5)
        }
        if let genre = candidate.song.genre, !genre.isEmpty {
            let key = MusicMemorySnapshot.key(genre)
            let genres = Array(session.playedGenreKeys.suffix(12))
            if !genres.isEmpty {
                let share = Double(genres.filter { $0 == key }.count) / Double(genres.count)
                if share > SmartShuffleConfiguration.maxGenreShare {
                    penalty += min(0.2, (share - SmartShuffleConfiguration.maxGenreShare) * 1.2)
                }
            }
        }
        return penalty.clamped01
    }

    /// Same-recording key, so a duplicate entry and an alternate copy collapse
    /// to the best-scoring one before the queue is built.
    static func recordingKey(_ song: Song) -> String {
        LibraryDuplicates.key(for: song)
    }
}

// MARK: - Request helpers

public extension SmartShuffleRequest {
    /// A one-line description of what the queue is built from, used in
    /// diagnostics and never shown as a fabricated reason.
    var summary: String {
        "\(candidates.count) candidates, \(context.source.rawValue)"
    }
}

extension SmartShuffleRequest {
    var currentCandidate: SmartShuffleCandidate? {
        guard let current else { return nil }
        return candidates.first { $0.song.videoId == current.videoId }
    }
}
