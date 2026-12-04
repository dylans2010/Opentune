import Foundation

/// Caches finished recommendation bundles. A cache entry is valid only
/// for the profile revision, model version, objective, catalog
/// generation and context it was produced for, so a stale list is never
/// served after any of them changes.
public actor RecommendationCacheSystem {
    private struct Entry {
        var bundle: RecommendationResultBundle
        var createdAt: Date
        var profileRevision: Int
        var modelVersion: Int
        var catalogGeneration: Int
        var contextKey: String
    }

    private var entries: [String: Entry] = [:]
    private let capacity: Int
    private let timeToLive: TimeInterval

    public init(capacity: Int = 64, timeToLive: TimeInterval = 15 * 60) {
        self.capacity = max(1, capacity)
        self.timeToLive = timeToLive
    }

    private func key(_ request: RecommendationRequest) -> String {
        "\(request.consumer.rawValue)|\(request.policy.objective.rawValue)|\(request.seedItem?.id ?? "-")|\(contextKey(request.context))"
    }

    private func contextKey(_ context: RecommendationContextSnapshot) -> String {
        let hour = Calendar.current.component(.hour, from: context.date)
        return "\(context.source.rawValue)|\(hour)|\(context.isOffline ? 1 : 0)"
    }

    public func cached(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        modelVersion: Int,
        catalogGeneration: Int,
        now: Date = Date()
    ) -> RecommendationResultBundle? {
        guard let entry = entries[key(request)] else { return nil }
        guard now.timeIntervalSince(entry.createdAt) <= timeToLive,
              entry.profileRevision == profile.revision,
              entry.modelVersion == modelVersion,
              entry.catalogGeneration == catalogGeneration,
              entry.contextKey == contextKey(request.context)
        else {
            entries.removeValue(forKey: key(request))
            return nil
        }
        return entry.bundle
    }

    public func store(
        _ bundle: RecommendationResultBundle,
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        modelVersion: Int,
        catalogGeneration: Int
    ) {
        entries[key(request)] = Entry(
            bundle: bundle,
            createdAt: Date(),
            profileRevision: profile.revision,
            modelVersion: modelVersion,
            catalogGeneration: catalogGeneration,
            contextKey: contextKey(request.context)
        )
        if entries.count > capacity {
            let oldest = entries.sorted { $0.value.createdAt < $1.value.createdAt }
                .prefix(entries.count - capacity)
                .map(\.key)
            for key in oldest { entries.removeValue(forKey: key) }
        }
    }

    /// Drops every entry (a model change, an import, or a deletion).
    public func invalidateAll() {
        entries.removeAll()
    }

    public func invalidate(objective: RecommendationObjective) {
        entries = entries.filter { !$0.key.contains("|\(objective.rawValue)|") }
    }

    public func count() -> Int { entries.count }
}
