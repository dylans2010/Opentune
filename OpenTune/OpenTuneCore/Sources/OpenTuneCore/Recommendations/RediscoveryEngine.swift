import Foundation

// Rediscovery recommendations: forgotten favourites, rediscover picks and
// unplayed-library songs, taken straight from the local library signals.
// This engine reuses RecommendationEngine.generateCollections — the same
// signal logic behind the automatic collections (liked or played at least
// twice but not played in 30 days; played at least once but not in 14 days;
// never played) — and never rescans raw history itself. It needs a
// LibraryStore; without one it has no local signals and returns an empty
// result, never fabricated tracks. All picks are songs already in the
// user's library, so every result is real by construction.

public struct RediscoveryRecommendationEngine: MusicRecommendationEngine, Sendable {
    public var id: String { "rediscovery" }
    public var displayName: String { "Rediscover" }

    private let libraryStore: LibraryStore?
    private let fixedNow: Date?

    public init(libraryStore: LibraryStore? = nil, now: Date? = nil) {
        self.libraryStore = libraryStore
        self.fixedNow = now
    }

    public func recommend(context: RecommendationContext, limit: Int) async throws -> [Song] {
        RecommendationPrivacy.assertLocalOnly(context: context)
        try Task.checkCancellation()
        guard limit > 0, let store = libraryStore else { return [] }
        let now = fixedNow ?? Date()
        let collections = RecommendationEngine.generateCollections(from: store, now: now)
        func songs(of type: AutomaticCollectionType) -> [Song] {
            collections.first { $0.type == type }?.songs ?? []
        }
        let merged = songs(of: .forgottenFavorites) + songs(of: .rediscover) + songs(of: .unplayedLibrary)
        return RecommendationEngineSupport.finalize(merged, context: context, limit: limit)
    }
}
