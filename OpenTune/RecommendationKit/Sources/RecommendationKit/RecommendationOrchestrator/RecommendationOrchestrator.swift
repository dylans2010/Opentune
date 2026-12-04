import Foundation

/// The single entry point into the recommendation pipeline.
///
/// It coordinates the learned profile, candidate retrieval, scoring,
/// ranking, diversity, explanations, feedback and training, and it
/// exposes one stable result shape to the application. It does not
/// render UI, does not play music, and never invents a recommendation
/// when the catalog has nothing real to return.
public actor RecommendationOrchestrator {
    public nonisolated let catalog: any RecommendationCatalog
    public nonisolated let storage: any RecommendationStorageLocation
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

    private var featureVectors: [String: RecommendationFeatureVector] = [:]
    private var featureOrder: [String] = []
    private var catalogGeneration = 0
    private var started = false

    /// Builds the full stack for one user scope. Everything is local and
    /// the caller supplies the catalog provider and the storage roots.
    public init(
        catalog: any RecommendationCatalog,
        storage: any RecommendationStorageLocation,
        scopeIdentifier: String = "default",
        logger: any RecommendationLogger = NoRecommendationLogger(),
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler()
    ) {
        self.catalog = catalog
        self.storage = storage
        self.logger = logger

        let scope = IndividualPersonalizationSystem(
            scopeIdentifier: scopeIdentifier,
            storage: storage,
            logger: logger
        )
        let learning = UserMusicLearningSystem()
        let patterns = ListeningPatternEngine()
        let sequence = MusicSequencePredictionEngine()
        let feedback = RecommendationFeedbackSystem()
        let registry = RecommendationModelRegistry()
        let persistence = RecommendationPersistenceSystem(storage: storage, logger: logger)
        let diagnostics = RecommendationDiagnosticsSystem()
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
        self.privacy = RecommendationPrivacySystem(persistence: persistence, scope: scope, logger: logger)

        retrieval = CandidateRetrievalEngine()
        discovery = MusicDiscoveryEngine()
        rediscovery = MusicRediscoveryEngine()
        coldStart = ColdStartLearningSystem()
        offline = OfflineRecommendationEngine()
        scoring = RecommendationScoringEngine()
        ranking = RecommendationRankingEngine()
        diversity = RecommendationDiversityEngine()
        negativeLearning = NegativeLearningSystem()
        explanationEngine = RecommendationExplanationEngine()
        inference = OnDeviceInferenceEngine()
    }

    /// Loads the persisted profile and models once. Safe to call twice.
    public func start() async {
        guard !started else { return }
        started = true
        guard let snapshot = await persistence.load() else {
            logger.log("orchestrator", "no persisted learning state")
            return
        }
        await learning.replace(snapshot.profile)
        await training.restore(from: snapshot.models)
        logger.log("orchestrator", "restored learning state v\(snapshot.schemaVersion)")
    }

    public func learn(_ event: ListeningEvent) async {
        await continuous.ingest(event)
    }

    public func learn(_ events: [ListeningEvent]) async {
        await continuous.ingest(events)
    }

    /// Records a session summary (consolidates artist reputation).
    public func consume(_ summary: ListeningSessionSummary) async {
        await continuous.consume(summary)
    }

    public var profileRevision: Int {
        get async { await learning.snapshot().revision }
    }

    public func model(for objective: RecommendationObjective) async -> PersonalizationModel {
        await training.model(for: objective)
    }

    /// Generates a recommendation bundle for one request.
    public func recommend(_ request: RecommendationRequest) async -> RecommendationResultBundle {
        let startedAt = Date()
        let policy = request.policy
        let profile = await learning.snapshot()
        let model = await training.model(for: policy.objective)
        let version = model.version

        if let cached = await cache.cached(
            for: request,
            profile: profile,
            modelVersion: version,
            catalogGeneration: catalogGeneration
        ) {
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
            candidates = await retrieval.candidates(for: request, profile: profile, catalog: catalog)
        }

        var isColdStart = false
        if candidates.isEmpty {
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

        let scored = await withTaskGroup(of: (MusicItem, RecommendationFeatureVector, Double).self) { group in
            for candidate in filtered {
                let candidateSignals = await signals(for: candidate, request: request, profile: profile)
                let vector = scoring.features(
                    for: candidate.item,
                    request: request,
                    profile: profile,
                    signals: candidateSignals,
                    now: request.context.date
                )
                let score = scoring.score(vector, model: model, policy: policy)
                group.addTask { (candidate.item, vector, score) }
            }
            var collected: [(MusicItem, RecommendationFeatureVector, Double)] = []
            for await entry in group { collected.append(entry) }
            return collected
        }

        let recentlyRecommended = Set(
            profile.lastRecommended.filter {
                request.context.date.timeIntervalSince($0.value) < 5 * 86_400
            }.keys
        )
        let rankable = scored.map {
            (item: $0.0, score: $0.2, vector: $0.1)
        }
        let ranked = diversity.rerank(
            ranking.rank(rankable, model: model, diversityWeight: policy.diversityWeight),
            limit: policy.limit,
            policy: policy,
            recentlyRecommended: policy.avoidRecentlyRecommended ? recentlyRecommended : []
        )

        var results: [RecommendationResult] = []
        results.reserveCapacity(ranked.count)
        for entry in ranked {
            let confidence = inference.confidence(for: entry.vector, model: model)
            let explanation = explanationEngine.explain(
                candidate: entry.item,
                features: entry.vector,
                model: model,
                context: RecommendationExplanationEngine.Context(
                    seed: request.seedItem,
                    profile: profile,
                    sources: candidates.first(where: { $0.item.id == entry.item.id })?.sources ?? [],
                    now: request.context.date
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
                isExploration: entry.vector[.novelty] >= 0.8
            )
            results.append(result)
            rememberFeatures(entry.vector, for: id)
        }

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
            cacheHit: false
        )
        return bundle
    }

    private func signals(
        for candidate: RecommendationCandidate,
        request: RecommendationRequest,
        profile: UserMusicProfile
    ) async -> CandidateSignals {
        let similarity: Double = {
            guard let seed = request.seedItem, seed.id != candidate.item.id else { return 0 }
            return MusicSimilarityEngine.metadataSimilarity(seed, candidate.item)
        }()
        let sequence = await self.sequence.likelihood(of: candidate.item, after: request.seedItem)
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
            novelty: novelty
        )
    }

    private func rememberFeatures(_ vector: RecommendationFeatureVector, for id: String) {
        featureVectors[id] = vector
        featureOrder.append(id)
        if featureOrder.count > 2_000 {
            let overflow = featureOrder.count - 1_500
            for removed in featureOrder.prefix(overflow) { featureVectors.removeValue(forKey: removed) }
            featureOrder.removeFirst(overflow)
        }
    }

    /// Records an outcome for a generated recommendation. Returns false
    /// when the recommendation is unknown or was never displayed.
    @discardableResult
    public func record(_ observed: RecommendationFeedback) async -> Bool {
        guard let vector = featureVectors[observed.recommendationID] else { return false }
        return await feedback.record(observed, features: vector)
    }

    public func feedbackStatistics() async -> RecommendationFeedbackSystem.Statistics {
        await feedback.statistics()
    }

    /// Chronological evaluation against the untrained baseline.
    public func evaluate(_ objective: RecommendationObjective) async -> RecommendationExperimentSystem.Comparison? {
        let records = await feedback.trainingRecords(limit: 5_000)
        let evaluation = RecommendationEvaluationSystem()
        let split = evaluation.split(records, objective: objective)
        guard !split.evaluation.isEmpty else { return nil }
        var candidate = PersonalizationModel.untrained(objective: objective)
        let examples = PersonalizationModelTrainer().examples(from: split.training, objective: objective)
        guard examples.count >= 4 else { return nil }
        _ = IncrementalModelTrainer().train(model: &candidate, examples: examples)
        let current = await training.model(for: objective)
        let baselineResult = evaluation.evaluate(dataset: split.evaluation) { current.score($0) }
        let candidateResult = evaluation.evaluate(dataset: split.evaluation) { candidate.score($0) }
        return RecommendationExperimentSystem().compare(
            baseline: baselineResult,
            candidate: candidateResult
        )
    }

    public func flush() async {
        await continuous.flush()
    }

    /// Deletes all learned state for the active scope.
    public func deleteAllLearning() async {
        _ = await privacy.deleteAllLearning()
        await learning.reset()
        await patterns.reset()
        await sequence.reset()
        await registry.purge()
        await feedback.clear()
        await cache.invalidateAll()
        featureVectors.removeAll()
        featureOrder.removeAll()
        await training.restore(from: [])
    }

    public func diagnosticsSnapshot() async -> RecommendationDiagnosticsSystem.Snapshot {
        await diagnostics.current()
    }
}
