import Foundation
import OpenTuneCore

actor SearchCacheStore: FeatureCacheParticipant {
    static let shared = SearchCacheStore(configuration: .standard)

    nonisolated let cacheID = "SearchKit"
    nonisolated let cacheDisplayName = "Search"

    private struct ResultEntry: Sendable {
        var value: SearchCachedResults
        var isComplete: Bool
    }

    private struct SuggestionEntry: Sendable {
        var suggestions: [String]
        var storedAt: Date
    }

    private enum PendingResult: Sendable {
        case write(ResultEntry)
        case delete
    }

    private let disk: SearchDiskCache
    private let clock = ContinuousClock()
    private var policy: SearchCachePolicy
    private var results: SearchMemoryCache<SearchCacheKey, ResultEntry>
    private var suggestionEntries: SearchMemoryCache<String, SuggestionEntry>
    private var entities: SearchMemoryCache<String, SearchEntity>
    private var pendingResults: [SearchCacheKey: PendingResult] = [:]
    private var pendingSuggestions: [String: SuggestionEntry] = [:]
    private var pendingEntities: [String: SearchCachedEntity] = [:]
    private var flushTask: Task<Void, Never>?

    init(configuration: SearchConfiguration, directory: URL? = nil) {
        let policy = SearchCachePolicy(configuration: configuration)
        self.policy = policy
        disk = SearchDiskCache(root: directory ?? FeatureCacheDirectory.url("SearchKit"))
        results = SearchMemoryCache(capacity: policy.resultMemoryCapacity)
        suggestionEntries = SearchMemoryCache(capacity: policy.suggestionMemoryCapacity)
        entities = SearchMemoryCache(capacity: policy.entityMemoryCapacity)
    }

    func results(for key: SearchCacheKey) async -> (value: SearchCachedResults, isFresh: Bool)? {
        let start = clock.now
        defer { SearchDiagnostics.shared.record(.cacheLookup, duration: clock.now - start) }
        if let entry = results.value(for: key) {
            return resolve(entry, for: key)
        }
        if let pending = pendingResults[key] {
            guard case let .write(entry) = pending else {
                SearchDiagnostics.shared.count(.cacheMiss)
                return nil
            }
            results.insert(entry, for: key)
            return resolve(entry, for: key)
        }
        let envelope = await disk.read(SearchCachedResults.self, area: .results, fileName: key.fileName, key: key.storageKey)
        if let entry = results.value(for: key) {
            return resolve(entry, for: key)
        }
        guard let envelope, pendingResults[key] == nil else {
            SearchDiagnostics.shared.count(.cacheMiss)
            return nil
        }
        let entry = ResultEntry(value: envelope.value, isComplete: envelope.isComplete)
        results.insert(entry, for: key)
        return resolve(entry, for: key)
    }

    private func resolve(_ entry: ResultEntry, for key: SearchCacheKey) -> (value: SearchCachedResults, isFresh: Bool)? {
        let freshness = policy.freshness(
            storedAt: entry.value.storedAt,
            queryLength: key.queryLength,
            isComplete: entry.isComplete,
            isNegative: entry.value.isNegative,
            now: Date()
        )
        switch freshness {
        case .expired:
            results.remove(key)
            pendingResults[key] = .delete
            scheduleFlush()
            SearchDiagnostics.shared.count(.cacheMiss)
            return nil
        case .fresh:
            SearchDiagnostics.shared.count(entry.value.isNegative ? .negativeCacheHit : .cacheHit)
            return (entry.value, true)
        case .stale:
            SearchDiagnostics.shared.count(.cacheHit)
            return (entry.value, false)
        }
    }

    func store(
        _ candidates: [SearchCandidate],
        continuations: [String: String],
        for key: SearchCacheKey,
        isComplete: Bool = true
    ) async {
        guard !candidates.isEmpty else {
            await storeNegative(for: key)
            return
        }
        let value = SearchCachedResults(candidates: candidates, continuations: continuations, storedAt: Date(), isNegative: false)
        let entry = ResultEntry(value: value, isComplete: isComplete)
        results.insert(entry, for: key)
        pendingResults[key] = .write(entry)
        scheduleFlush()
    }

    func storeNegative(for key: SearchCacheKey) async {
        let value = SearchCachedResults(candidates: [], continuations: [:], storedAt: Date(), isNegative: true)
        results.insert(ResultEntry(value: value, isComplete: true), for: key)
        pendingResults[key] = .delete
        scheduleFlush()
    }

    func suggestions(for input: String) async -> [String]? {
        guard let key = SearchCacheKey.suggestionKey(for: input) else { return nil }
        let start = clock.now
        defer { SearchDiagnostics.shared.record(.cacheLookup, duration: clock.now - start) }
        var entry = suggestionEntries.value(for: key) ?? pendingSuggestions[key]
        if entry == nil {
            let envelope = await disk.read(
                SearchCachedSuggestions.self, area: .suggestions, fileName: SearchCacheHash.hex(key) + ".json", key: key
            )
            if let current = suggestionEntries.value(for: key) ?? pendingSuggestions[key] {
                entry = current
            } else if let envelope {
                let loaded = SuggestionEntry(suggestions: envelope.value.suggestions, storedAt: envelope.storedAt)
                suggestionEntries.insert(loaded, for: key)
                entry = loaded
            }
        }
        guard let entry, policy.isSuggestionValid(storedAt: entry.storedAt, now: Date()), !entry.suggestions.isEmpty else {
            if entry != nil { suggestionEntries.remove(key) }
            SearchDiagnostics.shared.count(.cacheMiss)
            return nil
        }
        SearchDiagnostics.shared.count(.cacheHit)
        return entry.suggestions
    }

    func storeSuggestions(_ suggestions: [String], for input: String) async {
        guard !suggestions.isEmpty, let key = SearchCacheKey.suggestionKey(for: input) else { return }
        let entry = SuggestionEntry(suggestions: suggestions, storedAt: Date())
        suggestionEntries.insert(entry, for: key)
        pendingSuggestions[key] = entry
        scheduleFlush()
    }

    func entity(id: String) async -> SearchEntity? {
        if let entity = entities.value(for: id) { return entity }
        if let pending = pendingEntities[id] { return pending.entity }
        let shard = SearchCacheHash.shard(for: id, count: SearchCachePolicy.entityShardCount)
        guard let stored = await disk.entity(id: id, shard: shard) else { return nil }
        if let current = entities.value(for: id) { return current }
        entities.insert(stored.entity, for: id)
        return stored.entity
    }

    func storeEntities(_ entities: [SearchEntity]) async {
        guard !entities.isEmpty else { return }
        let now = Date()
        for entity in entities {
            self.entities.insert(entity, for: entity.id)
            pendingEntities[entity.id] = SearchCachedEntity(entity: entity, storedAt: now)
        }
        scheduleFlush()
    }

    func apply(_ policy: SearchWorkloadPolicy) async {
        guard self.policy.scale != policy.cacheScale else { return }
        self.policy.scale = policy.cacheScale
        results.resize(self.policy.resultMemoryCapacity)
        suggestionEntries.resize(self.policy.suggestionMemoryCapacity)
        entities.resize(self.policy.entityMemoryCapacity)
    }

    func trimMemory(aggressive: Bool) async {
        SearchDiagnostics.shared.count(.memoryPressureResponse)
        if aggressive {
            releaseMemory()
        } else {
            results.trim(to: results.count / 2)
            suggestionEntries.trim(to: suggestionEntries.count / 2)
            entities.trim(to: entities.count / 2)
        }
    }

    func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = await disk.usage()
        return FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: usage.bytes,
            diskEntries: usage.entries,
            memoryEntries: results.count + suggestionEntries.count + entities.count
        )
    }

    func purgeCacheMemory() async {
        releaseMemory()
    }

    func clearCache() async {
        flushTask?.cancel()
        flushTask = nil
        pendingResults.removeAll()
        pendingSuggestions.removeAll()
        pendingEntities.removeAll()
        releaseMemory()
        await disk.removeAll()
    }

    func pruneCache() async {
        await flush()
        await disk.prune(maxBytes: policy.diskByteLimit, maxAge: policy.maximumDiskAge)
    }

    func flush() async {
        let resultWrites = pendingResults
        let suggestionWrites = pendingSuggestions
        let entityWrites = pendingEntities
        pendingResults.removeAll()
        pendingSuggestions.removeAll()
        pendingEntities.removeAll()
        for (key, pending) in resultWrites {
            switch pending {
            case let .write(entry):
                let envelope = SearchCacheEnvelope(
                    version: SearchCacheSchema.version,
                    key: key.storageKey,
                    storedAt: entry.value.storedAt,
                    isComplete: entry.isComplete,
                    value: entry.value
                )
                await disk.write(envelope, area: .results, fileName: key.fileName)
            case .delete:
                await disk.remove(area: .results, fileName: key.fileName)
            }
        }
        for (key, entry) in suggestionWrites {
            let envelope = SearchCacheEnvelope(
                version: SearchCacheSchema.version,
                key: key,
                storedAt: entry.storedAt,
                isComplete: true,
                value: SearchCachedSuggestions(suggestions: entry.suggestions)
            )
            await disk.write(envelope, area: .suggestions, fileName: SearchCacheHash.hex(key) + ".json")
        }
        guard !entityWrites.isEmpty else { return }
        var shards: [Int: [String: SearchCachedEntity]] = [:]
        for (id, stored) in entityWrites {
            shards[SearchCacheHash.shard(for: id, count: SearchCachePolicy.entityShardCount), default: [:]][id] = stored
        }
        for (shard, items) in shards {
            await disk.mergeEntities(items, shard: shard, capacity: SearchCachePolicy.entityShardCapacity)
        }
    }

    private func releaseMemory() {
        results.removeAll()
        suggestionEntries.removeAll()
        entities.removeAll()
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: SearchCachePolicy.flushDelay)
            guard !Task.isCancelled else { return }
            await self?.performScheduledFlush()
        }
    }

    private func performScheduledFlush() async {
        flushTask = nil
        await flush()
    }
}
