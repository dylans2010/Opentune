import Foundation

// History / taste recommendations: top-artist / top-genre / time-of-day seeds
// from the locally built taste profile (RecommendationEngine.buildTasteProfile,
// which reads the LibraryStore snapshot — never a passed-in history payload),
// ranked by local affinity via MusicMemoryStore.snapshot().
// Fresh (non-library) tracks come from RecommendationEngine.fetchFreshCandidates.
// With no LibraryStore, the engine falls back to the memory snapshot's ranked
// artists/genres for its search queries; with neither store nor memory it
// returns an empty result, never fabricated tracks.

public struct HistoryTasteRecommendationEngine: MusicRecommendationEngine, Sendable {
    public var id: String { "history-taste" }
    public var displayName: String { "Your Taste" }

    private let catalog: any RecommendationCatalogSource
    private let libraryStore: LibraryStore?
    private let memoryOverride: MusicMemorySnapshot?
    private let fixedNow: Date?

    public init(
        catalog: any RecommendationCatalogSource = InnertubeRecommendationSource(),
        libraryStore: LibraryStore? = nil,
        memory: MusicMemorySnapshot? = nil,
        now: Date? = nil
    ) {
        self.catalog = catalog
        self.libraryStore = libraryStore
        self.memoryOverride = memory
        self.fixedNow = now
    }

    public func recommend(context: RecommendationContext, limit: Int) async throws -> [Song] {
        RecommendationPrivacy.assertLocalOnly(context: context)
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        let now = fixedNow ?? Date()
        let memory: MusicMemorySnapshot
        if let memoryOverride {
            memory = memoryOverride
        } else {
            memory = await MusicMemoryStore.shared.snapshot()
        }

        if let store = libraryStore {
            let profile = RecommendationEngine.buildTasteProfile(from: store, now: now)
            let pool = await RecommendationEngine.fetchFreshCandidates(for: profile, source: catalog)
            let ranked = RecommendationEngine.personalize(pool.rankedAll, memory: memory, now: now)
            return RecommendationEngineSupport.finalize(ranked, context: context, limit: limit)
        }

        guard memory.isEnabled, !memory.isEmpty else { return [] }
        var queries: [String] = []
        if let artist = memory.topArtists(limit: 1).first {
            queries.append("\(artist) similar artists")
        }
        if let genre = memory.topGenres(limit: 1).first {
            queries.append("\(genre) essentials")
        }
        queries.append(timeWindow(forHour: Calendar.current.component(.hour, from: now)).searchMood)
        var candidates: [Song] = []
        for query in queries {
            if let found = try? await catalog.searchSongs(query) {
                candidates.append(contentsOf: found)
            }
            try Task.checkCancellation()
        }
        let ranked = RecommendationEngine.personalize(candidates, memory: memory, now: now)
        return RecommendationEngineSupport.finalize(ranked, context: context, limit: limit)
    }

    private func timeWindow(forHour hour: Int) -> ListeningTasteProfile.TimeWindow {
        switch hour {
        case 5..<12: return .morning
        case 12..<17: return .afternoon
        case 17..<21: return .evening
        default: return .lateNight
        }
    }
}
