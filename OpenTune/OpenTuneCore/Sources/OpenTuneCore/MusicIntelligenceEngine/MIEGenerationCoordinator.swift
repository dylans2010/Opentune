import Foundation

/// Orchestrates the full pipeline: interpret → resolve → retrieve → enrich →
/// validate → personalize → rank → compose → optimize → final gate → session.
/// Runs on the intelligence background lane, supports cancellation, and
/// protects against stale generations overwriting newer results.
public struct MIEGenerationCoordinator: Sendable {
    public var environment: MIEEnvironment
    public var sessionStore: MIESessionStore

    public init(environment: MIEEnvironment, sessionStore: MIESessionStore = .shared) {
        self.environment = environment
        self.sessionStore = sessionStore
    }

    /// Runs a fresh generation for `prompt`.
    /// - `session`: when refining, the session being updated; its locked
    ///   tracks are pinned into the composition.
    /// - `lockedOverride`: tracks to pin regardless of session lock flags
    ///   (used by refinements that must keep specific songs).
    public func generate(
        prompt: String,
        options: MIEGenerateOptions = MIEGenerateOptions(),
        session: MIEGenerationSession? = nil,
        lockedOverride: [MIESessionTrack]? = nil,
        intentOverride: MIEGenerationIntent? = nil,
        progress: (@Sendable (MIEStage) -> Void)? = nil,
        onPreview: (@Sendable ([Song]) -> Void)? = nil
    ) async throws -> MIEGenerationResult {
        try Task.checkCancellation()
        let store = environment.store
        let now = environment.now()

        // Stage: interpret.
        progress?( .interpreting)
        let memory = await environment.memory()
        let context = MIEContextManager.context(store: store, memory: memory, now: now)
        let knownArtists = MIEContextManager.knownArtistNames(store: store, memory: memory)

        let intent: MIEGenerationIntent
        let interpretation: MIEInterpretation
        if let intentOverride {
            intent = intentOverride
            interpretation = MIEInterpretation(intent: intent)
        } else {
            let base = MIEIntentParser.parse(prompt, knownArtists: knownArtists)
            var parsed = await MIEPromptInterpreter.interpret(
                prompt, base: base, knownArtists: knownArtists, allowModel: options.allowFoundationModels
            )
            var parsedIntent = parsed.intent
            if options.scope != parsedIntent.scope { parsedIntent.scope = options.scope }
            if options.allowExplicit == false { parsedIntent.explicitPolicy = .cleanOnly }
            parsed.intent = parsedIntent
            interpretation = parsed
            intent = parsedIntent
        }
        try Task.checkCancellation()

        // Stage: resolve entities (artists, albums, similarity seeds).
        progress?( .resolvingEntities)
        var resolvedIntent = intent
        let resolver = MIEArtistResolver(source: environment.source, knownArtists: knownArtists)
        var namesToResolve = Set<String>()
        for req in resolvedIntent.artistRequirements { namesToResolve.insert(req.name) }
        for req in resolvedIntent.artistRequirements { if let p = req.featuredPartner { namesToResolve.insert(p) } }
        for ref in resolvedIntent.similarityReferences { namesToResolve.insert(ref) }
        for excluded in resolvedIntent.excludedArtistNames { namesToResolve.insert(excluded) }
        let resolved = await resolver.resolveAll(Array(namesToResolve))
        resolvedIntent.artistRequirements = resolvedIntent.artistRequirements.map { req in
            var r = req
            if let hit = resolved[req.name] {
                r.browseId = hit.browseId
                r.name = hit.name
            }
            if let partner = req.featuredPartner, let hit = resolved[partner] {
                r.featuredPartner = hit.name
                r.featuredPartnerBrowseId = hit.browseId
            }
            return r
        }
        resolvedIntent.excludedArtistNames = resolvedIntent.excludedArtistNames.map { resolved[$0]?.name ?? $0 }
        resolvedIntent.similarityReferences = resolvedIntent.similarityReferences.map { resolved[$0]?.name ?? $0 }
        let entityResolver = MIEEntityResolver(source: environment.source)
        if let album = resolvedIntent.requiredAlbum {
            resolvedIntent.requiredAlbum = await entityResolver.findAlbum(named: album) ?? album
        }

        // Similarity seeds: resolve references to real songs.
        var similaritySeeds: [Song] = []
        for reference in resolvedIntent.similarityReferences.prefix(3) {
            similaritySeeds.append(contentsOf: await entityResolver.findSongs(matching: reference, limit: 5))
        }
        try Task.checkCancellation()

        // Stage: retrieve.
        let targetCount = MIEPlaylistComposer.targetCount(for: resolvedIntent, length: options.length)
        let retriever = MIECandidateRetriever(
            environment: environment, intent: resolvedIntent, context: context,
            resolvedArtists: resolved, similaritySeeds: similaritySeeds
        )
        let pool = await retriever.retrieve(targetCount: targetCount, maxRounds: options.retrievalRounds, progress: progress)
        try Task.checkCancellation()

        // Early teaser: surface retrieved covers while validation and ranking
        // run so the loading UI shows real artwork immediately.
        var teaserSeen = Set<String>()
        onPreview?(Array(pool.songs.filter { teaserSeen.insert($0.videoId).inserted }.prefix(12)))

        // Stage: validate.
        progress?( .validating)
        let playedIds = Set(store.history.map(\.song.videoId))
        let libraryIds = Set(store.allLibrarySongs().map(\.videoId))
        let constraints = MIEConstraintManager(intent: resolvedIntent, libraryVideoIds: libraryIds, playedVideoIds: playedIds)
        let validator = MIECandidateValidator(constraints: constraints, environment: environment)
        let existingIds = Set((lockedOverride ?? []).map { $0.song.videoId })
        let outcome = await validator.validate(pool.songs, existingIds: existingIds)
        try Task.checkCancellation()

        // Stage: personalize + rank.
        progress?( .personalizing)
        let profile = RecommendationEngine.mergedTasteProfile(from: store, memory: memory, now: now)
        let personalization = MIEPersonalizationEngine(memory: memory, profile: profile, context: context, intent: resolvedIntent)
        let adjusted = personalization.adjust(outcome.eligible)
        progress?( .ranking)
        let ranking = MIERankingEngine(intent: resolvedIntent, context: context, seeds: similaritySeeds)
        let ranked = ranking.rank(adjusted)
        try Task.checkCancellation()
        onPreview?(Array(ranked.filter(\.isEligible).prefix(12).map(\.song)))

        // Stage: compose.
        progress?( .composing)
        var pinnedTracks = lockedOverride
        if pinnedTracks == nil, let session {
            pinnedTracks = await session.lockedTracks
        }
        let lockedCandidates = (pinnedTracks ?? []).map { MIECandidate(song: $0.song, isLocked: true) }
        let composition = MIEPlaylistComposer.compose(
            ranked: ranked, intent: resolvedIntent, targetCount: targetCount, locked: lockedCandidates
        )
        onPreview?(composition.orderedCandidates.map(\.song))

        // Stage: optimize order.
        progress?( .optimizing)
        let ordered = MIESequenceOptimizer.optimize(
            candidates: composition.orderedCandidates, intent: resolvedIntent
        )
        let orderedSongs = ordered.songs

        // Stage: final independent validation gate.
        progress?( .finalizing)
        let gate = validator.finalGate(orderedSongs)
        let finalSongs = gate.kept

        // Quality + explanation.
        let verifiedCount = composition.orderedCandidates.filter(\.isEligible).count
        let quality = MIEQualityReport(
            trackCount: finalSongs.count,
            verifiedTrackCount: verifiedCount,
            hardConstraintViolations: gate.violations,
            duplicateGroupsRemoved: outcome.duplicatesRemoved + composition.duplicatesRemoved,
            rejectedCandidateCount: outcome.rejected.count,
            averageMetadataConfidence: outcome.eligible.isEmpty ? 0 : outcome.eligible.map(\.metadataConfidence).reduce(0, +) / Double(outcome.eligible.count),
            catalogResolutionRate: pool.songs.isEmpty ? 0 : Double(outcome.eligible.count) / Double(pool.songs.count)
        )

        let title = interpretation.title ?? Self.defaultTitle(for: resolvedIntent)
        let summary = interpretation.summary ?? Self.defaultSummary(for: resolvedIntent)
        let explanation = Self.explanation(for: resolvedIntent, verified: finalSongs.count, considered: pool.songs.count, rejected: outcome.rejected.count, shortfall: composition.shortfall)
        var note: String?
        if let requested = resolvedIntent.targetSongCount, finalSongs.count < requested {
            note = String(localized: "Only \(finalSongs.count) of \(requested) requested songs could be verified. Accuracy comes before length.")
        } else if finalSongs.isEmpty {
            note = String(localized: "No songs matched every requirement. Try loosening a constraint.")
        } else if composition.shortfall > 0 {
            note = String(localized: "\(composition.shortfall) more songs would be needed to reach the requested length; only verified tracks are included.")
        }

        let pinnedIds = Set((pinnedTracks ?? []).map { $0.song.videoId })
        let tracks = finalSongs.map { song in
            MIESessionTrack(song: song, locked: pinnedIds.contains(song.videoId))
        }
        let usedFM = interpretation.usedModel || resolvedIntent.usedFoundationModels
        let sessionID = session?.id ?? UUID().uuidString
        let result = MIEGenerationResult(
            title: title,
            summary: summary,
            explanation: explanation,
            songs: finalSongs,
            intent: resolvedIntent,
            sessionID: sessionID,
            usedFoundationModels: usedFM,
            quality: quality,
            note: note,
            clarifications: resolvedIntent.clarifications
        )

        // Persist session state (single snapshot → clean undo).
        if let session {
            await session.applyResult(
                intent: resolvedIntent, tracks: tracks, title: title, summary: summary,
                explanation: explanation, usedFoundationModels: usedFM
            )
            await sessionStore.put(session)
        } else {
            let newSession = MIEGenerationSession(
                id: sessionID,
                intent: resolvedIntent, tracks: tracks, title: title, summary: summary,
                explanation: explanation, usedFoundationModels: usedFM
            )
            await sessionStore.put(newSession)
        }

        // Cache under the deterministic intent fingerprint.
        let cacheKey = MIECacheManager.key(
            for: resolvedIntent, options: options,
            libraryFingerprint: store.libraryFingerprint, historyCount: store.historyCount
        )
        await MIECacheManager.shared.store(result, forKey: cacheKey)

        return result
    }

