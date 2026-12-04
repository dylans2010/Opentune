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
        // The durable store points at the active scope before anything
        // is read, so the first launch never targets the legacy,
        // scope-less file.
        await scope.activate(scope.activeScope)
        guard let snapshot = await persistence.load() else {
            logger.log("orchestrator", "no persisted learning state")
            return
        }
        await learning.replace(snapshot.profile)
        if let persistedFeedback = snapshot.feedback {
            await feedback.restore(persistedFeedback)
        }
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
            // A cached bundle was displayed too: it must be registered
            // as displayed (with its features) or no outcome can ever be
            // recorded for it. The vectors are recomputed from the same
            // deterministic feature path the first request used.
            for result in cached.results {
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

        // Signals and features are computed sequentially. A task group
        // around this work is not parallel: every candidate awaits the
        // same actor-bound engines, so the honest form of the same
        // computation is an explicit loop.
        var prepared: [(item: MusicItem, vector: RecommendationFeatureVector, confidence: Double)] = []
        prepared.reserveCapacity(filtered.count)
        for candidate in filtered {
            let candidateSignals = await signals(for: candidate, request: request, profile: profile)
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

        // The scoring engine applies the whole request policy: the
        // minimum-confidence floor and the exploration quota.
        let scoredCandidates = scoring.scored(prepared, model: model, policy: policy)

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
                cacheHit: false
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
        // Diversity is applied exactly once, in the Swift engine: the
        // kernel stage leaves diversification to it, and the adjusted
        // scores are the order-determining values.
        let outcome = ranking.rankWithDiagnostics(
            rankable,
            model: model,
            diversityWeight: policy.diversityWeight,
            diversity: .swift,
            policy: policy,
            recentlyRecommended: policy.avoidRecentlyRecommended ? recentlyRecommended : []
        )
        // The Swift ranking stage already ran the single diversity pass
        // and returned order-determining scores, so the orchestrator only
        // applies the request limit here.
        let ranked = Array(outcome.ranked.prefix(policy.limit))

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
                isExploration: exploring.contains(entry.item.id)
            )
            results.append(result)
            await feedback.noteDisplayed(result, features: entry.vector)
        }
        // Served recommendations are recorded, so the next request's
        // anti-repetition penalty actually fires.
        await learning.noteRecommended(results.map(\.recommendationID), at: request.context.date)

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

    /// Records an outcome for a generated recommendation. Returns false
    /// when the recommendation is unknown or was never displayed. The
    /// feature vector is owned by the feedback system alone.
    @discardableResult
    public func record(_ observed: RecommendationFeedback) async -> Bool {
        await feedback.record(observed)
    }

    public func feedbackStatistics() async -> RecommendationFeedbackSystem.Statistics {
        await feedback.statistics()
    }

    /// Chronological evaluation against a baseline that is never the live
    /// model: the baseline is the training-split-only untrained model, so
    /// the evaluation window never trains the model it is compared with.
    /// The CPU work runs off the orchestrator actor, so a long evaluation
    /// does not block recommendations or learning (head-of-line blocking).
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
        await continuous.flush()
        // The profile flush also carries the feedback state, so displayed
        // ids and recorded outcomes survive a relaunch.
        _ = await persistence.save(
            models: training.activeModels(),
            safeUserScope: scope.activeScope.identifier,
            feedback: feedback.exportState()
        )
    }

    /// Deletes all learned state for the active scope, including the
    /// trained models, so the next flush cannot resurrect them.
    public func deleteAllLearning() async {
        _ = await privacy.deleteAllLearning()
        await learning.reset()
        await patterns.reset()
        await sequence.reset()
        await registry.purge()
        await training.purge()
        await feedback.clear()
        await cache.invalidateAll()
    }

    /// The catalog changed shape (items added or removed): every cached
    /// bundle is stale from this moment on.
    public func catalogDidChange() {
        catalogGeneration += 1
        Task { await cache.invalidateAll() }
    }

    public func diagnosticsSnapshot() async -> RecommendationDiagnosticsSystem.Snapshot {
        await diagnostics.current()
    }
}
