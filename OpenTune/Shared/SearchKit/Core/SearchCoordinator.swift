import Foundation
import OpenTuneCore

actor SearchCoordinator {
    private struct ActiveSearch {
        var generation: UInt64
        var request: SearchProviderRequest
        var category: SearchCategory
        var plan: SemanticSearchPlan?
        var pool: [SearchCandidate] = []
        var ranked: [SearchRankedResult] = []
        var continuations: [SearchSourceID: String] = [:]
        var failed: Set<SearchSourceID> = []
        var isOffline = false
        var servedFromCache = false
        var removedDuplicates = 0
        var context: SearchRankingContext
        var filters = SearchQueryFilters()
        var displayText = ""

        var query: SearchAnalyzedQuery { request.query }
        var intent: SearchIntent { request.intent }
    }

    private static let localSources: Set<SearchSourceID> = [.library, .downloads, .localIndex, .lyrics]

    let configuration: SearchConfiguration
    let index: SearchIndex
    let lyrics: LyricsSearchEngine
    let cache: SearchCacheStore
    let providers: SearchProviderEngine
    let libraryStore: SearchLibraryStore

    private let analyzer = SearchQueryAnalyzer()
    private let intentEngine = SearchIntentEngine()
    private let semantic = SemanticSearchEngine()
    private let ranking = SearchRankingEngine()
    private let deduplicator = SearchDeduplicationEngine()
    private let autocomplete: SearchAutocompleteEngine
    private let catalog: any SearchProvider
    private let metadataProvider: (any SearchProvider)?
    private let governor: SearchWorkloadGovernor
    private let diagnostics = SearchDiagnostics.shared
    private let clock = ContinuousClock()

    private var active: ActiveSearch?
    private var latestGeneration: UInt64 = 0
    private var personalization: (revision: Int, counts: [String: Int], context: SearchPersonalizationContext)?
    private var synchronizedRevision: Int?
    private var isSynchronizing = false
    private var didIngestCachedLyrics = false

    init(
        configuration: SearchConfiguration,
        libraryStore: SearchLibraryStore,
        cache: SearchCacheStore = .shared,
        governor: SearchWorkloadGovernor = .shared
    ) {
        self.configuration = configuration
        self.libraryStore = libraryStore
        self.cache = cache
        self.governor = governor
        let index = SearchIndex(configuration: configuration)
        let lyrics = LyricsSearchEngine(index: index)
        let catalog = CatalogSearchProvider()
        var registered: [any SearchProvider] = [
            LibrarySearchProvider(offline: OfflineSearchEngine(index: index), library: libraryStore),
            catalog
        ]
        #if os(iOS)
        let metadata: (any SearchProvider)? = MusicBrainzSearchProvider()
        #else
        let metadata: (any SearchProvider)? = nil
        #endif
        if configuration.enabledCategories.contains(.lyrics) {
            registered.append(LyricsSearchProvider(engine: lyrics))
        }
        if configuration.enabledCategories.contains(.radio) {
            registered.append(RadioSearchProvider())
        }
        let providers = SearchProviderEngine(providers: registered, configuration: configuration)
        self.index = index
        self.lyrics = lyrics
        self.catalog = catalog
        self.metadataProvider = metadata
        self.providers = providers
        self.autocomplete = SearchAutocompleteEngine(index: index, providers: providers, cache: cache, configuration: configuration)
    }

    nonisolated func results(
        for text: String,
        category: SearchCategory,
        generation: UInt64,
        remoteDelay: Duration,
        selectionCounts: [String: Int],
        isInteractive: Bool = true
    ) -> AsyncStream<SearchResultsSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            let task = Task { [weak self] in
                await self?.run(
                    text: text, category: category, generation: generation, remoteDelay: remoteDelay,
                    selectionCounts: selectionCounts, isInteractive: isInteractive, continuation: continuation
                )
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func searchOnce(_ text: String, category: SearchCategory, generation: UInt64) async -> SearchResultsSnapshot {
        var last = SearchResultsSnapshot.idle(generation: generation)
        for await snapshot in results(for: text, category: category, generation: generation, remoteDelay: .zero, selectionCounts: [:], isInteractive: false) {
            last = snapshot
        }
        return last
    }

    func remoteDelay(for text: String, category: SearchCategory) async -> Duration {
        let query = analyzer.analyze(text)
        guard !query.isEmpty else { return .zero }
        let online = await NetworkMonitor.shared.isOnline
        let key = SearchCacheKey(query: query, category: category, providerSignature: await providers.providerSignature, isOffline: !online)
        let cached = await cache.results(for: key) != nil
        return governor.debounce(forQueryLength: query.trimmed.count, hasCachedResult: cached, configuration: configuration)
    }

    func suggestionStream(for input: String, history: [SearchSuggestion], allowsRemote: Bool) async -> AsyncStream<[SearchSuggestion]> {
        await index.prepare()
        let online = await NetworkMonitor.shared.isOnline
        var personal = await index.learnedSuggestions(matching: input, limit: 2)
        let known = Set(personal.map(\.id))
        personal.append(contentsOf: history.filter { !known.contains($0.id) })
        return await autocomplete.suggestions(for: input, history: personal, allowsRemote: allowsRemote && online)
    }

    func loadMore(generation: UInt64) async -> SearchResultsSnapshot? {
        guard var state = active, state.generation == generation, let token = state.continuations[.catalog] else { return nil }
        do {
            let page = try await providers.loadMore(from: .catalog, continuation: token, request: state.request)
            guard !Task.isCancelled, latestGeneration == generation else {
                diagnostics.count(.staleResultDropped)
                return nil
            }
            state.pool.append(contentsOf: page.candidates)
            state.continuations[.catalog] = page.candidates.isEmpty ? nil : page.continuation
            let snapshot = makeSnapshot(&state, phase: .complete)
            active = state
            return snapshot
        } catch {
            return nil
        }
    }

    func synchronizeLibraryIfNeeded() async -> Bool {
        let library = libraryStore.current()
        guard library.revision >= 0, synchronizedRevision != library.revision else { return true }
        guard !isSynchronizing else { return false }
        if synchronizedRevision != nil, !governor.policy.allowsIndexMaintenance { return false }
        isSynchronizing = true
        defer { isSynchronizing = false }
        await index.prepare()
        await index.synchronize(with: library)
        guard !Task.isCancelled else { return false }
        synchronizedRevision = library.revision
        if !didIngestCachedLyrics, governor.policy.allowsIndexMaintenance, configuration.enabledCategories.contains(.lyrics) {
            didIngestCachedLyrics = true
            await lyrics.ingestCachedLyrics(for: library.recentlyPlayed + library.songs)
        }
        return true
    }

    func ingestLyrics(_ value: Lyrics, translatedLines: [String]?, for song: Song) async {
        guard configuration.enabledCategories.contains(.lyrics) else { return }
        await index.prepare()
        await lyrics.ingest(value, translatedLines: translatedLines, for: song)
    }

    func learn(selection entity: SearchEntity, queryText: String) async {
        let query = analyzer.analyze(queryText)
        guard !query.isEmpty else { return }
        await index.prepare()
        await index.recordSelection(entity, queryKeys: SearchLearning.keys(for: query))
    }

    func frequentSelections(limit: Int) async -> [SearchEntity] {
        await index.prepare()
        return await index.frequentSelections(limit: limit)
    }

    func forgetLearning() async {
        await index.clearLearning()
    }

    func performMaintenanceIfDue() async {
        guard governor.policy.allowsIndexMaintenance else { return }
        let metrics = await index.metrics()
        if let last = metrics.lastMaintenance, Date().timeIntervalSince(last) < 24 * 3600 { return }
        await index.performMaintenance()
        await cache.pruneCache()
    }

    func releaseMemory(aggressive: Bool) async {
        await cache.trimMemory(aggressive: aggressive)
        personalization = nil
        SemanticSearchEngine.releaseMemory()
        if aggressive {
            await index.releaseMemory()
            if let state = active, state.generation != latestGeneration { active = nil }
            if var state = active {
                state.pool = Array(state.pool.prefix(governor.policy.retainedResultLimit))
                active = state
            }
        }
    }

    func apply(_ policy: SearchWorkloadPolicy) async {
        await providers.apply(policy)
        await cache.apply(policy)
    }

    func resetIndex() async {
        await index.reset()
        synchronizedRevision = nil
    }

    func indexMetrics() async -> SearchIndexMetrics {
        await index.metrics()
    }

    private func run(
        text: String,
        category: SearchCategory,
        generation: UInt64,
        remoteDelay: Duration,
        selectionCounts: [String: Int],
        isInteractive: Bool,
        continuation: AsyncStream<SearchResultsSnapshot>.Continuation
    ) async {
        let started = clock.now
        if isInteractive { latestGeneration = max(latestGeneration, generation) }
        let operators = SearchQueryOperators.parse(text)
        let query = diagnostics.measureSync(.queryProcessing) { analyzer.analyze(operators.text) }
        guard !query.isEmpty else {
            continuation.yield(.idle(generation: generation))
            return
        }
        await index.prepare()
        let evidence = await index.evidence(for: query)
        guard !Task.isCancelled else { return }
        let intent = intentEngine.classify(query, category: category, evidence: evidence)
        let online = await NetworkMonitor.shared.isOnline
        let library = libraryStore.current()
        let request = SearchProviderRequest(
            query: query,
            intent: intent,
            category: category,
            remoteText: Self.remoteText(for: query, intent: intent),
            limit: configuration.localResultLimit
        )
        let learned = await index.learnedContext(for: query)
        var personalization = personalizationContext(for: library, counts: selectionCounts)
        personalization.learned = learned.context
        var state = ActiveSearch(
            generation: generation,
            request: request,
            category: category,
            plan: semantic.plan(for: query, intent: intent),
            context: SearchRankingContext(personalization: personalization, now: Date(), configuration: configuration)
        )
        state.isOffline = !online
        state.filters = operators.filters
        state.displayText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        state.pool.append(contentsOf: learned.candidates)
        if let plan = state.plan {
            state.pool.append(contentsOf: semantic.localCandidates(for: plan, query: query, library: library, limit: configuration.localResultLimit))
        }

        func publish(_ phase: SearchPhase) {
            guard !Task.isCancelled else { return }
            continuation.yield(makeSnapshot(&state, phase: phase))
        }

        let needsRemote = online && !intent.isLocalOnly
        for await event in await providers.events(for: request, isOnline: false) {
            guard !Task.isCancelled else { return }
            if case let .page(_, page) = event {
                state.pool.append(contentsOf: page.candidates)
            }
        }
        guard !Task.isCancelled else { return }
        if !state.pool.isEmpty || !needsRemote { publish(needsRemote ? .partial : .complete) }

        var revalidate = needsRemote
        var cacheKey: SearchCacheKey?
        if needsRemote {
            let key = SearchCacheKey(query: query, category: category, providerSignature: await providers.providerSignature, isOffline: false)
            cacheKey = key
            if let cached = await cache.results(for: key) {
                guard !Task.isCancelled else { return }
                state.servedFromCache = true
                state.pool.append(contentsOf: cached.value.candidates.compactMap(Self.remoteOnly))
                for (source, token) in cached.value.continuations {
                    if let id = SearchSourceID(rawValue: source) { state.continuations[id] = token }
                }
                if cached.isFresh { revalidate = false }
                publish(revalidate ? .partial : .complete)
            }
        }

        var remoteSucceeded = false
        if revalidate {
            if remoteDelay > .zero {
                try? await Task.sleep(for: remoteDelay)
                guard !Task.isCancelled else { return }
            }
            for await event in await providers.events(for: request, isOnline: true, includingLocal: false) {
                guard !Task.isCancelled else { return }
                switch event {
                case let .page(source, page):
                    state.pool.append(contentsOf: page.candidates)
                    state.continuations[source] = page.continuation
                    state.failed.remove(source)
                    if source == .catalog { remoteSucceeded = true }
                    publish(.partial)
                case let .failed(source, error):
                    if error != .cancelled { state.failed.insert(source) }
                case .finished:
                    continue
                }
            }
            guard !Task.isCancelled else { return }
            if let plan = state.plan, state.failed.isEmpty {
                await appendSemanticResults(plan: plan, to: &state)
                guard !Task.isCancelled else { return }
            }
        }

        let final = makeSnapshot(&state, phase: .complete)
        continuation.yield(final)
        if isInteractive, latestGeneration == generation { active = state }
        diagnostics.record(.totalSearch, duration: clock.now - started)

        guard revalidate, let cacheKey, !Task.isCancelled else { return }
        let remoteCandidates = state.pool.compactMap(Self.remoteOnly)
        if remoteSucceeded, !remoteCandidates.isEmpty {
            var tokens: [String: String] = [:]
            for (source, token) in state.continuations { tokens[source.rawValue] = token }
            await cache.store(remoteCandidates, continuations: tokens, for: cacheKey, isComplete: state.failed.isEmpty)
            let entities = remoteCandidates.map(\.entity).filter { $0.kind != .radioStation }
            await cache.storeEntities(entities)
            if governor.policy.allowsIndexMaintenance, !Task.isCancelled {
                await index.ingestCatalog(entities)
            }
        } else if final.isEmpty, state.failed.isEmpty {
            await cache.storeNegative(for: cacheKey)
        }

        // Optional metadata runs after the main results are complete, so it
        // never keeps the searching indicator or the first rows waiting.
        if isInteractive, latestGeneration == generation, let metadataProvider {
            let metadata = await deferredMetadata(using: metadataProvider, request: request)
            guard !Task.isCancelled, latestGeneration == generation, !metadata.isEmpty else { return }
            state.pool.append(contentsOf: metadata)
            let enriched = makeSnapshot(&state, phase: .complete)
            guard !Task.isCancelled, latestGeneration == generation else { return }
            active = state
            continuation.yield(enriched)
        }
    }

    private func deferredMetadata(
        using provider: any SearchProvider, request: SearchProviderRequest
    ) async -> [SearchCandidate] {
        do {
            let page = try await withSearchTimeout(.seconds(1.5)) {
                try await provider.search(request)
            }
            return page.candidates
        } catch {
            return []
        }
    }

    private func appendSemanticResults(plan: SemanticSearchPlan, to state: inout ActiveSearch) async {
        let policy = governor.policy
        let refined = policy.allowsSemanticAnalysis ? await semantic.enhancedPlan(plan, query: state.query) : plan
        guard !Task.isCancelled else { return }
        state.plan = refined
        let primary = SearchText.normalizedKey(state.request.remoteText)
        let extras = refined.remoteQueries.filter { SearchText.normalizedKey($0) != primary }.prefix(2)
        guard !extras.isEmpty else { return }
        let base = state.request
        let catalog = self.catalog
        let pages = await withTaskGroup(of: [SearchCandidate].self) { group -> [[SearchCandidate]] in
            for text in extras {
                group.addTask {
                    var request = base
                    request.remoteText = text
                    request.category = .songs
                    return (try? await catalog.search(request).candidates) ?? []
                }
            }
            var collected: [[SearchCandidate]] = []
            for await page in group { collected.append(page) }
            return collected
        }
        for page in pages { state.pool.append(contentsOf: page) }
    }

    private func makeSnapshot(_ state: inout ActiveSearch, phase: SearchPhase) -> SearchResultsSnapshot {
        var pool = state.pool
        if let plan = state.plan {
            pool = semantic.scored(pool, plan: plan, query: state.query)
        }
        let deduplicated = deduplicator.deduplicate(pool)
        if deduplicated.removedCount > state.removedDuplicates {
            diagnostics.count(.duplicatesRemoved, by: deduplicated.removedCount - state.removedDuplicates)
            state.removedDuplicates = deduplicated.removedCount
        }
        let candidates = deduplicated.unique
        let ranked = diagnostics.measureSync(.ranking) {
            ranking.stabilized(
                ranking.rank(candidates, query: state.query, intent: state.intent, category: state.category, context: state.context),
                against: state.ranked
            )
        }
        let filters = state.filters
        let filtered = filters.isEmpty ? ranked : ranked.filter(filters.matches)
        state.ranked = Array(filtered.prefix(governor.policy.retainedResultLimit))
        let assembled = ranking.assemble(
            state.ranked, query: state.query, intent: state.intent, category: state.category, configuration: configuration
        )
        var spelling: String?
        if let best = assembled.topResult ?? state.ranked.first, best.tier == .fuzzy, best.relevance >= 0.75,
           SearchText.normalizedKey(best.entity.title) != state.query.normalized {
            spelling = best.entity.title
        }
        return SearchResultsSnapshot(
            generation: state.generation,
            queryText: state.filters.isEmpty ? state.query.trimmed : state.displayText,
            category: state.category,
            intent: state.intent,
            topResult: assembled.topResult,
            sections: assembled.sections,
            phase: phase,
            isOffline: state.isOffline,
            failedSources: state.failed,
            canLoadMore: state.category != .all && state.continuations[.catalog] != nil,
            servedFromCache: state.servedFromCache,
            spellingSuggestion: spelling,
            activeFilters: state.filters.summary
        )
    }

    private func personalizationContext(for library: SearchLibrarySnapshot, counts: [String: Int]) -> SearchPersonalizationContext {
        if let cached = personalization, cached.revision == library.revision, cached.counts == counts {
            return cached.context
        }
        let context = SearchPersonalizationContext(library: library, selectionCounts: counts)
        personalization = (library.revision, counts, context)
        return context
    }

    private static func remoteText(for query: SearchAnalyzedQuery, intent: SearchIntent) -> String {
        if intent.listKind != nil, !query.contentText.isEmpty { return query.contentText }
        if query.typeHint != nil, !query.contentText.isEmpty, !query.isNaturalLanguage { return query.contentText }
        return query.trimmed
    }

    private static func remoteOnly(_ candidate: SearchCandidate) -> SearchCandidate? {
        let remote = candidate.sources.subtracting(localSources)
        guard !remote.isEmpty else { return nil }
        var copy = candidate
        copy.sources = remote
        copy.signals = .none
        copy.lyricSnippet = nil
        copy.lyricMatchQuality = nil
        return copy
    }
}
