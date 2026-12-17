import Foundation

/// Normalised, request-adaptive ranking. Components are each 0...1 and weights
/// shift with the intent: artist-bound requests weight credit accuracy
/// heavily, discovery requests down-weight familiarity, mood requests up-weight
/// semantic compatibility. Ineligible candidates never reach this stage — but
/// the ranker also refuses to score a candidate carrying rejection reasons.
public struct MIERankingEngine: Sendable {
    public struct Weights: Hashable, Sendable {
        public var semanticRelevance: Double
        public var artistAccuracy: Double
        public var musicalSimilarity: Double
        public var moodCompatibility: Double
        public var personalAffinity: Double
        public var discoveryValue: Double
        public var familiarity: Double
        public var metadataConfidence: Double
        public var availability: Double
        public var transitionCompatibility: Double
        public var repetitionPenalty: Double

        public static let `default` = Weights(
            semanticRelevance: 0.22,
            artistAccuracy: 0.18,
            musicalSimilarity: 0.12,
            moodCompatibility: 0.12,
            personalAffinity: 0.1,
            discoveryValue: 0.08,
            familiarity: 0.04,
            metadataConfidence: 0.06,
            availability: 0.04,
            transitionCompatibility: 0.02,
            repetitionPenalty: 0.02
        )
    }

    public var intent: MIEGenerationIntent
    public var context: MIEListeningContext
    public var seeds: [Song]
    public var weights: Weights

    public init(intent: MIEGenerationIntent, context: MIEListeningContext, seeds: [Song] = []) {
        self.intent = intent
        self.context = context
        self.seeds = seeds
        self.weights = Self.weights(for: intent)
    }

    /// Dynamic weight selection based on the request shape.
    public static func weights(for intent: MIEGenerationIntent) -> Weights {
        var w = Weights.default
        if intent.hasArtistConstraints {
            w.artistAccuracy = 0.34
            w.semanticRelevance = 0.16
        }
        switch intent.discoveryPreference {
        case .newDiscovery, .deepCuts:
            w.discoveryValue = 0.22
            w.familiarity = -0.04
            w.personalAffinity = 0.08
        case .favorites:
            w.personalAffinity = 0.24
            w.familiarity = 0.14
            w.discoveryValue = 0.02
        case .trending:
            w.discoveryValue = 0.14
            w.familiarity = 0.08
        case .balanced:
            break
        }
        if !intent.moods.isEmpty || intent.energyArc != nil {
            w.moodCompatibility = 0.22
            w.semanticRelevance = 0.18
        }
        if intent.scope == .libraryOnly {
            w.discoveryValue = 0
            w.personalAffinity = 0.16
        }
        if intent.similarityReferences.isEmpty == false || intent.seedSongTitle != nil {
            w.musicalSimilarity = 0.26
        }
        return w
    }

    /// Scores eligible candidates. Candidates with rejection reasons score 0
    /// and sort last — validation remains the gate, ranking never rescues them.
    public func rank(_ candidates: [MIECandidate]) -> [MIECandidate] {
        let recentSet = Set(context.recentVideoIds)
        let recentArtists = Set(context.recentArtistNames.map { MIENameMatcher.normalize($0) })
        return candidates.map { candidate in
            var scored = candidate
            guard candidate.isEligible else {
                scored.score = 0
                scored.componentScores = ["rejected": 0]
                return scored
            }
            let song = candidate.song
            var components: [String: Double] = [:]

            components["semanticRelevance"] = semanticRelevance(song)
            components["artistAccuracy"] = artistAccuracy(song)
            components["musicalSimilarity"] = musicalSimilarity(song)
            components["moodCompatibility"] = moodCompatibility(song)
            components["metadataConfidence"] = metadataConfidence(song)
            components["availability"] = availability(song)
            components["discoveryValue"] = discoveryValue(song, recentSet: recentSet)
            components["familiarity"] = familiarity(song, recentSet: recentSet)
            components["repetitionPenalty"] = repetitionPenalty(song, recentSet: recentSet, recentArtists: recentArtists)
            components["transitionCompatibility"] = 0.5 // refined by the sequence optimizer

            var total = 0.0
            total += weights.semanticRelevance * components["semanticRelevance"]!
            total += weights.artistAccuracy * components["artistAccuracy"]!
            total += weights.musicalSimilarity * components["musicalSimilarity"]!
            total += weights.moodCompatibility * components["moodCompatibility"]!
            total += weights.metadataConfidence * components["metadataConfidence"]!
            total += weights.availability * components["availability"]!
            total += weights.discoveryValue * components["discoveryValue"]!
            total += weights.familiarity * components["familiarity"]!
            total += weights.personalAffinity * (candidate.componentScores["personalAffinity"] ?? 0.5)
            total += weights.transitionCompatibility * components["transitionCompatibility"]!
            total += weights.repetitionPenalty * (1 - components["repetitionPenalty"]!)

            scored.score = min(1, max(0, total))
            scored.componentScores = components
            return scored
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.song.videoId < rhs.song.videoId
        }
    }

    // MARK: - Components

    private func semanticRelevance(_ song: Song) -> Double {
        var score = 0.0
        var weight = 0.0
        let fields = [song.title, song.artist, song.albumName ?? "", song.genre ?? ""]
        // Intent descriptor overlap.
        for descriptor in intent.descriptors.prefix(10) {
            weight += 1
            if fields.contains(where: { $0.lowercased().contains(descriptor) }) { score += 1 }
        }
        // Lexical intent terms.
        for term in intent.moods + intent.genres + intent.activities + intent.languages {
            weight += 1
            let canonical = MIELexicon.moods[term] ?? MIELexicon.genres[term] ?? term
            if MIESemanticAnalyzer.songMatchesMood(song, mood: canonical)
                || MIESemanticAnalyzer.songMatchesGenre(song, genre: canonical)
                || fields.contains(where: { $0.lowercased().contains(term.lowercased()) }) {
                score += 1
            }
        }
        guard weight > 0 else { return 0.5 }
        return min(1, score / weight)
    }

