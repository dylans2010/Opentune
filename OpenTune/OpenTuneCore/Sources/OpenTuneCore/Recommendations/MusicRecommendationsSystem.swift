// LOCAL ONLY: all user data stays on this device and is NEVER sent
// anywhere. Taste profiles are built locally from the library store,
// history, likes, and skips are never handed to an engine (engines receive
// only a sanitized `RecommendationContext`), and catalog lookups use only
// the existing catalog paths (`RecommendationCatalogSource` /
// `InnertubeRecommendationSource` — radio/search) with plain song/artist/
// genre strings as queries, never history payloads. The taste profile lives
// in Application Support with the library; recommendation lists are cached
// in `Caches/OpenTune/Recommendations/`. No network client other than the
// existing catalog source, no analytics, no identifiers.

import Foundation

/// Why the system currently has no recommendation to serve.
///
/// Recorded on `MusicRecommendationsSystem.lastEmptyReason` whenever a fill
/// ends with an empty ready list, so the UI can tell "no data yet" apart
/// from "the catalog is unreachable" instead of inventing a song.
public enum RecommendationEmptyReason: String, Sendable, Codable {
    /// No engine is registered.
    case noEngines
    /// Every engine failed or returned nothing: the catalog could not be
    /// reached, or the seed has no radio/search results.
    case catalogUnavailable
    /// Engines returned songs, but every one was excluded (already played,
    /// skipped, a duplicate, or in the caller's exclusion set).
    case allCandidatesExcluded
}

/// Built-in fallback engine: radio + artist/genre search over the existing
/// catalog source.
///
/// This is the engine the system works with standalone. It resolves every
/// song through `RecommendationCatalogSource` (radio after the seed, then a
/// "similar artists" search, then a genre search), so everything it returns
/// is already catalog-verified — never a search plan or an invented track.
/// It receives only the sanitized context, never history or taste data.
/// The registry (`register(_:)`) exists so concrete engines — including a
/// future native on-device engine wired in by the coordinator — can join or
/// replace it; engines are merged round-robin and taste-ranked by the system.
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