    /// Cached fast-path: returns a stored result when the fingerprint matches.
    public func cachedResult(
        prompt: String,
        options: MIEGenerateOptions = MIEGenerateOptions()
    ) async -> MIEGenerationResult? {
        let store = environment.store
        let memory = await environment.memory()
        let knownArtists = MIEContextManager.knownArtistNames(store: store, memory: memory)
        let base = MIEIntentParser.parse(prompt, knownArtists: knownArtists)
        let key = MIECacheManager.key(
            for: base.intent, options: options,
            libraryFingerprint: store.libraryFingerprint, historyCount: store.historyCount
        )
        return await MIECacheManager.shared.result(forKey: key)
    }

    /// Applies a conversational refinement to an existing session.
    public func refine(
        sessionID: String,
        command: String,
        options: MIEGenerateOptions = MIEGenerateOptions(),
        progress: (@Sendable (MIEStage) -> Void)? = nil,
        onPreview: (@Sendable ([Song]) -> Void)? = nil
    ) async throws -> MIEGenerationResult {
        guard let session = await sessionStore.session(id: sessionID) else {
            throw MIEError.sessionNotFound
        }
        let refinement = MIERefinementParser.parse(command, session: session)
        if case .undo = refinement {
            _ = await session.undo()
            return await session.result()
        }

        var intent = await session.intent
        let currentTracks = await session.tracks
        let currentSongs = currentTracks.map(\.song)
        var keptTracks = currentTracks
        var pinnedAll = false
        var similaritySeed: Song?

        switch refinement {
        case .makeLonger(let n):
            let add = n ?? 20
            intent.targetSongCount = (intent.targetSongCount ?? currentSongs.count) + add
        case .setDuration(let minutes):
            intent.targetDurationMs = Int64(minutes) * 60_000
            intent.targetSongCount = nil
        case .changeVibe(let words):
            applyVibeWords(words, to: &intent)
        case .removePopular:
            intent.discoveryPreference = .deepCuts
            // Drop the most familiar unlocked tracks (up to a third).
            let memory = await environment.memory()
            let scored = currentTracks.map { track -> (MIESessionTrack, Double) in
                let plays = memory.tracks[track.song.videoId].map { Double($0.plays + $0.skips) } ?? 0
                return (track, plays)
            }.sorted { $0.1 > $1.1 }
            let dropCount = min(scored.count / 3, scored.count)
            let dropIds = Set(scored.prefix(dropCount).map { $0.0.song.videoId })
            keptTracks = currentTracks.filter { $0.locked || !dropIds.contains($0.song.videoId) }
        case .moreLike(let index):
            if index >= 0, index < currentSongs.count {
                similaritySeed = currentSongs[index]
            } else if !currentSongs.isEmpty {
                similaritySeed = currentSongs[currentSongs.count / 2]
            }
            if let seed = similaritySeed {
                intent.seedSongTitle = "\(seed.title) \(seed.artist)"
                intent.similarityReferences.append("\(seed.title) \(seed.artist)")
            }
        case .replaceLast(let count):
            let n = min(count, currentSongs.count)
            let dropIds = Set(currentSongs.suffix(n).map(\.videoId))
            keptTracks = currentTracks.filter { $0.locked || !dropIds.contains($0.song.videoId) }
        case .keepCurrentChangeRest:
            pinnedAll = true
            intent.targetSongCount = (intent.targetSongCount ?? currentSongs.count) + 10
        case .addOlderMusic:
            let currentYear = Calendar.current.component(.year, from: environment.now())
            if intent.maxYear == nil { intent.maxYear = min(2015, currentYear - 8) }
            if intent.minYear == nil { intent.minYear = 1950 }
            if !intent.moods.contains("nostalgic") { intent.moods.append("nostalgic") }
        case .onlyCollaborations:
            var groupID = 100
            intent.artistRequirements = intent.artistRequirements.map { req in
                var r = req
                if [.requiredArtist, .primaryArtistOnly, .collaboratorDiscovery].contains(r.mode) {
                    r.mode = .allRequestedArtists
                    r.groupID = groupID
                    groupID += 1
                }
                return r
            }
            if intent.artistRequirements.isEmpty {
                intent.clarifications.append("No artists were specified, so there are no collaborations to keep.")
            }
        case .removeHeard:
            intent.unplayedOnly = true
            let playedIds = Set(environment.store.history.map(\.song.videoId))
            keptTracks = currentTracks.filter { $0.locked || !playedIds.contains($0.song.videoId) }
        case .calmBeginning:
            let current = intent.energyArc ?? MIEEnergyArc(start: 0.5, end: 0.7)
            intent.energyArc = MIEEnergyArc(start: min(current.start, 0.25), end: current.end)
        case .addArtist(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return await session.result() }
            if !intent.artistRequirements.contains(where: { MIENameMatcher.namesMatch($0.name, trimmed) }) {
                intent.artistRequirements.append(MIEArtistRequirement(name: trimmed, mode: .requiredArtist))
            }
        case .excludeArtist(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return await session.result() }
            intent.artistRequirements.removeAll {
                MIENameMatcher.namesMatch($0.name, trimmed) || MIENameMatcher.namesMatch($0.featuredPartner ?? "", trimmed)
            }
            if !intent.excludedArtistNames.contains(where: { MIENameMatcher.namesMatch($0, trimmed) }) {
                intent.excludedArtistNames.append(trimmed)
            }
            // Drop tracks that violate the new exclusion.
            keptTracks = currentTracks.filter { track in
                track.locked || !violatesExclusion(track.song, excluded: trimmed)
            }
        case .removeArtist(let name):
            intent.artistRequirements.removeAll { MIENameMatcher.namesMatch($0.name, name) }
        case .unknown:
            // Soft re-roll: refresh the least-familiar third so new music can
            // enter while the rest of the list stays.
            let memory = await environment.memory()
            let scored = currentTracks.filter { !$0.locked }.map { track -> (MIESessionTrack, Double) in
                let plays = memory.tracks[track.song.videoId].map { Double($0.plays + $0.skips) } ?? 0
                return (track, plays)
            }.sorted { $0.1 < $1.1 }
            let dropCount = max(3, scored.count / 3)
            let dropIds = Set(scored.prefix(dropCount).map { $0.0.song.videoId })
            keptTracks = currentTracks.filter { $0.locked || !dropIds.contains($0.song.videoId) }
            if intent.targetSongCount == nil { intent.targetSongCount = currentSongs.count }
        case .undo:
            _ = await session.undo()
            return await session.result()
        }

        // Locked tracks for the next generation: locked ones always; when the
        // user said "keep these songs", everything currently present is pinned.
        let pinned = pinnedAll ? keptTracks.map { var t = $0; t.locked = true; return t } : keptTracks.filter(\.locked)
        if pinnedAll {
            keptTracks = pinned
        }

        // The generation re-validates everything against the UPDATED intent —
        // mandatory constraints are preserved or explicitly changed, never
        // silently dropped.
        let result = try await generate(
            prompt: intent.rawPrompt,
            options: options,
            session: session,
            lockedOverride: pinned.isEmpty ? nil : pinned,
            intentOverride: intent,
            progress: progress,
            onPreview: onPreview
        )

        // Merge kept (non-pinned-but-preserved) tracks that the generation
        // didn't already include, preserving their order up front.
        var mergedSongs: [Song] = []
        var seen = Set<String>()
        for track in keptTracks where !pinned.contains(where: { $0.song.videoId == track.song.videoId }) {
            if seen.insert(track.song.videoId).inserted { mergedSongs.append(track.song) }
        }
        for song in result.songs {
            if seen.insert(song.videoId).inserted { mergedSongs.append(song) }
        }
        var finalResult = result
        if mergedSongs.count != result.songs.count {
            finalResult.songs = mergedSongs
        }

        // Persist the merged state into the SAME session so undo restores the
        // pre-refinement snapshot taken by applyResult inside generate().
        let mergedTracks = mergedSongs.map { song in
            MIESessionTrack(song: song, locked: keptTracks.contains { $0.song.videoId == song.videoId && $0.locked })
        }
        await session.applyResult(
            intent: intent, tracks: mergedTracks,
            title: finalResult.title, summary: finalResult.summary,
            explanation: finalResult.explanation, usedFoundationModels: finalResult.usedFoundationModels
        )
        await sessionStore.put(session)
        _ = similaritySeed
        return finalResult
    }

