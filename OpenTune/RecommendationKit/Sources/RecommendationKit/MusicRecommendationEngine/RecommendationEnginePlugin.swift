import Foundation

/// A pluggable candidate engine. The application (or a future on-device
/// model) can contribute candidates for an objective without modifying
/// the orchestrator. Engines receive only the sanitised request context
/// and return real catalog items; the unified ranking still applies.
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

/// An engine backed by the application catalog provider: it resolves
/// related items for the current seed, which is what a native model would
/// re-rank.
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
