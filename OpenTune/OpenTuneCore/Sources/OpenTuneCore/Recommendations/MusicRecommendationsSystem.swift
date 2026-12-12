import Foundation

public enum RecommendationEmptyReason: String, Sendable, Codable {
    case noEngines
    case catalogUnavailable
    case allCandidatesExcluded
}

public struct CatalogRecommendationEngine: MusicRecommendationEngine {
    public var id: String { "catalog" }
    public var displayName: String { "Catalog Radio & Search" }

    private let source: any RecommendationCatalogSource

    public init(source: any RecommendationCatalogSource = InnertubeRecommendationSource()) {
        self.source = source
    }

    public func recommend(context: RecommendationContext, limit: Int) async throws -> [Song] {
        guard limit > 0 else { return [] }
        var found: [Song] = []
        var seenVideoIds = Set<String>()
        func append(_ songs: [Song]) {
            for song in songs {
                guard found.count < limit else { return }
                guard !song.videoId.isEmpty, !song.isLocalTrack,
                      !context.excludedVideoIds.contains(song.videoId),
                      seenVideoIds.insert(song.videoId).inserted else { continue }
                found.append(song)
            }
        }
        if let radio = try? await source.radio(after: context.seedSong) {
            append(radio)
        }
        if found.count < limit, !context.seedSong.artist.isEmpty {
            let query = "\(context.seedSong.artist) similar artists"
            if let results = try? await source.searchSongs(query) {
                append(results)
            }
        }
        if found.count < limit, let genre = context.seedSong.genre, !genre.isEmpty {
            let query = "\(genre) essentials"
            if let results = try? await source.searchSongs(query) {
                append(results)
            }
        }
        return found
    }
}