    private func artistAccuracy(_ song: Song) -> Double {
        guard intent.hasArtistConstraints else { return 0.5 }
        let analysis = MIENameMatcher.analyze(song)
        var matched = 0
        var total = 0
        for requirement in intent.artistRequirements where requirement.mode != .similarToArtist && requirement.mode != .inspiredByArtist {
            total += 1
            let pos = MIENameMatcher.position(of: requirement.name, in: analysis, browseId: requirement.browseId)
            switch requirement.mode {
            case .requiredArtist, .collaboratorDiscovery, .anyRequestedArtist, .allRequestedArtists:
                if pos != nil { matched += 1 }
            case .primaryArtistOnly:
                if pos == .primary { matched += 1 }
            case .soloArtistOnly:
                if pos != nil && analysis.all.count == 1 { matched += 1 }
            case .featuredArtistOnly:
                if pos == .featured { matched += 1 }
            default:
                break
            }
        }
        for excluded in intent.excludedArtistNames {
            total += 1
            if MIENameMatcher.position(of: excluded, in: analysis) == nil { matched += 1 }
        }
        guard total > 0 else { return 0.5 }
        return Double(matched) / Double(total)
    }

    private func musicalSimilarity(_ song: Song) -> Double {
        guard !seeds.isEmpty else { return 0.5 }
        var best = 0.0
        let songGenre = song.genre.map { MIENameMatcher.normalize($0) } ?? ""
        let songArtist = MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist(song.artist))
        let songYear = song.releaseYear ?? 0
        for seed in seeds {
            var sim = 0.0
            if !songGenre.isEmpty, let seedGenre = seed.genre, MIENameMatcher.normalize(seedGenre) == songGenre {
                sim += 0.45
            }
            if songArtist == MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist(seed.artist)) {
                sim += 0.3
            }
            if songYear > 0, let seedYear = seed.releaseYear, abs(songYear - seedYear) <= 5 {
                sim += 0.15
            }
            if !song.videoId.isEmpty, song.videoId == seed.videoId { sim = 0 }
            best = max(best, sim)
        }
        return min(1, best + 0.2)
    }

    private func moodCompatibility(_ song: Song) -> Double {
        guard !intent.moods.isEmpty || intent.energyArc != nil else { return 0.5 }
        let profile = MIESemanticAnalyzer.profile(for: song, intent: intent)
        var score = 0.0
        var weight = 0.0
        for mood in intent.moods {
            weight += 1
            if profile.moodTags.contains(mood) { score += 1 }
            else if MIESemanticAnalyzer.songMatchesMood(song, mood: mood) { score += 0.7 }
        }
        if let arc = intent.energyArc {
            // Position along the arc is assigned later by the composer; here we
            // reward songs whose energy sits inside the requested envelope.
            weight += 1
            let span = max(0.001, arc.end - arc.start)
            let inside = profile.energy >= min(arc.start, arc.end) - 0.15 && profile.energy <= max(arc.start, arc.end) + 0.15
            score += inside ? 0.8 : (span < 0.4 ? 1 - abs(profile.energy - (arc.start + arc.end) / 2) : 0.4)
        }
        guard weight > 0 else { return 0.5 }
        return min(1, score / weight)
    }

    private func metadataConfidence(_ song: Song) -> Double {
        var score = 0.0
        var total = 0.0
        func add(_ present: Bool, weight: Double = 1) {
            total += weight
            if present { score += weight }
        }
        add(!song.artist.isEmpty, weight: 2)
        add(song.albumName != nil)
        add(song.releaseYear != nil)
        add(song.genre != nil)
        add(song.durationMs > 0)
        add(!song.creditedArtists.isEmpty)
        add(SongArtistCredits.shared.isResolved(song.videoId))
        guard total > 0 else { return 0.3 }
        return score / total
    }

    private func availability(_ song: Song) -> Double {
        if song.isLocalTrack { return song.localFileName != nil ? 0.9 : 0.4 }
        return song.videoId.isEmpty ? 0.1 : 0.95
    }

    private func discoveryValue(_ song: Song, recentSet: Set<String>) -> Double {
        switch intent.discoveryPreference {
        case .newDiscovery, .deepCuts:
            if recentSet.contains(song.videoId) { return 0.1 }
            if memoryHasPlays(song) { return 0.3 }
            return 0.9
        case .favorites:
            return memoryHasPlays(song) ? 0.8 : 0.3
        case .trending:
            return 0.6
        case .balanced:
            return recentSet.contains(song.videoId) ? 0.3 : 0.6
        }
    }

    private func familiarity(_ song: Song, recentSet: Set<String>) -> Double {
        if recentSet.contains(song.videoId) { return 0.15 }
        if memoryHasPlays(song) { return 0.8 }
        return 0.35
    }

    private func repetitionPenalty(_ song: Song, recentSet: Set<String>, recentArtists: Set<String>) -> Double {
        var penalty = 0.0
        if recentSet.contains(song.videoId) { penalty += 0.5 }
        let artistKey = MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist(song.artist))
        if recentArtists.contains(artistKey) { penalty += 0.25 }
        return min(1, penalty)
    }

    private func memoryHasPlays(_ song: Song) -> Bool {
        guard let track = context.memory.tracks[song.videoId] else { return false }
        return track.plays + track.skips > 0 || track.isLiked
    }
}
