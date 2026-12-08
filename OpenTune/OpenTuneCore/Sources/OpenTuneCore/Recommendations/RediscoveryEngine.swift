import Foundation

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
