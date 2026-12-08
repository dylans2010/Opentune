import Foundation

public protocol RecommendationEnginePlugin: Sendable {
    var identifier: String { get }
    var displayName: String { get }
    func supports(_ objective: RecommendationObjective) -> Bool
    func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        limit: Int
    ) async -> [MusicItem]
}

public struct CatalogEnginePlugin: RecommendationEnginePlugin {
    public var identifier: String { "catalog-related" }
    public var displayName: String { "Catalog Related" }
    private let catalog: any RecommendationCatalog

    public init(catalog: any RecommendationCatalog) {
        self.catalog = catalog
    }

    public func supports(_ objective: RecommendationObjective) -> Bool {
        switch objective {
        case .forYou, .quickPicks, .similar, .search, .dj, .intelligentShuffle, .moodStation:
            return true
        case .discovery, .rediscovery, .offlineMix:
            return false
        }
    }

    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        limit: Int
    ) async -> [MusicItem] {
        guard limit > 0 else { return [] }
        guard let seed = request.seedItem else {
            return await catalog.libraryItems(limit: limit)
        }
        let related = await catalog.relatedItems(to: seed, limit: limit)
        if !related.isEmpty { return related }
        return await catalog.searchItems(matching: "\(seed.artistName ?? "") radio", limit: limit)
    }
}
