import Foundation
import RecommendationNative

public actor RecommendationOrchestrator {
    public nonisolated let catalog: any RecommendationCatalog
    public nonisolated let storage: any RecommendationStorageLocation
    public nonisolated let scopeIdentifier: String
    public nonisolated let learning: UserMusicLearningSystem
    public nonisolated let patterns: ListeningPatternEngine
    public nonisolated let sequence: MusicSequencePredictionEngine
    public nonisolated let feedback: RecommendationFeedbackSystem
    public nonisolated let registry: RecommendationModelRegistry
    public nonisolated let persistence: RecommendationPersistenceSystem
    public nonisolated let scope: IndividualPersonalizationSystem
    public nonisolated let training: MusicModelTrainingSystem
    public nonisolated let continuous: ContinuousLearningSystem
    public nonisolated let cache: RecommendationCacheSystem
    public nonisolated let diagnostics: RecommendationDiagnosticsSystem
    public nonisolated let privacy: RecommendationPrivacySystem
    public nonisolated let graph: MusicRelationshipGraph
    public nonisolated let audio: AudioIntelligenceEngine
    public nonisolated let deep: DeepPersonalizationEngine

    private let logger: any RecommendationLogger
    private let retrieval: CandidateRetrievalEngine
    private let discovery: MusicDiscoveryEngine
    private let rediscovery: MusicRediscoveryEngine
    private let coldStart: ColdStartLearningSystem
    private let offline: OfflineRecommendationEngine
    private let scoring: RecommendationScoringEngine
    private let ranking: RecommendationRankingEngine
    private let diversity: RecommendationDiversityEngine
    private let negativeLearning: NegativeLearningSystem
    private let explanationEngine: RecommendationExplanationEngine
    private let inference: OnDeviceInferenceEngine

    private var catalogGeneration = 0
    private var lastAnalysisKick = Date.distantPast
    private var started = false

    public init(
        catalog: any RecommendationCatalog,
        storage: any RecommendationStorageLocation,
        scopeIdentifier: String = "default",
        logger: any RecommendationLogger = NoRecommendationLogger(),
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler()
    ) {
        self.catalog = catalog
        self.storage = storage
        self.scopeIdentifier = IndividualPersonalizationSystem.sanitize(scopeIdentifier)
        self.logger = logger

        let persistence = RecommendationPersistenceSystem(storage: storage, logger: logger)
        let scope = IndividualPersonalizationSystem(
            scopeIdentifier: scopeIdentifier,
            storage: storage,
            logger: logger,
            persistence: persistence
        )
        let learning = UserMusicLearningSystem()
        let patterns = ListeningPatternEngine()
        let sequence = MusicSequencePredictionEngine()
        let feedback = RecommendationFeedbackSystem()
        let registry = RecommendationModelRegistry()
        let diagnostics = RecommendationDiagnosticsSystem()
        let graph = MusicRelationshipGraph()
        let training = MusicModelTrainingSystem(
            feedback: feedback,
            registry: registry,
            persistence: persistence,
            logger: logger,
            scheduler: scheduler
        )
        let continuous = ContinuousLearningSystem(
            learning: learning,
            patterns: patterns,
            sequence: sequence,
            graph: graph,
            training: training,
            persistence: persistence,
            diagnostics: diagnostics,
            safeUserScope: IndividualPersonalizationSystem.sanitize(scopeIdentifier),
            scheduler: scheduler
        )
        self.scope = scope
        self.learning = learning
        self.patterns = patterns
        self.sequence = sequence
        self.feedback = feedback
        self.registry = registry
        self.persistence = persistence
        self.diagnostics = diagnostics
        self.training = training
        self.continuous = continuous
        self.cache = RecommendationCacheSystem()
        self.graph = graph
        self.privacy = RecommendationPrivacySystem(persistence: persistence, scope: scope, logger: logger)
        deep = DeepPersonalizationEngine(scope: self.scopeIdentifier, storage: storage)

        retrieval = CandidateRetrievalEngine()
        discovery = MusicDiscoveryEngine()
        rediscovery = MusicRediscoveryEngine()
        coldStart = ColdStartLearningSystem()
        offline = OfflineRecommendationEngine()
        audio = AudioIntelligenceEngine()
        scoring = RecommendationScoringEngine()
        ranking = RecommendationRankingEngine()
        diversity = RecommendationDiversityEngine()
        negativeLearning = NegativeLearningSystem()
        explanationEngine = RecommendationExplanationEngine()
        inference = OnDeviceInferenceEngine()
    }

    public func start() async {
        guard !started else { return }
        started = true
        await scope.activate(scope.activeScope)
        await deep.load()
        guard let snapshot = await persistence.load() else {
            logger.log("orchestrator", "no persisted learning state")
            return
        }
        await learning.replace(snapshot.profile)
        await continuous.restoreEvents(snapshot.recentEvents ?? [])
        if let persistedFeedback = snapshot.feedback {
            await feedback.restore(persistedFeedback)
        }
        await training.restore(from: snapshot.models)
        logger.log("orchestrator", "restored learning state v\(snapshot.schemaVersion)")
    }

    public func learn(_ event: ListeningEvent) async {
        await continuous.ingest(event)
        await deep.observe(event)
    }

    public func learn(_ events: [ListeningEvent]) async {
        await continuous.ingest(events)
        for event in events {
            await deep.observe(event)
        }
    }

    public func consume(_ summary: ListeningSessionSummary) async {
        await continuous.consume(summary)
    }

    public var profileRevision: Int {
        get async { await learning.snapshot().revision }
    }

    public func model(for objective: RecommendationObjective) async -> PersonalizationModel {
        await training.model(for: objective)
    }

    public func recommend(_ request: RecommendationRequest) async -> RecommendationResultBundle {
        let startedAt = Date()
        var request = request
        let strictSearchOrigin = SearchOriginIntelligence.isSearchOrigin(request)
        if strictSearchOrigin {
            request.policy.objective = .search
            request.policy.explorationRate = 0
            request.policy.diversityWeight = min(request.policy.diversityWeight, 0.2)
            request.policy.minimumConfidence = 0
            request.policy.avoidRecentlyRecommended = true
        }
        let profile = await learning.snapshot()
        if !strictSearchOrigin {
            request.policy = await intentShaped(request.policy, request: request, profile: profile)
        }
        let policy = request.policy
        let model = await training.model(for: policy.objective)
        let version = model.version

        if strictSearchOrigin {
            let drift = SessionDriftPreventionEngine.assess(request)
            guard drift.allowsAutomaticContinuation else {
                let reasonCounts = Dictionary(drift.reasons.map { ($0.rawValue, 1) }, uniquingKeysWith: +)
                let bundle = RecommendationResultBundle(
                    results: [],
                    objective: policy.objective,
                    modelVersion: version,
                    emptyReason: .allCandidatesExcluded,
                    generatedAt: Date(),
                    durationSeconds: Date().timeIntervalSince(startedAt),
                    isColdStart: false
                )
                await diagnostics.recordBundle(
                    candidateCount: 0,
                    resultCount: 0,
                    durationSeconds: bundle.durationSeconds,
                    emptyReason: bundle.emptyReason,
                    cacheHit: false,
                    contextualRejections: drift.reasons.count,
                    contextualRejectionReasons: reasonCounts
                )
                return bundle
            }
        }

        if let cached = await cache.cached(
            for: request,
            profile: profile,
            modelVersion: version,
            catalogGeneration: catalogGeneration
        ) {
            await noteServed(cached, for: request)
            await diagnostics.recordBundle(
                candidateCount: cached.results.count,
                resultCount: cached.results.count,
                durationSeconds: Date().timeIntervalSince(startedAt),
                emptyReason: cached.emptyReason,
                cacheHit: true
            )
            return cached
        }

        var candidates: [RecommendationCandidate]
        switch policy.objective {
        case .discovery:
            candidates = await discovery.candidates(
                for: request,
                profile: profile,
                catalog: catalog,
                limit: max(policy.limit * 4, 40)
            )
        case .rediscovery:
            candidates = await rediscovery.candidates(
                for: request,
                profile: profile,
                catalog: catalog,
                limit: max(policy.limit * 3, 30)
            )
        case .offlineMix:
            candidates = await offline.candidates(
                for: request,
                profile: profile,
                catalog: catalog,
                limit: max(policy.limit * 3, 30)
            )
        default:
            candidates = await retrieval.candidates(
                for: request,
                profile: profile,
                catalog: catalog,
                sequencer: sequence,
                graph: graph
            )
        }

        var isColdStart = false
        if candidates.isEmpty, !strictSearchOrigin {
            candidates = await coldStart.candidates(
                profile: profile,
                catalog: catalog,
                excluding: request.excludedItemIDs,
                limit: max(policy.limit * 3, 30)
            )
            isColdStart = !candidates.isEmpty
        }

        let filtered = candidates.filter { candidate in
            guard ContextualIntelligenceSystem.allows(candidate.item, in: request.context) else { return false }
            if policy.requiresDownloaded && !candidate.item.isDownloaded { return false }
            if !policy.allowExplicit && candidate.item.isExplicit { return false }
            return !negativeLearning.isExcluded(
                candidate.item,
                profile: profile,
                explicitlyExcluded: request.excludedItemIDs,
                now: request.context.date
            )
        }

        guard !filtered.isEmpty else {
            let reason: RecommendationEmptyReason = candidates.isEmpty
                ? (isColdStart ? .coldStart : .noCandidates)
                : (policy.requiresDownloaded ? .offlineUnavailable : .allCandidatesExcluded)
            let bundle = RecommendationResultBundle(
                results: [],
                objective: policy.objective,
                modelVersion: version,
                emptyReason: reason,
                generatedAt: Date(),
                durationSeconds: Date().timeIntervalSince(startedAt),
                isColdStart: isColdStart
            )
            await cache.store(
                bundle,
                for: request,
                profile: profile,
                modelVersion: version,
                catalogGeneration: catalogGeneration
            )
            await diagnostics.recordBundle(
                candidateCount: candidates.count,
                resultCount: 0,
                durationSeconds: bundle.durationSeconds,
                emptyReason: reason,
                cacheHit: false
            )
            return bundle
        }

        var prepared: [(item: MusicItem, vector: RecommendationFeatureVector, confidence: Double)] = []
        prepared.reserveCapacity(filtered.count)
        var strictAssessments: [String: RecommendationRelevanceAssessment] = [:]
        var strictRejectedCount = 0
        var strictRejectionReasons: [String: Int] = [:]
        for candidate in filtered {
            let candidateSignals = await signals(for: candidate, request: request, profile: profile)
            if strictSearchOrigin {
                guard let anchor = SearchOriginIntelligence.strictAnchor(for: request) else { continue }
                let sameArtist = !anchor.artistKey.isEmpty && anchor.artistKey == candidate.item.artistKey
                let artistRelationship: Double
                if sameArtist {
                    artistRelationship = 1
                } else if candidate.sources.contains(.relatedToArtist) {
                    artistRelationship = 0.45
                } else if candidate.sources.contains(.relatedToSeed) {
                    artistRelationship = 0.3
                } else {
                    artistRelationship = 0
                }
                let musicalFlow = candidateSignals.acousticSimilarity.map {
                    $0 * 0.65 + candidateSignals.similarity * 0.35
                } ?? candidateSignals.similarity
                var transitionEntries: [(value: Double, weight: Double)] = []
                if await sequence.hasTransitionEvidence(after: anchor) {
                    transitionEntries.append((candidateSignals.sequence, 0.6))
                }
                if let currentSeed = request.seedItem,
                   currentSeed.id != anchor.id,
                   await sequence.hasTransitionEvidence(after: currentSeed) {
                    let currentTransition = await sequence.likelihood(of: candidate.item, after: currentSeed)
                    transitionEntries.append((currentTransition, 0.4))
                }
                let transitionWeight = transitionEntries.reduce(0) { $0 + $1.weight }
                let transitionCompatibility = transitionWeight > 0
                    ? transitionEntries.reduce(0) { $0 + $1.value * $1.weight } / transitionWeight
                    : nil
                let anchorSignals = AnchorRelevanceSignals(
                    musicalFlow: musicalFlow,
                    genreCompatibility: ContextualPriorityEngine.genreCompatibility(anchor: anchor, candidate: candidate.item),
                    artistRelationship: artistRelationship,
                    moodEnergyCompatibility: candidateSignals.moodEnergyCompatibility,
                    transitionCompatibility: transitionCompatibility,
                    tempoRhythmCompatibility: candidateSignals.tempoRhythmCompatibility,
                    historicalPreference: RecommendationRelevanceGuard.historicalPreference(
                        candidate: candidate.item,
                        profile: profile,
                        now: request.context.date
                    )
                )
                let assessment = RecommendationRelevanceGuard.assess(
                    anchor: anchor,
                    candidate: candidate.item,
                    signals: anchorSignals,
                    sources: candidate.sources
                )
                guard assessment.passes else {
                    strictRejectedCount += 1
                    for reason in assessment.rejectionReasons {
                        strictRejectionReasons[reason.rawValue, default: 0] += 1
                    }
                    continue
                }
                strictAssessments[candidate.item.id] = assessment
            }
            let vector = scoring.features(
                for: candidate.item,
                request: request,
                profile: profile,
                signals: candidateSignals,
                now: request.context.date
            )
            prepared.append(
                (
                    item: candidate.item,
                    vector: vector,
                    confidence: inference.confidence(for: vector, model: model)
                )
            )
        }

        var scoredCandidates = scoring.scored(prepared, model: model, policy: policy)
        if strictSearchOrigin {
            scoredCandidates = prepared.compactMap { candidate in
                guard let assessment = strictAssessments[candidate.item.id] else { return nil }
                return ScoredCandidate(
                    item: candidate.item,
                    score: assessment.score,
                    vector: candidate.vector,
                    confidence: max(candidate.confidence, assessment.evidenceCoverage * 0.75)
                )
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.id < rhs.item.id
            }
        } else {
            scoredCandidates = await blendWithDeepPersonalization(scoredCandidates, request: request)
        }

        guard !scoredCandidates.isEmpty else {
            let bundle = RecommendationResultBundle(
                results: [],
                objective: policy.objective,
                modelVersion: version,
                emptyReason: .allCandidatesExcluded,
                generatedAt: Date(),
                durationSeconds: Date().timeIntervalSince(startedAt),
                isColdStart: isColdStart
            )
            await diagnostics.recordBundle(
                candidateCount: candidates.count,
                resultCount: 0,
                durationSeconds: bundle.durationSeconds,
                emptyReason: bundle.emptyReason,
                cacheHit: false,
                contextualRejections: strictRejectedCount,
                contextualRejectionReasons: strictRejectionReasons
            )
            return bundle
        }

        let recentlyRecommended = Set(
            profile.lastRecommended.filter {
                request.context.date.timeIntervalSince($0.value) < 5 * 86_400
            }.keys
        )
        let rankable = scoredCandidates.map {
            (item: $0.item, score: $0.score, vector: $0.vector)
        }
        let observed = await continuous.recentEvents(limit: 24).map(\.item)
        var continuationAlbums: Set<String> = []
        for item in ([request.seedItem] + observed.suffix(8)).compactMap({ $0 }) {
            let key = item.albumKey
            guard !key.isEmpty,
                  AlbumIntelligenceSystem.sequentialStrength(
                      albumKey: key, observed: observed, profile: profile
                  ) >= 0.6
            else { continue }
            continuationAlbums.insert(key)
        }
        let ranked: [RecommendationRankingEngine.Ranked]
        if strictSearchOrigin {
            ranked = Array(
                scoredCandidates
                    .map { candidate in
                        let repetitionPenalty = policy.avoidRecentlyRecommended && recentlyRecommended.contains(candidate.item.id) ? 0.8 : 1
                        return RecommendationRankingEngine.Ranked(
                            item: candidate.item,
                            score: candidate.score * repetitionPenalty,
                            vector: candidate.vector
                        )
                    }
                    .sorted { lhs, rhs in
                        if lhs.score != rhs.score { return lhs.score > rhs.score }
                        return lhs.item.id < rhs.item.id
                    }
                    .prefix(policy.limit)
            )
        } else {
            let outcome = ranking.rankWithDiagnostics(
                rankable,
                model: model,
                diversityWeight: policy.diversityWeight,
                diversity: .swift,
                policy: policy,
                recentlyRecommended: policy.avoidRecentlyRecommended ? recentlyRecommended : [],
                sequentialAlbumKeys: continuationAlbums
            )
            ranked = Array(outcome.ranked.prefix(policy.limit))
        }

        var results: [RecommendationResult] = []
        results.reserveCapacity(ranked.count)
        let confidenceByID = Dictionary(
            scoredCandidates.map { ($0.item.id, $0.confidence) },
            uniquingKeysWith: { first, _ in first }
        )
        let exploring = Set(
            scoredCandidates.filter(RecommendationScoringEngine.isExploration).map { $0.item.id }
        )
        for entry in ranked {
            let confidence = confidenceByID[entry.item.id] ?? 0
            let explanation = explanationEngine.explain(
                candidate: entry.item,
                features: entry.vector,
                model: model,
                context: RecommendationExplanationEngine.Context(
                    seed: SearchOriginIntelligence.strictAnchor(for: request) ?? request.seedItem,
                    profile: profile,
                    sources: candidates.first(where: { $0.item.id == entry.item.id })?.sources ?? [],
                    objective: policy.objective,
                    now: request.context.date,
                    allowUnplayedSeed: strictSearchOrigin
                )
            )
            let id = UUID().uuidString
            let result = RecommendationResult(
                item: entry.item,
                score: entry.score,
                confidence: confidence,
                explanation: explanation,
                recommendationID: id,
                modelVersion: version,
                isExploration: exploring.contains(entry.item.id)
            )
            results.append(result)
            await feedback.noteDisplayed(result, features: entry.vector)
        }
        await learning.noteRecommended(results.map(\.item.id), at: request.context.date)

        let bundle = RecommendationResultBundle(
            results: results,
            objective: policy.objective,
            modelVersion: version,
            emptyReason: results.isEmpty ? .allCandidatesExcluded : .none,
            generatedAt: Date(),
            durationSeconds: Date().timeIntervalSince(startedAt),
            isColdStart: isColdStart
        )
        await cache.store(
            bundle,
            for: request,
            profile: profile,
            modelVersion: version,
            catalogGeneration: catalogGeneration
        )
        await feedback.noteDisplayed(results)
        await diagnostics.recordBundle(
            candidateCount: candidates.count,
            resultCount: results.count,
            durationSeconds: bundle.durationSeconds,
            emptyReason: bundle.emptyReason,
            cacheHit: false,
            contextualRejections: strictRejectedCount,
            contextualRejectionReasons: strictRejectionReasons
        )
        scheduleAudioAnalysis(for: results.map(\.item))
        return bundle
    }

    public func noteServed(
        _ bundle: RecommendationResultBundle,
        for request: RecommendationRequest
    ) async {
        let profile = await learning.snapshot()
        for result in bundle.results {
            let candidate = RecommendationCandidate(item: result.item, sources: [])
            let candidateSignals = await signals(for: candidate, request: request, profile: profile)
            let vector = scoring.features(
                for: result.item,
                request: request,
                profile: profile,
                signals: candidateSignals,
                now: request.context.date
            )
            await feedback.noteDisplayed(result, features: vector)
        }
    }

    private func scheduleAudioAnalysis(for items: [MusicItem]) {
        guard !items.isEmpty else { return }
        let last = lastAnalysisKick
        let now = Date()
        guard now.timeIntervalSince(last) > 60 else { return }
        lastAnalysisKick = now
        let engine = audio
        let provider = catalog
        Task.detached(priority: .background) {
            for item in items.prefix(8) {
                guard item.isTrack else { continue }
                guard await engine.anyCachedFeatures(for: item.id) == nil else { continue }
                guard let decoded = await provider.audioSamples(for: item.id) else { continue }
                _ = await engine.features(
                    for: item.id,
                    version: decoded.version,
                    samples: decoded.samples,
                    sampleRate: decoded.sampleRate
                )
            }
        }
    }

    func intentShaped(
        _ original: RecommendationPolicy,
        request: RecommendationRequest,
        profile: UserMusicProfile
    ) async -> RecommendationPolicy {
        var policy = original
        switch request.consumer {
        case .home, .predictiveHome, .forYouRightNow, .quickPicks:
            break
        default:
            return policy
        }
        let estimate = ListeningIntentEngine.infer(
            events: await continuous.recentEvents(limit: 30),
            profile: profile,
            context: request.context
        )
        policy.explorationRate = PersonalizationAlgorithmEngine().explorationRate(
            policy: policy,
            profile: profile
        )
        guard estimate.confidence >= 0.5 else { return policy }
        switch estimate.intent {
        case .discovery:
            policy.explorationRate = max(policy.explorationRate, 0.35)
        case .repeatedFavorite, .familiar, .artistFocus, .albumFocus, .genreFocus:
            policy.explorationRate = min(policy.explorationRate, 0.05)
        default:
            break
        }
        return policy
    }

    /// Blends the native per-user score (taste embedding, playlist co-membership, search
    /// interest — all in C++) into the model score. Base scores are min-max normalized so the
    /// two scales can mix; the deep channel carries 25% of the final weight.
    private func blendWithDeepPersonalization(
        _ candidates: [ScoredCandidate],
        request: RecommendationRequest
    ) async -> [ScoredCandidate] {
        guard !candidates.isEmpty else { return candidates }
        let scores = candidates.map(\.score)
        guard let low = scores.min(), let high = scores.max(), high > low else { return candidates }
        let deepScores = await deep.scores(
            items: candidates.map(\.item),
            seed: request.seedItem,
            now: request.context.date
        )
        let deepWeight = 0.25
        var blended = candidates
        for index in blended.indices {
            let normalized = (scores[index] - low) / (high - low)
            blended[index] = ScoredCandidate(
                item: blended[index].item,
                score: normalized * (1 - deepWeight) + deepScores[index] * deepWeight,
                vector: blended[index].vector,
                confidence: blended[index].confidence,
                isExploration: blended[index].isExploration
            )
        }
        return blended
    }

    private func signals(
        for candidate: RecommendationCandidate,
        request: RecommendationRequest,
        profile: UserMusicProfile
    ) async -> CandidateSignals {
        let strictAnchor = SearchOriginIntelligence.strictAnchor(for: request)
        let comparisonSeed = strictAnchor ?? request.seedItem
        let candidateFeatures = strictAnchor == nil ? nil : await audio.anyCachedFeatures(for: candidate.item.id)
        let anchorFeatures: RKAudioFeatures? = if let strictAnchor {
            await audio.anyCachedFeatures(for: strictAnchor.id)
        } else {
            nil
        }
        let seedAnalysis: RKAudioFeatures?
        if let anchorFeatures {
            seedAnalysis = anchorFeatures
        } else if let seed = request.seedItem {
            seedAnalysis = await audio.anyCachedFeatures(for: seed.id)
        } else {
            seedAnalysis = nil
        }
        let candidateAnalysis: RKAudioFeatures?
        if let candidateFeatures {
            candidateAnalysis = candidateFeatures
        } else {
            candidateAnalysis = await audio.anyCachedFeatures(for: candidate.item.id)
        }
        let similarity: Double = await {
            guard let seed = comparisonSeed, seed.id != candidate.item.id else { return 0 }
            let metadata = MusicSimilarityEngine.metadataSimilarity(seed, candidate.item)
            let behavioral = await graph.weight(
                from: seed.id,
                to: candidate.item.id,
                kind: .userCoOccurrence
            )
            if metadata > 0 || behavioral > 0 {
                return max(metadata, behavioral)
            }
            let embeddings = MusicEmbeddingEngine()
            let cosine = MusicSimilarityEngine.similarity(
                embeddings.embed(item: seed, analysis: seedAnalysis),
                embeddings.embed(item: candidate.item, analysis: candidateAnalysis)
            )
            return AffinityMath.clamp(max(0, cosine) * 0.6, 0, 1)
        }()
        let sequence = await self.sequence.likelihood(of: candidate.item, after: comparisonSeed)
        let negative = negativeLearning.penalty(
            for: candidate.item,
            profile: profile,
            explicitlyExcluded: request.excludedItemIDs,
            now: request.context.date
        )
        let novelty: Double = profile.playCounts[candidate.item.id, default: 0] == 0 ? 1 : 0
        return CandidateSignals(
            similarity: similarity,
            sequence: sequence,
            negative: negative,
            novelty: novelty,
            acousticSimilarity: strictAnchor == nil ? nil : ContextualPriorityEngine.acousticSimilarity(anchorFeatures, candidateFeatures),
            moodEnergyCompatibility: strictAnchor == nil ? nil : ContextualPriorityEngine.moodEnergyCompatibility(anchorFeatures, candidateFeatures),
            tempoRhythmCompatibility: strictAnchor == nil ? nil : ContextualPriorityEngine.tempoRhythmCompatibility(anchorFeatures, candidateFeatures)
        )
    }

    @discardableResult
    public func record(_ observed: RecommendationFeedback) async -> Bool {
        await feedback.record(observed)
    }

    public func feedbackStatistics() async -> RecommendationFeedbackSystem.Statistics {
        await feedback.statistics()
    }

    public func evaluate(_ objective: RecommendationObjective) async -> RecommendationExperimentSystem.Comparison? {
        let records = await feedback.trainingRecords(limit: 5_000)
        let live = await training.model(for: objective)
        return await Task.detached(priority: .utility) { () -> RecommendationExperimentSystem.Comparison? in
            let evaluation = RecommendationEvaluationSystem()
            let experiment = RecommendationExperimentSystem()
            let split = evaluation.split(records, objective: objective)
            guard !split.evaluation.examples.isEmpty else { return nil }
            var candidate = PersonalizationModel.untrained(objective: objective)
            let examples = PersonalizationModelTrainer().examples(
                from: split.training,
                objective: objective
            )
            guard examples.count >= MusicModelTrainingSystem.minimumTrainingExamples else { return nil }
            _ = IncrementalModelTrainer().train(model: &candidate, examples: examples)
            guard let baseline = evaluation.baselineResults(
                dataset: split.evaluation,
                model: live
            )["untrained"] else { return nil }
            let candidateResult = evaluation.evaluate(dataset: split.evaluation) {
                candidate.score($0)
            }
            return experiment.compare(baseline: baseline, candidate: candidateResult)
        }.value
    }

    public func flush() async {
        await deep.save()
        await continuous.flush()
        _ = await persistence.save(
            models: training.activeModels(),
            safeUserScope: scope.activeScope.identifier,
            feedback: feedback.exportState()
        )
    }

    public func deleteAllLearning() async {
        _ = await privacy.deleteAllLearning()
        await learning.reset()
        await patterns.reset()
        await sequence.reset()
        await continuous.clearReplayWindow()
        await graph.removeAll()
        await audio.clear()
        await registry.purge()
        await training.purge()
        await feedback.clear()
        await cache.invalidateAll()
        await deep.reset()
    }

    public func catalogDidChange() {
        catalogGeneration += 1
        Task { await cache.invalidateAll() }
    }

    public func diagnosticsSnapshot() async -> RecommendationDiagnosticsSystem.Snapshot {
        await diagnostics.current()
    }
}
