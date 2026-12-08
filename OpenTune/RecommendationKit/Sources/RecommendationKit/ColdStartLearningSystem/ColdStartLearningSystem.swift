import Foundation

public enum ColdStartBasis: String, Hashable, Sendable {
    case empty
    case librarySeeded
    case partial
    case learned
}

public struct ColdStartLearningSystem: Sendable {
    public static let learnedObservationFloor = 60

    public init() {}

    public func basis(for profile: UserMusicProfile) -> ColdStartBasis {
        let observations = Self.observationCount(profile)
        if observations >= Self.learnedObservationFloor { return .learned }
        if profile.isEmpty && profile.playCounts.isEmpty { return .empty }
        if profile.seededFromLibrary { return .librarySeeded }
        return .partial
    }

    public static func observationCount(_ profile: UserMusicProfile) -> Int {
        let plays = profile.playCounts.values.reduce(0) { $0 + max(0, $1) }
        let tableObservations = profile.tracks.entries.values.reduce(0) { $0 + max(0, $1.observations) }
        return max(plays, tableObservations)
    }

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
