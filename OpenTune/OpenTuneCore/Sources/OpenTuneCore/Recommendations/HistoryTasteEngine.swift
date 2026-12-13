import Foundation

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
            let profile = RecommendationEngine.mergedTasteProfile(from: store, memory: memory, now: now)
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
        // Bare mood terms are a last resort — with taste data they would
        // pull in off-genre calm music.
        if queries.isEmpty {
            queries.append(timeWindow(forHour: Calendar.current.component(.hour, from: now)).searchMood)
        }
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