public actor MusicRecommendationsSystem {
    public static let shared = MusicRecommendationsSystem()

    public static let minimumReadyCount = 10
    public static let maximumReadyCount = 40

    public private(set) var lastEmptyReason: RecommendationEmptyReason?

    public var readyCount: Int { ready.count }

    private let cache: RecommendationCache
    private var engines: [any MusicRecommendationEngine] = []
    private var postprocessor: (any MusicRecommendationPostprocessor)?
    private var libraryStore: LibraryStore?

    private var ready: [Song] = []
    private var readyVideoIds = Set<String>()
    private var readyDuplicateKeys = Set<String>()
    private var playedVideoIds = Set<String>()
    private var playedDuplicateKeys = Set<String>()
    private var lastPlayedSong: Song?
    private var currentSeedVideoId: String?
    private var currentContext: RecommendationContext?
    private var currentProfile: ListeningTasteProfile?
    private var targetReadyCount = minimumReadyCount
    private var tasteProfile: ListeningTasteProfile?
    private var tasteProfileSeedVideoId: String?
    private var loadedCacheKey: String?
    private var fillTask: Task<Void, Never>?
    private var generation = 0

    public init(
        cache: RecommendationCache = .shared,
        catalogSource: any RecommendationCatalogSource = InnertubeRecommendationSource()
    ) {
        self.cache = cache
        engines = [CatalogRecommendationEngine(source: catalogSource)]
    }

    public func attach(store: LibraryStore) {
        libraryStore = store
        tasteProfile = nil
        tasteProfileSeedVideoId = nil
    }

    public func register(_ engine: any MusicRecommendationEngine) {
        guard !engines.contains(where: { $0.id == engine.id }) else { return }
        engines.append(engine)
    }

    public func setPostprocessor(_ postprocessor: (any MusicRecommendationPostprocessor)?) {
        self.postprocessor = postprocessor
    }

    public func prefetch(after song: Song, context: RecommendationContext, minimumReady: Int = 10) async {
        targetReadyCount = max(minimumReady, Self.minimumReadyCount)
        if currentSeedVideoId != song.videoId {
            generation += 1
            fillTask?.cancel()
            fillTask = nil
            currentSeedVideoId = song.videoId
            currentContext = context
            currentProfile = nil
            ready = []
            rebuildReadySets()
            loadedCacheKey = nil
            lastEmptyReason = nil
        } else {
            currentContext = context
        }
        markPlayed(song)
        await ensureReady(minimum: targetReadyCount, allowNetwork: true)
    }

    public func nextSongs(count: Int, excluding: Set<String>) async -> [Song] {
        guard count > 0 else { return [] }
        guard currentContext != nil else { return [] }
        await ensureReady(minimum: count, allowNetwork: false)
        var taken = take(count: count, excluding: excluding)
        if taken.count < count {
            await ensureReady(minimum: count, allowNetwork: true)
            taken += take(count: count - taken.count, excluding: excluding)
        }
        if ready.count < targetReadyCount {
            startBackgroundTopUp()
        }
        return taken
    }

    public func noteTrackStarted(_ song: Song, playlist: [Song]?, reanchor: Bool = true) async {
        markPlayed(song)
        lastPlayedSong = song
        guard reanchor else { return }
        var excluded = currentContext?.excludedVideoIds ?? []
        excluded.formUnion(playedVideoIds)
        let context = RecommendationContext.current(
            seed: song,
            playlist: playlist ?? currentContext?.playlistSongs ?? [],
            excluded: excluded
        )
        if song.videoId != currentSeedVideoId || ready.count < targetReadyCount {
            fillTask?.cancel()
            Task { await self.prefetch(after: song, context: context) }
        }
    }

    public func noteManualSelection() async {
        generation += 1
        fillTask?.cancel()
        fillTask = nil
        ready = []
        rebuildReadySets()
        currentSeedVideoId = nil
        currentContext = nil
        currentProfile = nil
        loadedCacheKey = nil
        lastEmptyReason = nil
    }

    private func ensureReady(minimum: Int, allowNetwork: Bool) async {
        guard let context = currentContext, let seedVideoId = currentSeedVideoId else { return }
        guard ready.count < minimum else { return }
        let generationAtStart = generation
        currentProfile = profileForSeed(seedVideoId)

        let contextHash = RecommendationCache.contextHash(for: context)
        let cacheKey = "\(seedVideoId)-\(contextHash)"
        if loadedCacheKey != cacheKey,
           let cached = await cache.loadRecommendations(seedVideoId: seedVideoId, contextHash: contextHash) {
            loadedCacheKey = cacheKey
            var cachedSongs = cached
            if let postprocessor {
                cachedSongs = await postprocessor.process(cachedSongs, context: context)
            }
            appendEligible(cachedSongs, excluding: context.excludedVideoIds)
        }
        guard ready.count < minimum else { return }
        guard allowNetwork else { return }

        let filledFromPrimary = await fillFromEngines(context: context, minimum: minimum)
        guard generation == generationAtStart, !Task.isCancelled else { return }
        if ready.count < minimum,
           let last = lastPlayedSong, last.videoId != seedVideoId {
            var fallbackContext = context
            fallbackContext.seedSong = last
            _ = await fillFromEngines(context: fallbackContext, minimum: minimum)
            guard generation == generationAtStart, !Task.isCancelled else { return }
        }

        if !ready.isEmpty {
            lastEmptyReason = nil
            await cache.storeRecommendations(
                Array(ready.prefix(Self.maximumReadyCount)),
                seedVideoId: seedVideoId,
                contextHash: contextHash
            )
        } else if !filledFromPrimary {
            lastEmptyReason = .catalogUnavailable
        } else {
            lastEmptyReason = .allCandidatesExcluded
        }
    }

    private func fillFromEngines(
        context: RecommendationContext,
        minimum: Int
    ) async -> Bool {
        guard !engines.isEmpty else {
            lastEmptyReason = .noEngines
            return false
        }
        let perEngineLimit = max(minimum, 20)
        let engineCount = engines.count
        let ordered = await withTaskGroup(of: (Int, [Song]).self) { group in
            for (index, engine) in engines.enumerated() {
                group.addTask {
                    let songs = (try? await engine.recommend(context: context, limit: perEngineLimit)) ?? []
                    return (index, songs)
                }
            }
            var collected = Array(repeating: [Song](), count: engineCount)
            for await (index, songs) in group {
                collected[index] = songs
            }
            return collected
        }
        let maxCount = ordered.map(\.count).max() ?? 0
        var merged: [Song] = []
        for position in 0..<maxCount {
            for list in ordered where position < list.count {
                merged.append(list[position])
            }
        }
        guard !merged.isEmpty else { return false }
        let memory = await MusicMemoryStore.shared.snapshot()
        var ranked = RecommendationEngine.personalize(merged, memory: memory)
        if let postprocessor {
            ranked = await postprocessor.process(ranked, context: context)
        }
        appendEligible(ranked, excluding: context.excludedVideoIds)
        return true
    }

    private func startBackgroundTopUp() {
        fillTask?.cancel()
        fillTask = Task {
            await self.ensureReady(minimum: self.targetReadyCount, allowNetwork: true)
        }
    }

    private func profileForSeed(_ seedVideoId: String) -> ListeningTasteProfile? {
        guard let store = libraryStore else { return nil }
        if tasteProfileSeedVideoId == seedVideoId, let profile = tasteProfile {
            return profile
        }
        let built = RecommendationEngine.buildTasteProfile(from: store)
        tasteProfile = built
        tasteProfileSeedVideoId = seedVideoId
        return built
    }

    private func isEligible(_ song: Song, excluding: Set<String>) -> Bool {
        guard !song.videoId.isEmpty, !song.isLocalTrack else { return false }
        guard !playedVideoIds.contains(song.videoId) else { return false }
        guard !excluding.contains(song.videoId) else { return false }
        if let profile = currentProfile, profile.skippedVideoIds.contains(song.videoId) {
            return false
        }
        return true
    }

    private func appendEligible(_ songs: [Song], excluding: Set<String>) {
        for song in songs {
            guard ready.count < Self.maximumReadyCount else { return }
            guard isEligible(song, excluding: excluding) else { continue }
            guard !readyVideoIds.contains(song.videoId) else { continue }
            let duplicateKey = LibraryDuplicates.key(for: song)
            if !duplicateKey.hasSuffix("\u{1F}") {
                guard !readyDuplicateKeys.contains(duplicateKey),
                      !playedDuplicateKeys.contains(duplicateKey) else { continue }
            }
            readyVideoIds.insert(song.videoId)
            if !duplicateKey.hasSuffix("\u{1F}") {
                readyDuplicateKeys.insert(duplicateKey)
            }
            ready.append(song)
        }
    }

    private func take(count: Int, excluding: Set<String>) -> [Song] {
        var taken: [Song] = []
        var kept: [Song] = []
        kept.reserveCapacity(ready.count)
        for song in ready {
            if taken.count < count,
               !excluding.contains(song.videoId),
               !playedVideoIds.contains(song.videoId) {
                taken.append(song)
            } else {
                kept.append(song)
            }
        }
        ready = kept
        rebuildReadySets()
        for song in taken {
            markPlayed(song)
        }
        return taken
    }

    private func markPlayed(_ song: Song) {
        playedVideoIds.insert(song.videoId)
        let duplicateKey = LibraryDuplicates.key(for: song)
        if !duplicateKey.hasSuffix("\u{1F}") {
            playedDuplicateKeys.insert(duplicateKey)
        }
    }

    private func rebuildReadySets() {
        readyVideoIds = Set(ready.map(\.videoId))
        readyDuplicateKeys = Set(ready.map { LibraryDuplicates.key(for: $0) }.filter { !$0.hasSuffix("\u{1F}") })
    }
}
