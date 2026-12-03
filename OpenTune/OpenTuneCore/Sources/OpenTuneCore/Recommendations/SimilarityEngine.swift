import Foundation

// Similarity recommendations: same-artist / same-genre / radio-after-seed.
// Every candidate comes from the real catalog source (radio after the seed,
// then artist and genre searches); nothing is invented. Candidates are
// filtered through RecommendationEngine.filterNewRecommendations when a
// LibraryStore is available (excludes owned + skipped + duplicates), and
// always through the context filter (excludes the seed, the playlist and
// caller-supplied ids). An empty or failing catalog yields an empty result,
// never fabricated tracks.

public struct SimilarityRecommendationEngine: MusicRecommendationEngine, Sendable {
    public var id: String { "similarity" }
    public var displayName: String { "Similar to Seed" }

    private let catalog: any RecommendationCatalogSource
    private let libraryStore: LibraryStore?

    public init(
        catalog: any RecommendationCatalogSource = InnertubeRecommendationSource(),
        libraryStore: LibraryStore? = nil
    ) {
        self.catalog = catalog
        self.libraryStore = libraryStore
    }

    public func recommend(context: RecommendationContext, limit: Int) async throws -> [Song] {
        RecommendationPrivacy.assertLocalOnly(context: context)
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        let seed = context.seedSong

        var candidates: [Song] = []
        if let radio = try? await catalog.radio(after: seed) {
            candidates.append(contentsOf: radio)
        }
        try Task.checkCancellation()
        let artist = seed.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty, let found = try? await catalog.searchSongs("\(artist) songs") {
            candidates.append(contentsOf: found)
        }
        if let genre = seed.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty,
           let found = try? await catalog.searchSongs("\(genre) essentials") {
            candidates.append(contentsOf: found)
        }

        if let store = libraryStore {
            let profile = RecommendationEngine.buildTasteProfile(from: store)
            let fresh = RecommendationEngine.filterNewRecommendations(candidates, excluding: profile)
            return RecommendationEngineSupport.finalize(fresh, context: context, limit: limit)
        }
        return RecommendationEngineSupport.finalize(candidates, context: context, limit: limit)
    }
}
