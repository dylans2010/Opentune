import Foundation

public enum ColdStartBasis: String, Hashable, Sendable {
    /// Nothing is known yet.
    case empty
    /// Only an explicitly seeded library is known.
    case librarySeeded
    /// A few real interactions, below the learned threshold.
    case partial
    /// Enough real evidence for the learned model.
    case learned
}

/// Handles users with little or no listening history. It never fabricates
/// a preference profile: it starts from the library (and the
/// non-personalized catalog baseline) and hands over to learned
/// personalization once real evidence exists.
public struct ColdStartLearningSystem: Sendable {
    public init() {}

    public func basis(for profile: UserMusicProfile) -> ColdStartBasis {
        let observations = profile.tracks.count + profile.artists.count
        if observations >= 40 { return .learned }
        if profile.isEmpty && profile.playCounts.isEmpty { return .empty }
        if profile.seededFromLibrary { return .librarySeeded }
        return .partial
    }

    /// Deterministic cold-start candidates: the seeded library first (in
    /// a stable order), then the catalog's popular baseline. The caller
    /// ranks them with the same pipeline; no personalized claim is made.
    public func candidates(
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        excluding: Set<String>,
        limit: Int
    ) async -> [RecommendationCandidate] {
        guard limit > 0 else { return [] }
        var results: [RecommendationCandidate] = []
        var seen = Set<String>()

        let library = await catalog.libraryItems(limit: limit * 3)
            .filter { $0.isTrack && !excluding.contains($0.id) }
            .sorted { $0.id < $1.id }
        for item in library where seen.insert(item.id).inserted {
            results.append(RecommendationCandidate(item: item, sources: [.library]))
            if results.count >= limit { return results }
        }

        let popular = await catalog.popularItems(limit: limit * 2)
        for item in popular where item.isTrack && !excluding.contains(item.id) && seen.insert(item.id).inserted {
            results.append(RecommendationCandidate(item: item, sources: [.popular]))
            if results.count >= limit { break }
        }
        return results
    }
}