    private func applyVibeWords(_ words: [String], to intent: inout MIEGenerationIntent) {
        for word in words {
            let folded = word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            if let mood = MIELexicon.moods[folded] ?? MIELexicon.moods.first(where: { $0.key.contains(folded) || folded.contains($0.key) })?.value {
                if !intent.moods.contains(mood) { intent.moods.append(mood) }
            } else if let genre = MIELexicon.genres[folded] ?? MIELexicon.genres.first(where: { $0.key.contains(folded) || folded.contains($0.key) })?.value {
                if !intent.genres.contains(genre) { intent.genres.append(genre) }
            } else if !intent.descriptors.contains(folded), folded.count > 2 {
                intent.descriptors.append(folded)
            }
        }
    }

    private func violatesExclusion(_ song: Song, excluded: String) -> Bool {
        let analysis = MIENameMatcher.analyze(song)
        return MIENameMatcher.position(of: excluded, in: analysis) != nil
    }

    // MARK: - Text helpers

    static func defaultTitle(for intent: MIEGenerationIntent) -> String {
        if let first = intent.artistRequirements.first(where: { $0.mode != .similarToArtist && $0.mode != .inspiredByArtist })?.name {
            if intent.artistRequirements.count > 1 {
                return "\(first) & More"
            }
            return "\(first) Mix"
        }
        if let mood = intent.moods.first {
            return "\(mood.capitalized) Mix"
        }
        if let genre = intent.genres.first {
            return "\(genre.capitalized) Mix"
        }
        if let activity = intent.activities.first {
            return "\(activity.capitalized) Mix"
        }
        let words = intent.rawPrompt.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ")
        return words.isEmpty ? "Generated Playlist" : words.capitalized
    }

