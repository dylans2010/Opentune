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
/// personalization once real evidence exists. The handover threshold
/// counts observed plays, not rows in the affinity tables — forty table
/// entries reached by forty single observations are still cold start — and
/// the library baseline is ordered by real play counts rather than by
/// catalog id, with the id only as a deterministic tie-break.
public struct ColdStartLearningSystem: Sendable {
    /// Observations needed before the learned model takes over. Forty
    /// single observations are not enough evidence to hand over, so the
    /// floor sits above that: forty table rows filled by forty first
    /// plays still start cold.
    public static let learnedObservationFloor = 60

    public init() {}

    public func basis(for profile: UserMusicProfile) -> ColdStartBasis {
        let observations = Self.observationCount(profile)
        if observations >= Self.learnedObservationFloor { return .learned }
        if profile.isEmpty && profile.playCounts.isEmpty { return .empty }
        if profile.seededFromLibrary { return .librarySeeded }
        return .partial
    }

    /// The observed evidence in the profile: plays recorded for tracks
    /// plus the accumulated observations of the affinity tables, counted
    /// once (the larger of the two views).
    public static func observationCount(_ profile: UserMusicProfile) -> Int {
        let plays = profile.playCounts.values.reduce(0) { $0 + max(0, $1) }
        let tableObservations = profile.tracks.entries.values.reduce(0) { $0 + max(0, $1.observations) }
        return max(plays, tableObservations)
    }

    /// Deterministic cold-start candidates: the seeded library first,
    /// ordered by real play count (a quality order, not catalog id),
    /// then the catalog's popular baseline. The caller ranks them with
    /// the same pipeline; no personalized claim is made.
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
            .sorted { lhs, rhs in
                let left = profile.playCounts[lhs.id, default: 0]
                let right = profile.playCounts[rhs.id, default: 0]
                if left != right { return left > right }
                return lhs.id < rhs.id
            }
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