/// The single recommendation system for DJ, autoplay, and queue-end alike.
///
/// One actor owns the ready list, the engine registry, the local taste
/// profile, and the cache, so every consumer sees the same queue of
/// already-resolved, catalog-verified next songs.
///
/// Behaviour contract (enforced here, not by callers):
/// - Prefetch starts the moment a song starts playing (`noteTrackStarted`
///   fires a prefetch with the new song as seed, and `prefetch(after:)` can
///   be called directly), so the next song is ready before the current one
///   ends.
/// - The ready list is kept at AT LEAST `minimumReadyCount` (10) songs at
///   all times after a prefetch: `nextSongs` tops the list back up after
///   every consume, and skips re-seed through `noteTrackStarted`.
/// - `nextSongs` serves only resolved, catalog-verified songs, from cache
///   first and then from the engines. A search plan is never a track.
/// - The system serves unlimited songs in sequence until
///   `noteManualSelection()` is called, which invalidates the current
///   auto-run: the ready list is dropped, in-flight fills are cancelled,
///   and the next prefetch seeds from the manually chosen song instead.
/// - Dedupe is by video id plus `LibraryDuplicates.key`; skipped songs
///   (from the locally built `ListeningTasteProfile.skippedVideoIds`) and
///   already-played songs are excluded.
/// - When no recommendation can be produced from real data, the system
///   returns an empty list and records `lastEmptyReason`. It never invents
///   a song.
public actor MusicRecommendationsSystem {
    public static let shared = MusicRecommendationsSystem()

    /// The ready-list floor: the list is topped back up to at least this
    /// many songs after every prefetch and every consume. A `minimumReady`
    /// below this in `prefetch(after:context:minimumReady:)` is raised to it.
    public static let minimumReadyCount = 10
    /// The ready-list ceiling, bounding memory and the cached list.
    public static let maximumReadyCount = 40

    /// Why the most recent fill ended with an empty ready list, if it did.
    /// `nil` while recommendations are available.
    public private(set) var lastEmptyReason: RecommendationEmptyReason?

    /// Songs ready to hand out next, in play order.
    public var readyCount: Int { ready.count }

    private let cache: RecommendationCache
    private var engines: [any MusicRecommendationEngine] = []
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

    // MARK: - Setup

    /// Supplies the library the local taste profile is built from. Call
    /// once at launch (the app coordinator passes
    /// `library.intelligenceStore`). Without a store the system still works
    /// — engines run on the sanitized context and the cache — but skip
    /// exclusion and taste ranking fall back to context-only exclusions and
    /// catalog order.
    public func attach(store: LibraryStore) {
        libraryStore = store
        tasteProfile = nil
        tasteProfileSeedVideoId = nil
    }

    /// Registers an engine. A second engine with the same `id` is ignored,
    /// so re-registration is safe. Engines are fanned out concurrently and
    /// merged round-robin. The built-in catalog engine is registered by
    /// default; when a concrete engine lands, the coordinator registers it
    /// here (it does not need to replace the built-in one).
    public func register(_ engine: any MusicRecommendationEngine) {
        guard !engines.contains(where: { $0.id == engine.id }) else { return }
        engines.append(engine)
    }

    // MARK: - Frozen API (called by Player)

    /// Prefetches recommendations continuing `song`, topping the ready list
    /// up to at least `minimumReady` songs (raised to `minimumReadyCount`
    /// when smaller). A new seed drops the previous seed's ready list and
    /// cancels its in-flight fill. A repeat call for the same seed is a
    /// no-op once the list is full. Awaits the fill; callers that must not
    /// wait should wrap the call in a `Task`.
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

    /// Returns up to `count` already-resolved, catalog-verified songs, in
    /// play order, excluding `excluding` (and anything already played or
    /// skipped). Serves from the ready list — cache first — and tops up from
    /// the engines when the list runs short. After serving, a background
    /// fill restores the ready list to at least `minimumReadyCount` songs.
    /// Returns `[]` (and records `lastEmptyReason`) when no real
    /// recommendation can be produced. Serves without limit until
    /// `noteManualSelection()` invalidates the auto-run.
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

    /// Call when a track starts playing. The song is marked played, and a
    /// prefetch for it as the new seed starts in the background (unless it
    /// is already the seed and the ready list is full), so the next song is
    /// ready before the current one ends. Never adds a second
    /// play-recording path: this only feeds the recommendation queue.
    public func noteTrackStarted(_ song: Song, playlist: [Song]?) async {
        markPlayed(song)
        lastPlayedSong = song
        var excluded = currentContext?.excludedVideoIds ?? []
        excluded.formUnion(playedVideoIds)
        let context = RecommendationContext.current(
            seed: song,
            playlist: playlist ?? currentContext?.playlistSongs ?? [],
            excluded: excluded
        )
        if song.videoId != currentSeedVideoId || ready.count < targetReadyCount {
            fillTask?.cancel()
            // Deliberately not stored in fillTask: prefetch cancels fillTask
            // on a seed change, and storing this task there would make it
            // cancel itself. A queued prefetch for an older seed is harmless
            // — prefetch runs serially on the actor and the newest seed wins.
            Task { await self.prefetch(after: song, context: context) }
        }
    }

    /// Call when the user picks a song manually. The current auto-run is
    /// invalidated: the ready list is dropped, in-flight fills are
    /// cancelled, and the next prefetch seeds from the manually chosen song
    /// instead. Already-played exclusions survive, so the new run still
    /// never repeats a played song.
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

    // MARK: - Fill

    /// Tops the ready list up to at least `minimum` songs: cached list
    /// first, then the engines. A stale fill (seed changed or manual
    /// selection mid-flight) discards its results. Does nothing without a
    /// current context.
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
            appendEligible(cached, excluding: context.excludedVideoIds)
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

    /// Fans out to every registered engine for one seed, merges the outputs
    /// round-robin across engines, applies taste-personalized ordering, and
    /// appends the eligible songs to the ready list. Returns `true` when at
    /// least one engine returned at least one song (even if all were then
    /// filtered out), so the caller can tell "catalog unreachable" apart
    /// from "everything was excluded".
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
        let ranked = RecommendationEngine.personalize(merged, memory: memory)
        appendEligible(ranked, excluding: context.excludedVideoIds)
        return true
    }

    private func startBackgroundTopUp() {
        fillTask?.cancel()
        fillTask = Task {
            await self.ensureReady(minimum: self.targetReadyCount, allowNetwork: true)
        }
    }

    // MARK: - Taste profile (built once per session seed)

    /// The local taste profile for this seed, built once from the library
    /// store via `RecommendationEngine.buildTasteProfile` and reused until
    /// the seed changes. Reads `MusicMemoryStore.shared.snapshot()` — never
    /// rescans history. `nil` when no store is attached.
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

    // MARK: - Filtering and bookkeeping

    /// A song is eligible when it is a real catalog track that has not been
    /// played, is not excluded by the caller, and was not skipped by the
    /// user (per the local taste profile). Ownership is not an exclusion:
    /// autoplay may surface an owned track again.
    private func isEligible(_ song: Song, excluding: Set<String>) -> Bool {
        guard !song.videoId.isEmpty, !song.isLocalTrack else { return false }
        guard !playedVideoIds.contains(song.videoId) else { return false }
        guard !excluding.contains(song.videoId) else { return false }
        if let profile = currentProfile, profile.skippedVideoIds.contains(song.videoId) {
            return false
        }
        return true
    }

    /// Appends eligible songs to the ready list, deduping by video id and
    /// by `LibraryDuplicates.key` (against the ready list and everything
    /// already played). Stops at the ready-list ceiling.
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

    /// Removes up to `count` songs from the front of the ready list, in
    /// order, skipping anything in `excluding` (left in the list for a later
    /// call). Taken songs are marked played so a later top-up never
    /// re-adds them.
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