    static func defaultSummary(for intent: MIEGenerationIntent) -> String {
        var parts: [String] = []
        if !intent.moods.isEmpty { parts.append(intent.moods.joined(separator: ", ")) }
        if !intent.genres.isEmpty { parts.append(intent.genres.joined(separator: ", ")) }
        if let activity = intent.activities.first { parts.append(activity) }
        if let minYear = intent.minYear, let maxYear = intent.maxYear {
            parts.append("\(minYear)–\(maxYear)")
        } else if let year = intent.minYear {
            parts.append("since \(year)")
        } else if let year = intent.maxYear {
            parts.append("before \(year)")
        }
        return parts.joined(separator: " · ")
    }

    static func explanation(
        for intent: MIEGenerationIntent,
        verified: Int,
        considered: Int,
        rejected: Int,
        shortfall: Int
    ) -> String {
        var parts: [String] = []
        if intent.artistRequirements.contains(where: { $0.mode != .similarToArtist && $0.mode != .inspiredByArtist }) {
            let names = intent.artistRequirements.filter { $0.mode != .similarToArtist && $0.mode != .inspiredByArtist }.map(\.name)
            parts.append("Every track verified against \(names.joined(separator: ", ")) credits.")
        }
        if !intent.excludedArtistNames.isEmpty {
            parts.append("Excluded: \(intent.excludedArtistNames.joined(separator: ", ")).")
        }
        if rejected > 0 {
            parts.append("\(rejected) candidate(s) rejected by mandatory constraints.")
        }
        if shortfall > 0 {
            parts.append("\(shortfall) positions left open rather than filled with unverified music.")
        }
        if parts.isEmpty {
            parts.append("Curated \(verified) track(s) from \(considered) candidates.")
        }
        return parts.joined(separator: " ")
    }
}

