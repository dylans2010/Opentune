import Foundation

/// A query resolved against real local data. Nothing is fabricated: if the
/// listener has no matching music, the answer is empty and says why.
public struct MIResolvedQuery: Sendable, Equatable {
    public var intent: MINaturalLanguageIntent
    public var itemIDs: [String]
    public var explanation: String

    public init(intent: MINaturalLanguageIntent, itemIDs: [String], explanation: String) {
        self.intent = intent
        self.itemIDs = itemIDs
        self.explanation = explanation
    }
}

public struct MIStatus: Sendable {
    public var isRunning: Bool
    public var eventCount: Int
    public var storageBytes: Int
    public var preferenceDimensions: Int
    public var graphNodes: Int
    public var graphEdges: Int
    public var modelUpdates: Int
    public var drift: Double
    public var isDrifting: Bool
    public var policy: IntelligencePrivacyPolicy
    public var averageRankMs: Double
    public var counters: [String: Int]
    public var tasteUpdates: Int
    public var profileFacets: Int
    public var sequenceEdges: Int
}

/// The shared on-device intelligence facade.
///
/// SearchKit, RecommendationKit, DJ, Smart Shuffle and the app UI ask this one
/// actor for personalisation. There is no network code, no cloud SDK import and
/// no path that copies behavioural data off the device.
public actor MusicIntelligence {
    public static let shared = MusicIntelligence()

    // Engines — all confined to this actor.
    private let longTerm = LongTermLearningEngine()
    private let shortTerm = ShortTermLearningEngine()
    private let online = OnlineLearningEngine()
    private let feedback = FeedbackLearningEngine()
    private let evolution = PreferenceEvolutionEngine()
    private let confidenceEngine = PreferenceConfidenceEngine()
    private let contextEngine = ContextIntelligenceEngine()
    private let temporalEngine = TemporalIntelligenceEngine()
    private let session = SessionIntelligenceEngine()
    private let memory = MusicMemoryEngine()
    private let patterns = ListeningPatternEngine()
    private let habits = HabitRecognitionEngine()
    private let predictive = PredictiveListeningEngine()
    private let intent = IntentPredictionEngine()
    private let discovery = DiscoveryIntelligenceEngine()
    private let graph = MusicRelationshipGraphEngine()
    private let interestGraph = UserInterestGraphEngine()
    private let embedding = MusicEmbeddingEngine()
    private let audioSimilarity = AudioSimilarityEngine()
    private let vectors: VectorSearchEngine
    private let candidates = CandidateGenerationEngine()
    private let ranking = RankingIntelligenceEngine()
    private let diversity = RecommendationDiversityEngine()
    private let bandit = ExplorationExploitationEngine()
    private let negative = NegativeFeedbackEngine()
    private let coldStart = ColdStartIntelligenceEngine()
    // Per-listener models. All of them live in C and learn from this device only.
    private let tasteModel = TasteVectorEngine()
    private let contextualBandit = ContextualBanditEngine()
    private let facetProfile = FacetProfileEngine()
    private let calibration = ScoreCalibrationEngine()
    private let exposure = ExposureIntelligenceEngine()
    private let performance = IntelligencePerformanceEngine()
    private let diagnostics = IntelligenceDiagnosticsEngine()
    private let recovery = IntelligenceRecoveryEngine()
    private let privacy: IntelligencePrivacyEngine
    /// Shared with the DJ extension: stops repeats inside one DJ session.
    let djMemory = DJSessionMemoryEngine()

    // State
    private var storage: LocalStorageEngine?
    private var catalogue: [String: MIMusicItem] = [:]
    private var catalogueOrder: [String] = []
    private var vectorDirty = true
    private var pendingFeedback: [String: [Float]] = [:]
    private var pendingSources: [String: Set<MISource>] = [:]
    private var pendingScores: [String: Double] = [:]
    private var pendingBandit: [String: [Float]] = [:]
    private var lastFlush = Date.distantPast
    private var isRunning = false
    private var flushTask: Task<Void, Never>?

    public init(policy: IntelligencePrivacyPolicy = .default) {
        self.privacy = IntelligencePrivacyEngine(policy: policy)
        self.vectors = VectorSearchEngine(embedding: MusicEmbeddingEngine())
    }

    // MARK: Lifecycle

    public func start(directory: URL? = nil, policy: IntelligencePrivacyPolicy? = nil) async {
        if let policy { await privacy.update(policy) }
        let url = directory ?? MIDefaultLocation.directory(appGroupSupport: nil)
        do {
            let store = try LocalStorageEngine(directory: url)
            storage = store
            isRunning = true
            let outcome = await recovery.recover(storage: store)
            if outcome.recovered { diagnostics.increment(.recoveries) }
            try await restoreModel(from: store)
            if let counts = try? await store.exposureCounts() {
                exposure.load(counts.mapValues {
                    ExposureIntelligenceEngine.Stats(
                        shown: $0.shown, selected: $0.selected,
                        dismissed: $0.dismissed, last: $0.last
                    )
                })
            }
            diagnostics.increment(.migrations, by: IntelligenceMigrationEngine.plan(from: 0).count)
        } catch {
            isRunning = false
            MILog.logger.error("intelligence store unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    public func stop() async {
        await flush()
        flushTask?.cancel()
        flushTask = nil
        isRunning = false
    }

    public var running: Bool { isRunning }

    public func updatePolicy(_ policy: IntelligencePrivacyPolicy) async {
        await privacy.update(policy)
        performance.setBudget(policy.isLearningPaused ? 0.35 : 1)
    }

    public func currentPolicy() async -> IntelligencePrivacyPolicy {
        await privacy.current()
    }

    public func beginPrivateSession() async {
        await privacy.beginPrivateSession()
    }

    public func endPrivateSession() async {
        await privacy.endPrivateSession()
    }

    /// Caller supplies the AppPerformanceSystem budget; nothing here observes
    /// thermal state or power mode directly.
    public func setPerformanceBudget(_ value: Double) {
        performance.setBudget(value)
    }

    // MARK: Catalogue

    public func register(_ items: [MIMusicItem]) {
        var changed = false
        for item in items where !item.id.isEmpty {
            if catalogue.updateValue(item, forKey: item.id) == nil {
                catalogueOrder.append(item.id)
                changed = true
            }
            graph.register(item)
        }
        if changed {
            vectorDirty = true
            graphDirty = true
        }
    }

    public func catalogueItem(_ id: String) -> MIMusicItem? { catalogue[id] }

    private var graphDirty = false

    private func rebuildVectorsIfNeeded() {
        guard vectorDirty else { return }
        let items = catalogueOrder.compactMap { catalogue[$0] }
        vectors.rebuild(items: items)
        vectorDirty = false
        diagnostics.increment(.indexRebuilds)
    }

    // MARK: Ingest

    public func record(_ event: MIEvent) async {
        await record([event])
    }

    public func record(_ events: [MIEvent]) async {
        guard !events.isEmpty else { return }
        let admitted = await privacy.filter(events)
        guard !admitted.isEmpty else { return }
        diagnostics.increment(.eventsRejected, by: events.count - admitted.count)
        apply(admitted)
        if let storage {
            do {
                let inserted = try await storage.append(admitted)
                diagnostics.increment(.eventsStored, by: inserted)
            } catch {
                MILog.logger.error("event write failed: \(String(describing: error), privacy: .public)")
            }
        }
        scheduleFlushIfNeeded()
    }

    private func apply(_ events: [MIEvent]) {
        performance.measureBatch(events.count) {
            var previousStart: (item: String, at: Date)?
            for event in events {
                memory.apply(event)
                session.apply(event)
                contextEngine.observe(event, genre: event.genreKey, artist: event.artistKey)
                temporalEngine.observe(event)
                habits.observe(event)
                negative.record(event)
                evolution.record(reward: event.reward ?? 0.5, weight: event.confidence)

                if event.kind == .playbackStarted, let itemID = event.itemID {
                    patterns.observeStart(itemID: itemID, at: event.at)
                    if let previous = previousStart, previous.at.timeIntervalSince(event.at) < 30 * 60 {
                        graph.noteCoListening(previous.item, itemID)
                        graphDirty = true
                    }
                    previousStart = (itemID, event.at)
                    if let item = catalogue[itemID] {
                        interestGraph.reinforce("artist:\(item.artistKey)", by: 0.6, at: event.at)
                        if let genre = item.genreKey { interestGraph.reinforce("genre:\(genre)", by: 0.4, at: event.at) }
                        if let year = item.releaseYear { interestGraph.reinforce("era:\(year / 10 * 10)", by: 0.15, at: event.at) }
                    }
                }

                guard let observation = feedback.observation(for: event) else { continue }
                if let key = observation.songKey {
                    longTerm.observe(key, reward: observation.reward, weight: observation.weight, at: event.at)
                    shortTerm.observe(key, reward: observation.reward, weight: observation.weight, at: event.at)
                }
                if let key = observation.artistKey {
                    longTerm.observe(key, reward: observation.reward, weight: observation.weight * 0.7, at: event.at)
                    shortTerm.observe(key, reward: observation.reward, weight: observation.weight * 0.7, at: event.at)
                }
                if let key = observation.genreKey {
                    longTerm.observe(key, reward: observation.reward, weight: observation.weight * 0.5, at: event.at)
                    shortTerm.observe(key, reward: observation.reward, weight: observation.weight * 0.5, at: event.at)
                }
                if let key = observation.albumKey, observation.reward > 0.6 {
                    longTerm.observe(key, reward: observation.reward, weight: observation.weight * 0.4, at: event.at)
                }
                let slot = event.context.slotKey
                if let genre = event.genreKey {
                    shortTerm.observe("slot:\(slot):genre:\(genre)", reward: observation.reward, weight: observation.weight * 0.4, at: event.at)
                }
                // Every rewarded event teaches the per-listener models.
                if let itemID = event.itemID, let item = catalogue[itemID] {
                    tasteModel.observe(
                        item, reward: observation.reward,
                        weight: observation.weight, embedding: embedding
                    )
                    facetProfile.observe(
                        item, reward: observation.reward,
                        weight: observation.weight, at: event.at
                    )
                    if let predicted = pendingScores[itemID] {
                        calibration.observe(
                            predicted: predicted, observed: observation.reward,
                            weight: observation.weight
                        )
                    }
                }
                if let itemID = event.itemID, let features = pendingFeedback[itemID] {
                    let label = observation.isNegative ? 0.0 : observation.reward
                    online.learn(features: features, label: label)
                    if let sources = pendingSources[itemID] {
                        bandit.reward(sources, success: label > 0.55)
                        if let banditFeatures = pendingBandit[itemID] {
                            for source in sources {
                                contextualBandit.update(source, features: banditFeatures, reward: label)
                            }
                        }
                    }
                    pendingFeedback.removeValue(forKey: itemID)
                    pendingSources.removeValue(forKey: itemID)
                    pendingScores.removeValue(forKey: itemID)
                    pendingBandit.removeValue(forKey: itemID)
                    diagnostics.increment(.learningUpdates)
                }
            }
            _ = evolution.update()
        }
    }

    // MARK: Exposure and feedback

    public func noteExposure(_ items: [MIMusicItem], surface: String) async {
        guard !items.isEmpty else { return }
        for item in items {
            try? await storage?.recordExposure(item.id, selected: false, dismissed: false)
            exposure.noteShown(item.id)
        }
        await record(items.map { .interaction(.recommendationExposed, item: $0, surface: surface, strength: 0.2) })
    }

    /// Records that an item was visible on a surface. This writes the exposure
    /// ledger only: no behavioural event is stored, because the item was not
    /// played. A shelf can call this once per visible card.
    public func noteShown(_ items: [MIMusicItem]) async {
        guard !items.isEmpty else { return }
        for item in items {
            try? await storage?.recordExposure(item.id, selected: false, dismissed: false)
            exposure.noteShown(item.id)
        }
    }

    public func markSelected(_ item: MIMusicItem, surface: String) async {
        try? await storage?.recordExposure(item.id, selected: true, dismissed: false)
        exposure.noteSelected(item.id)
        await record(.interaction(.recommendationSelected, item: item, surface: surface, strength: 0.9))
    }

    public func markDismissed(_ item: MIMusicItem, surface: String) async {
        try? await storage?.recordExposure(item.id, selected: false, dismissed: true)
        exposure.noteDismissed(item.id)
        if let features = pendingFeedback[item.id] {
            online.learn(features: features, label: 0)
        }
        await record(.interaction(.recommendationDismissed, item: item, surface: surface, strength: 0.9))
    }

    // MARK: Session

    public func beginSession(at date: Date = Date()) {
        session.begin(at: date)
    }

    public func setSessionAnchor(_ item: MIMusicItem, origin: String) {
        session.setAnchor(item, origin: origin)
    }

    public var sessionAnchorID: String? { session.anchor?.itemID }

    public func sessionSnapshot() -> (anchor: String?, momentum: Double, skipStreak: Int, shouldChange: Bool) {
        (session.anchor?.itemID, session.momentum, session.skipStreak, session.shouldChangeDirection)
    }

    // MARK: Ranking

    public func rank(_ request: MIRequest, pool: [MIMusicItem]? = nil, libraryIDs: Set<String> = []) -> [MIRankedItem] {
        let policyEnabled: Bool = {
            // Privacy gating is resolved by the caller's policy snapshot.
            true
        }()
        guard policyEnabled else { return [] }
        let pool = pool ?? catalogueOrder.compactMap { catalogue[$0] }
        guard !pool.isEmpty else {
            diagnostics.increment(.rankEmpty)
            return []
        }
        rebuildVectorsIfNeeded()
        diagnostics.increment(.rankRequests)
        let now = Date()

        return performance.measureRank {
            let recentIDs = Set(memory.snapshot(limit: 30).map(\.id))
            let forgotten = Set(memory.forgotten(minimumPlays: 2, now: now))
            let playlistIDs = Set(pool.filter { _ in false }.map(\.id))  // supplied by host when known
            let seeds = seedItems(for: request, now: now)
            let limit = performance.candidateLimit(requested: 400)
            let generated = candidates.generate(
                pool: pool, request: request, seeds: seeds, libraryIDs: libraryIDs,
                recentIDs: recentIDs, forgottenIDs: forgotten, playlistIDs: playlistIDs,
                graph: graph, embedding: embedding, limit: limit
            )
            guard !generated.isEmpty else {
                diagnostics.increment(.rankEmpty)
                return []
            }

            let strategy = coldStart.strategy(
                evidence: memory.count, catalogueCount: pool.count,
                seedArtist: request.seed != nil || session.anchor != nil
            )
            let momentum = session.momentum
            // One anchor strength for the whole request: an explicit choice
            // suppresses history for every candidate, not just for its own.
            let sessionAnchorStrength = session.anchor?.strength ?? 0
            var scored: [(candidate: MICandidate, score: Double, output: RankingIntelligenceEngine.Output, bandit: [Float])] = []
            scored.reserveCapacity(generated.count)

            for candidate in generated {
                if negative.isBlocked(candidate.item, now: now) { continue }
                let item = candidate.item
                let songKey = "song:\(item.id)"
                let artistKey = "artist:\(item.artistKey)"
                let genreKey = item.genreKey.map { "genre:\($0)" }
                let slotKey = genreKey.map { "slot:\(request.context.slotKey):\($0)" }

                let long = max(
                    longTerm.preferences.adjustedValue(songKey),
                    max(
                        longTerm.preferences.adjustedValue(artistKey) * 0.95,
                        genreKey.map { longTerm.preferences.adjustedValue($0) * 0.9 } ?? 0.5
                    )
                )
                let short = max(
                    shortTerm.preferences.adjustedValue(songKey),
                    max(
                        shortTerm.preferences.adjustedValue(artistKey) * 0.95,
                        slotKey.map { shortTerm.preferences.adjustedValue($0) } ?? 0.5
                    )
                )
                let confidence = confidenceEngine.confidence(
                    long: longTerm.preferences.confidence(artistKey),
                    short: shortTerm.preferences.confidence(artistKey)
                )
                let blended = confidenceEngine.blend(long: long, short: short, contextWeight: 0.45)
                let familiarity = memory.familiarity(item.id, now: now)
                let genreFrequency = genreKey.map { min(1, longTerm.preferences.confidence($0) * 2) } ?? 0
                let novelty = discovery.novelty(
                    item: item, memory: memory.memory(for: item.id),
                    globalGenreFrequency: genreFrequency, requestNovelty: request.novelty
                )
                var transition = 0.0
                if let previous = session.anchor?.itemID, previous != item.id {
                    transition = patterns.distribution(after: previous)[item.id] ?? 0
                }
                var exploration = bandit.sampleBonus(for: candidate.sources.first ?? .catalogue)
                if strategy == .libraryOnly || strategy == .artistCohort {
                    exploration = candidate.sources.contains(.library) || candidate.seedSimilarity > 0.2 ? 0.05 : -0.05
                }
                let taste = tasteModel.score(item, embedding: embedding)
                let profile = facetProfile.score(item, now: now)
                let banditFeatures = banditFeatures(
                    candidate: candidate, preference: blended, familiarity: familiarity,
                    novelty: novelty, momentum: momentum, confidence: confidence,
                    transition: transition
                )
                let banditBonus = contextualBandit.bonus(for: candidate.sources, features: banditFeatures)
                let input = RankingIntelligenceEngine.Input(
                    candidate: candidate,
                    longTerm: blended,
                    shortTerm: short,
                    contextMultiplier: contextEngine.multiplier(
                        context: request.context, genre: item.genreKey, artist: item.artistKey
                    ),
                    temporal: temporalEngine.weight(for: request.context),
                    anchor: session.anchorBoost(for: item, now: now),
                    habit: habits.bonus(context: request.context, item: item),
                    novelty: novelty,
                    familiarity: familiarity,
                    momentum: momentum,
                    transition: transition,
                    negativePenalty: negative.penalty(for: item, now: now),
                    exploration: max(0, exploration),
                    confidence: confidence,
                    taste: taste,
                    profile: profile.value,
                    profileConfidence: profile.confidence,
                    bandit: banditBonus,
                    anchorStrength: sessionAnchorStrength,
                    seedTitle: seeds.first(where: { $0.genreKey != nil && $0.genreKey == item.genreKey })?.title
                        ?? seeds.first?.title
                )
                let output = ranking.score(input, online: online)
                var adjusted = output.score
                adjusted += objectiveAdjustment(
                    request, item: item, familiarity: familiarity, memory: memory,
                    novelty: novelty, seeds: seeds, inLibrary: libraryIDs.contains(item.id)
                )
                if candidate.sources.contains(.library) { adjusted += 0.02 }
                if request.objective == .discover && candidate.sources.contains(.library) { adjusted -= 0.05 }
                // Shown but never picked: the slot is wasted, so the item sinks.
                adjusted -= exposure.penalty(for: item.id, now: now)
                adjusted -= exposure.repeatPenalty(for: item.id, now: now)
                // Calibration maps the model score to the reward this listener
                // actually gave at that score. Above 1 the excess is kept, so a
                // strong signal still sorts above a weaker one.
                let bounded = max(0, min(1, adjusted))
                adjusted = calibration.apply(bounded) + (adjusted - bounded)
                scored.append((candidate, adjusted, output, banditFeatures))
            }

            guard !scored.isEmpty else {
                diagnostics.increment(.rankEmpty)
                return []
            }
            // Ties go to the item that fits the session anchor, so an explicit
            // choice is never lost to an unrelated favourite with the same score.
            scored.sort { left, right in
                if abs(left.score - right.score) > 1e-9 { return left.score > right.score }
                let leftAnchor = left.output.components["anchor"] ?? 0
                let rightAnchor = right.output.components["anchor"] ?? 0
                if abs(leftAnchor - rightAnchor) > 1e-9 { return leftAnchor > rightAnchor }
                return left.candidate.order < right.candidate.order
            }

            // Mood and era objectives want a coherent list; discovery objectives
            // want variety. This is the main diversity lever, so keep it explicit.
            let lambda: Double
            switch request.objective {
            case .discover, .surprise, .hiddenGems:
                lambda = 0.55
            case .favorites, .familiar, .rediscover, .throwback, .library, .genre:
                lambda = 0.90
            case .energy, .chill, .focus, .lateNight, .morning:
                // A mood request is a filter: relevance first, variety second.
                lambda = 0.95
            default:
                lambda = 0.78
            }
            let mmrCount = min(scored.count, max(request.limit * 3, request.limit))
            let shortlist = Array(scored.prefix(mmrCount))
            let order = diversity.select(
                shortlist.map { ($0.candidate, $0.score) }, lambda: lambda, limit: shortlist.count, embedding: embedding
            )

            var artistCounts: [String: Int] = [:]
            var albumCounts: [String: Int] = [:]
            // One album must not fill the list. Album-led objectives get more room.
            let albumCap: Int = {
                switch request.objective {
                case .favorites, .familiar, .library, .rediscover, .throwback: return 3
                default: return 2
                }
            }()
            // Only enforce the album cap when there is a real choice of albums.
            let enforceAlbumCap = Set(pool.compactMap(\.albumID)).count >= 6
            var results: [MIRankedItem] = []
            results.reserveCapacity(request.limit)
            for offset in order {
                guard results.count < request.limit else { break }
                let entry = shortlist[offset]
                let artist = entry.candidate.item.artistKey
                let allowed = max(request.artistDiversity, entry.candidate.sources.contains(.session) ? 3 : 2)
                if artistCounts[artist, default: 0] >= allowed { continue }
                if enforceAlbumCap, let album = entry.candidate.item.albumID,
                   albumCounts[album, default: 0] >= albumCap { continue }
                artistCounts[artist, default: 0] += 1
                if let album = entry.candidate.item.albumID { albumCounts[album, default: 0] += 1 }
                let isExploration = entry.candidate.sources.contains(.catalogue) && entry.output.components["familiarity"] == 0
                results.append(MIRankedItem(
                    item: entry.candidate.item,
                    score: min(1, max(0, entry.score)),
                    components: entry.output.components,
                    reasons: entry.output.reasons,
                    confidence: entry.output.components["confidence"] ?? 0.5,
                    isExploration: isExploration
                ))
                if pendingFeedback.count < 400 {
                    pendingFeedback[entry.candidate.item.id] = entry.output.features
                    pendingSources[entry.candidate.item.id] = entry.candidate.sources
                    pendingScores[entry.candidate.item.id] = entry.score
                    pendingBandit[entry.candidate.item.id] = entry.bandit
                }
            }
            // Reserve the requested exploration share for items the listener has
            // not played, so the model keeps learning instead of closing in.
            let explorationSlots = min(
                results.count,
                Int((Double(request.limit) * request.explorationBudget).rounded())
            )
            if explorationSlots > 0 {
                let chosen = Set(results.map(\.item.id))
                let unseen = scored.filter {
                    !chosen.contains($0.candidate.item.id)
                        && ($0.output.components["familiarity"] ?? 0) < 0.08
                        && !$0.candidate.sources.contains(.session)
                }.sorted { $0.score > $1.score }
                var index = results.count - 1
                for entry in unseen.prefix(explorationSlots) where index >= 0 {
                    results[index] = MIRankedItem(
                        item: entry.candidate.item,
                        score: min(1, max(0, entry.score)),
                        components: entry.output.components,
                        reasons: ["Something outside your usual rotation"],
                        confidence: entry.output.components["confidence"] ?? 0.5,
                        isExploration: true
                    )
                    index -= 1
                }
            }

            // Guarantee a non-empty answer when the catalogue has music.
            if results.isEmpty {
                for entry in shortlist.prefix(request.limit) {
                    results.append(MIRankedItem(
                        item: entry.candidate.item, score: min(1, max(0, entry.score)),
                        components: entry.output.components, reasons: entry.output.reasons,
                        confidence: entry.output.components["confidence"] ?? 0.5
                    ))
                }
            }
            return results
        }
    }

    /// Eight context features for the contextual bandit. They describe the
    /// candidate, not the listener's identity.
    private func banditFeatures(
        candidate: MICandidate, preference: Double, familiarity: Double,
        novelty: Double, momentum: Double, confidence: Double, transition: Double
    ) -> [Float] {
        [
            1,
            Float(min(1, max(0, candidate.seedSimilarity))),
            Float(min(1, max(0, novelty))),
            Float(min(1, max(0, familiarity))),
            Float(min(1, max(0, momentum))),
            Float(min(1, max(0, preference))),
            Float(min(1, max(0, candidate.graphScore))),
            Float(min(1, max(0, transition + confidence * 0.25))),
        ]
    }

    private func seedItems(for request: MIRequest, now: Date) -> [MIMusicItem] {
        var seeds: [MIMusicItem] = []
        if let seed = request.seed { seeds.append(seed) }
        if let anchorID = session.anchor?.itemID, let anchor = catalogue[anchorID], !seeds.contains(where: { $0.id == anchorID }) {
            seeds.append(anchor)
        }
        if seeds.isEmpty {
            let recent = memory.snapshot(limit: 3)
            for entry in recent {
                if let item = catalogue[entry.id] { seeds.append(item) }
                if seeds.count >= 3 { break }
            }
        }
        return seeds
    }

    /// A real adjustment per objective. Each case uses only facts the app has:
    /// real memory, real audio features and real catalogue metadata.
    private func objectiveAdjustment(
        _ request: MIRequest, item: MIMusicItem, familiarity: Double,
        memory: MusicMemoryEngine, novelty: Double, seeds: [MIMusicItem],
        inLibrary: Bool
    ) -> Double {
        switch request.objective {
        case .discover, .surprise:
            return (1 - familiarity) * 0.12
        case .favorites, .familiar:
            return familiarity * 0.12
        case .rediscover, .throwback:
            var boost = 0.0
            if let entry = memory.memory(for: item.id) {
                let age = entry.lastPlayed.map { Date().timeIntervalSince($0) } ?? 0
                boost = age > 60 * 86_400 ? min(0.16, age / (365 * 86_400) * 0.2) : -0.05
            }
            // A throwback prefers older releases even when the song is new to
            // this listener, because the era is the request.
            guard request.objective == .throwback, let year = item.releaseYear else { return boost }
            let decades = max(0, 2026 - year)
            return boost + min(0.08, Double(decades) / 40 * 0.08)
        case .hiddenGems:
            guard let entry = memory.memory(for: item.id) else { return 0.06 }
            return entry.plays > 0 && entry.plays <= 3 ? 0.1 : -0.02
        case .energy:
            return (item.energy ?? 0.5) * 0.12
        case .chill, .lateNight:
            return (1 - (item.energy ?? 0.5)) * 0.12
        case .focus:
            return (item.instrumentalness ?? 0) * 0.1 + (1 - (item.energy ?? 0.5)) * 0.06
        case .morning:
            return (item.valence ?? 0.5) * 0.08
        case .similarToSeed, .similarArtist:
            return seeds.contains { $0.artistKey == item.artistKey } ? 0.05 : 0
        case .genre:
            let seedGenres = Set(seeds.compactMap(\.genreKey))
            guard let genre = item.genreKey else { return 0 }
            return seedGenres.contains(genre) ? 0.10 : -0.02
        case .library:
            return inLibrary ? 0.10 : -0.15
        case .journey, .forYou:
            return novelty * 0.02
        }
    }

    // MARK: Predictions

    public func nextPredictions(limit: Int = 5) -> [String] {
        predictive.predict(
            after: session.anchor?.itemID, patterns: patterns, memory: memory, limit: limit
        ).map(\.itemID)
    }

    public func habitsSnapshot(limit: Int = 8) -> [(pattern: String, support: Int)] {
        habits.habits(limit: limit)
    }

    // MARK: Search

    /// Personal boost for ambiguous queries only. Exact matches are protected by
    /// SearchKit's tier system; this value never lifts a result across a tier.
    public func searchBoosts(for itemIDs: [String], now: Date = Date()) -> [String: Double] {
        guard !itemIDs.isEmpty else { return [:] }
        var boosts: [String: Double] = [:]
        for id in itemIDs {
            guard let item = catalogue[id] else { continue }
            let artistKey = "artist:\(item.artistKey)"
            let long = longTerm.preferences.adjustedValue(artistKey)
            let short = shortTerm.preferences.adjustedValue(artistKey)
            let familiarity = memory.familiarity(id, now: now)
            let taste = tasteModel.score(item, embedding: embedding)
            let profile = facetProfile.score(item, now: now)
            // Search keeps its tier system; this only breaks ties inside a tier.
            let raw = 0.32 * (long - 0.5) * 2
                + 0.18 * (short - 0.5) * 2
                + 0.24 * familiarity
                + 0.16 * (taste - 0.5) * 2
                + 0.10 * (profile.value - 0.5) * 2 * profile.confidence
            if abs(raw) > 0.01 { boosts[id] = max(-1, min(1, raw)) }
        }
        diagnostics.increment(.searchBoostsApplied)
        return boosts
    }

    /// Resolves a natural-language query against local data. Empty means no
    /// matching music exists — the caller must not invent any.
    public func resolve(_ query: String, limit: Int = 30, now: Date = Date()) -> MIResolvedQuery? {
        let parsed = intent.parse(query)
        guard parsed.isActionable else { return nil }
        diagnostics.increment(.naturalLanguageResolved)
        let pool = catalogueOrder.compactMap { catalogue[$0] }

        func finish(_ ids: [String], _ explanation: String) -> MIResolvedQuery {
            MIResolvedQuery(intent: parsed, itemIDs: Array(ids.prefix(limit)), explanation: explanation)
        }

        switch parsed.kind {
        case .similarToCurrent:
            guard let anchorID = session.anchor?.itemID, let anchor = catalogue[anchorID] else {
                return finish([], "Play a song first, then ask for similar music.")
            }
            rebuildVectorsIfNeeded()
            let results = vectors.search(anchor, limit: limit)
            return finish(results.map(\.id), "Music that sounds like \(anchor.title).")
        case .notHeardRecently:
            let forgotten = memory.forgotten(minimumPlays: 2, now: now)
            let ordered = forgotten.sorted { a, b in
                let da = memory.memory(for: a)?.lastPlayed ?? .distantPast
                let db = memory.memory(for: b)?.lastPlayed ?? .distantPast
                return da < db
            }
            return finish(ordered.filter { catalogue[$0] != nil }, "Songs you have not played in a while.")
        case .frequentlyReplayed:
            let top = memory.snapshot(limit: limit)
                .filter { $0.memory.plays >= 2 }
                .sorted { $0.memory.plays > $1.memory.plays }
                .map(\.id)
            return finish(top, "Songs you play most.")
        case .highEnergyLibrary:
            let ids = pool.filter { ($0.energy ?? -1) >= 0.65 }.sorted { ($0.energy ?? 0) > ($1.energy ?? 0) }.map(\.id)
            return finish(ids, ids.isEmpty ? "No analysed high-energy tracks yet." : "Analysed tracks with high energy.")
        case .calmNow:
            let ids = pool.filter { ($0.energy ?? 2) <= 0.4 }.sorted { ($0.energy ?? 1) < ($1.energy ?? 1) }.map(\.id)
            return finish(ids, ids.isEmpty ? "No analysed calm tracks yet." : "Analysed tracks with low energy.")
        case .usedToPlay, .seasonRecall:
            let ids = memory.forgotten(minimumPlays: 3, now: now)
            return finish(ids, "Music you used to play and have not played lately.")
        case .newArtists:
            let known = Set(memory.snapshot(limit: 5_000).map { catalogue[$0.id]?.artistKey ?? "" })
            let ids = pool.filter { !known.contains($0.artistKey) }.map(\.id)
            return finish(ids, ids.isEmpty ? "Every artist in your library has been played." : "Artists you have not played yet.")
        case .unknown:
            return nil
        }
    }

    // MARK: Preferences and privacy

    public func preferenceSummary(limit: Int = 25) -> [(key: String, value: Double, confidence: Double)] {
        let long = longTerm.preferences.entries(limit: limit * 2)
        let short = shortTerm.preferences.entries(limit: limit * 2)
        var merged: [String: (Double, Double)] = [:]
        for entry in long { merged[entry.key] = (entry.value, entry.confidence) }
        for entry in short {
            let existing = merged[entry.key] ?? (0.5, 0)
            merged[entry.key] = ((existing.0 + entry.value) / 2, max(existing.1, entry.confidence))
        }
        var rows: [(key: String, value: Double, confidence: Double)] = []
        rows.reserveCapacity(merged.count)
        for (key, pair) in merged { rows.append((key, pair.0, pair.1)) }
        rows.sort { abs($0.value - 0.5) > abs($1.value - 0.5) }
        return Array(rows.prefix(limit))
    }

    /// Stored search text only, for the privacy page's audit and export.
    public func recentSearchQueries(limit: Int = 20) async -> [String] {
        guard let storage else { return [] }
        let events = (try? await storage.recent(limit: 300)) ?? []
        return events.compactMap(\.query).filter { !$0.isEmpty }.prefix(limit).map { $0 }
    }

    public func forget(_ key: String) async {
        longTerm.preferences.remove(key)
        shortTerm.preferences.remove(key)
        if key.hasPrefix("artist:") {
            negative.unblock(artistKey: String(key.dropFirst("artist:".count)))
        }
        try? await storage?.savePreferences([key: (0.5, 0)])
    }

    public func blockArtist(_ artistKey: String) {
        negative.block(artistKey: artistKey)
    }

    public func clear(_ scope: MIScope) async {
        switch scope {
        case .search:
            for key in shortTerm.preferences.allKeys where key.hasPrefix("slot:") {
                shortTerm.preferences.remove(key)
            }
            longTerm.preferences.remove("intent:search")
        case .recommendations:
            for key in shortTerm.preferences.allKeys where key.hasPrefix("song:") || key.hasPrefix("genre:") {
                shortTerm.preferences.remove(key)
            }
            pendingFeedback.removeAll()
            pendingSources.removeAll()
            pendingScores.removeAll()
            pendingBandit.removeAll()
            tasteModel.reset()
            facetProfile.reset()
            calibration.reset()
        case .dj:
            negative.wipe()
            interestGraph.wipe()
            patterns.reset()
            session.begin()
        case .all:
            longTerm.preferences.reset()
            shortTerm.preferences.reset()
            negative.wipe()
            interestGraph.wipe()
            memory.wipe()
            graph.wipe()
            pendingFeedback.removeAll()
            pendingSources.removeAll()
            pendingScores.removeAll()
            pendingBandit.removeAll()
            tasteModel.reset()
            contextualBandit.reset()
            facetProfile.reset()
            calibration.reset()
            patterns.reset()
            exposure.wipe()
            vectorDirty = true
            graphDirty = true
            await privacy.wipeCounters()
            try? await storage?.reset()
            online.restore([:])
        }
    }

    public func privacySnapshot() async -> (policy: IntelligencePrivacyPolicy, admitted: Int, blocked: Int, privateSince: Date?) {
        await privacy.snapshot()
    }

    // MARK: Diagnostics

    public func status() async -> MIStatus {
        let policy = await privacy.current()
        let snapshot = try? await storage?.snapshot()
        return MIStatus(
            isRunning: isRunning,
            eventCount: snapshot?.eventCount ?? 0,
            storageBytes: snapshot?.storageBytes ?? 0,
            preferenceDimensions: longTerm.preferences.dimensions,
            graphNodes: graph.nodeCount,
            graphEdges: graph.edgeCount,
            modelUpdates: online.updates,
            drift: evolution.drift,
            isDrifting: evolution.isDrifting,
            policy: policy,
            averageRankMs: performance.averageRankMs,
            counters: diagnostics.snapshot(),
            tasteUpdates: tasteModel.updates,
            profileFacets: facetProfile.count,
            sequenceEdges: patterns.edgeCount()
        )
    }

    /// What the per-listener models have learned, for the privacy page.
    public func personalizationSnapshot() -> [String: String] {
        var output: [String: String] = [:]
        output["tasteUpdates"] = String(tasteModel.updates)
        output["profileFacets"] = String(facetProfile.count)
        output["sequenceEdges"] = String(patterns.edgeCount())
        let bins = calibration.export()
        var error = 0.0
        var counted = 0
        for (index, bin) in bins.enumerated() where bin.predicted > 0 || bin.observed > 0 {
            let centre = (Double(index) + 0.5) / Double(ScoreCalibrationEngine.bins)
            error += abs(centre - bin.observed)
            counted += 1
        }
        output["calibrationError"] = String(format: "%.3f", counted > 0 ? error / Double(counted) : 0)
        return output
    }

    public func diagnosticsSnapshot() async -> [String: String] {
        var output = diagnostics.snapshot().mapValues(String.init)
        output["avgRankMs"] = String(format: "%.2f", performance.averageRankMs)
        output["avgEventBatchMs"] = String(format: "%.2f", performance.averageEventBatchMs)
        output["modelWeights"] = online.snapshot().map { "\($0.key)=\(String(format: "%.2f", $0.value))" }.sorted().joined(separator: ",")
        output["habits"] = habits.habits(limit: 5).map { "\($0.pattern):\($0.support)" }.joined(separator: ",")
        if let busiest = temporalEngine.busiest() {
            output["busiestSlot"] = "t\(busiest.timeBucket)w\(busiest.weekday)"
        }
        return output
    }

    public func maintenance() async {
        guard let storage else { return }
        let policy = await privacy.current()
        let retention = IntelligenceRetentionPolicy.from(policy)
        _ = try? await storage.prune(olderThan: retention.cutoff, keepingKinds: [.liked, .libraryAdded])
        try? await storage.enforceEventLimit(retention.maxEvents)
        diagnostics.increment(.compactions)
    }

    // MARK: Evaluation

    /// Ranks the listener's own history again and compares the live model with a
    /// popularity baseline. The report is in-sample by design: it is a regression
    /// signal, not a promise about music the listener has never heard.
    public func evaluate(sampleLimit: Int = 12, k: Int = 10) async -> MIEvaluationReport? {
        guard let storage else { return nil }
        let events = (try? await storage.recent(limit: 2_000)) ?? []
        var seen = Set<String>()
        var heldOut: [String] = []
        for event in events {
            guard event.kind == .playbackCompleted || event.kind == .liked || event.kind == .libraryAdded,
                  let id = event.itemID, catalogue[id] != nil, seen.insert(id).inserted else { continue }
            heldOut.append(id)
            if heldOut.count >= max(5, sampleLimit) { break }
        }
        guard heldOut.count >= 5 else { return nil }
        let pool = catalogueOrder.compactMap { catalogue[$0] }
        guard pool.count > k else { return nil }

        let plays = memory.snapshot(limit: 5_000).reduce(into: [String: Int]()) { $0[$1.id] = $1.memory.plays }
        let baseline = pool.sorted { left, right in
            let a = plays[left.id] ?? 0
            let b = plays[right.id] ?? 0
            return a == b ? false : a > b
        }
        let baselinePosition = Dictionary(uniqueKeysWithValues: baseline.enumerated().map { ($1.id, $0) })

        var modelHits = 0
        var baselineHits = 0
        var modelMRR = 0.0
        var modelNDCG = 0.0
        var baselineMRR = 0.0
        var baselineNDCG = 0.0
        var samples = 0

        for id in heldOut {
            samples += 1
            let ranked = rank(MIRequest(objective: .forYou, limit: k * 3), pool: pool)
            if let position = ranked.firstIndex(where: { $0.item.id == id }) {
                let rank = position + 1
                if rank <= k {
                    modelHits += 1
                    modelMRR += 1.0 / Double(rank)
                    modelNDCG += 1.0 / log2(Double(rank) + 1)
                }
            }
            if let offset = baselinePosition[id] {
                let rank = offset + 1
                if rank <= k {
                    baselineHits += 1
                    baselineMRR += 1.0 / Double(rank)
                    baselineNDCG += 1.0 / log2(Double(rank) + 1)
                }
            }
        }
        let total = Double(samples)
        return MIEvaluationReport(
            samples: samples,
            precisionAtK: Double(modelHits) / total,
            mrr: modelMRR / total,
            ndcgAtK: modelNDCG / total,
            baselinePrecisionAtK: Double(baselineHits) / total,
            baselineMRR: baselineMRR / total,
            baselineNDCGAtK: baselineNDCG / total
        )
    }

    // MARK: Persistence

    private struct StoredEntry: Codable {
        var key: String
        var value: Double
        var confidence: Double
    }

    private struct StoredBandit: Codable {
        var alpha: Double
        var beta: Double
    }

    private struct StoredEdge: Codable {
        var from: String
        var to: String
        var weight: Double
        var at: Double
    }

    private struct StoredFacet: Codable {
        var facet: UInt32
        var successes: Double
        var trials: Double
    }

    private struct StoredBin: Codable {
        var predicted: Double
        var observed: Double
    }

    private struct Persisted: Codable {
        var version: Int
        var longTerm: [StoredEntry]
        var shortTerm: [StoredEntry]
        var weights: [String: Double]
        var bandit: [String: StoredBandit]
        var taste: [Double]?
        var tasteBias: Double?
        var tasteUpdates: Int?
        var banditWeights: [Double]?
        var banditPrecision: [Double]?
        var profile: [StoredFacet]?
        var calibration: [StoredBin]?
        var sequence: [StoredEdge]?
    }

    private func scheduleFlushIfNeeded() {
        guard Date().timeIntervalSince(lastFlush) > 45, flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            await self?.flush()
            await self?.clearFlushTask()
        }
    }

    private func clearFlushTask() { flushTask = nil }

    public func flush() async {
        guard let storage else { return }
        lastFlush = Date()
        let taste = tasteModel.export()
        let contextual = contextualBandit.export()
        let payload = Persisted(
            version: MusicIntelligenceVersion.schema,
            longTerm: longTerm.preferences.export().map { StoredEntry(key: $0.key, value: $0.value, confidence: $0.confidence) },
            shortTerm: shortTerm.preferences.export().map { StoredEntry(key: $0.key, value: $0.value, confidence: $0.confidence) },
            weights: online.snapshot(),
            bandit: bandit.snapshot().mapValues { StoredBandit(alpha: $0.alpha, beta: $0.beta) },
            taste: taste.vector,
            tasteBias: taste.bias,
            tasteUpdates: tasteModel.updates,
            banditWeights: contextual.weights,
            banditPrecision: contextual.precision,
            profile: facetProfile.export().map {
                StoredFacet(facet: $0.facet, successes: $0.successes, trials: $0.trials)
            },
            calibration: calibration.export().map {
                StoredBin(predicted: $0.predicted, observed: $0.observed)
            },
            sequence: patterns.exportEdges().map {
                StoredEdge(from: $0.from, to: $0.to, weight: $0.weight, at: $0.at)
            }
        )
        do {
            let data = try JSONEncoder().encode(payload)
            try await storage.saveEncrypted(data, as: "model")
            try await storage.savePreferences(
                Dictionary(uniqueKeysWithValues: payload.longTerm.map { ($0.key, (value: $0.value, confidence: $0.confidence)) })
            )
            if graphDirty {
                try await storage.saveEdges(graph.export())
                graphDirty = false
            }
            for (name, value) in diagnostics.snapshot() { try? await storage.setCounter("diag.\(name)", Double(value)) }
            diagnostics.increment(.flushes)
        } catch {
            MILog.logger.error("intelligence flush failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func restoreModel(from storage: LocalStorageEngine) async throws {
        if let data = try await storage.loadEncrypted("model"),
           let payload = try? JSONDecoder().decode(Persisted.self, from: data) {
            longTerm.preferences.restore(payload.longTerm.map { ($0.key, $0.value, $0.confidence) })
            shortTerm.preferences.restore(payload.shortTerm.map { ($0.key, $0.value, $0.confidence) })
            online.restore(payload.weights)
            bandit.restore(payload.bandit.mapValues { ($0.alpha, $0.beta) })
            if let vector = payload.taste, let bias = payload.tasteBias {
                tasteModel.restore(vector: vector, bias: bias, updates: payload.tasteUpdates ?? 0)
            }
            if let weights = payload.banditWeights, let precision = payload.banditPrecision {
                contextualBandit.restore(weights: weights, precision: precision)
            }
            if let profile = payload.profile {
                facetProfile.restore(profile.map {
                    FacetProfileEngine.Entry(facet: $0.facet, successes: $0.successes, trials: $0.trials)
                })
            }
            if let bins = payload.calibration {
                calibration.restore(bins.map { (predicted: $0.predicted, observed: $0.observed) })
            }
            if let sequence = payload.sequence {
                patterns.restore(sequence.map {
                    SequenceModelEngine.Edge(from: $0.from, to: $0.to, weight: $0.weight, at: $0.at)
                })
            }
        }
        let edges = try await storage.loadEdges()
        graph.load(edges)
        let counters = try await storage.counters()
        var restored: [String: Int] = [:]
        for (key, value) in counters where key.hasPrefix("diag.") {
            restored[String(key.dropFirst(5))] = Int(value)
        }
        diagnostics.restore(restored)
        let events = try await storage.recent(limit: 5_000)
        for event in events.reversed() { memory.apply(event) }
    }
}