public enum MIEError: Error, Sendable {
    case sessionNotFound
    case generationFailed
}

/// In-memory session registry.
public actor MIESessionStore {
    public static let shared = MIESessionStore()

    private var sessions: [String: MIEGenerationSession] = [:]

    public init() {}

    public func put(_ session: MIEGenerationSession) {
        sessions[session.id] = session
    }

    public func session(id: String) -> MIEGenerationSession? {
        sessions[id]
    }

    public func remove(id: String) {
        sessions.removeValue(forKey: id)
    }

    public func all() -> [MIEGenerationSession] {
        Array(sessions.values)
    }
}

/// Public facade used by the app and tests.
public struct MIEEngine: Sendable {
    public var environment: MIEEnvironment
    public var coordinator: MIEGenerationCoordinator

    public init(environment: MIEEnvironment, sessionStore: MIESessionStore = .shared) {
        self.environment = environment
        self.coordinator = MIEGenerationCoordinator(environment: environment, sessionStore: sessionStore)
    }

    public func generate(
        _ prompt: String,
        options: MIEGenerateOptions = MIEGenerateOptions(),
        session: MIEGenerationSession? = nil,
        progress: (@Sendable (MIEStage) -> Void)? = nil,
        onPreview: (@Sendable ([Song]) -> Void)? = nil
    ) async throws -> MIEGenerationResult {
        try await coordinator.generate(prompt: prompt, options: options, session: session, progress: progress, onPreview: onPreview)
    }

    public func refine(
        sessionID: String,
        command: String,
        options: MIEGenerateOptions = MIEGenerateOptions(),
        progress: (@Sendable (MIEStage) -> Void)? = nil,
        onPreview: (@Sendable ([Song]) -> Void)? = nil
    ) async throws -> MIEGenerationResult {
        try await coordinator.refine(sessionID: sessionID, command: command, options: options, progress: progress, onPreview: onPreview)
    }

    public func session(id: String) async -> MIEGenerationSession? {
        await coordinator.sessionStore.session(id: id)
    }

    public func cachedResult(for prompt: String, options: MIEGenerateOptions = MIEGenerateOptions()) async -> MIEGenerationResult? {
        await coordinator.cachedResult(prompt: prompt, options: options)
    }
}
