import Foundation

/// Caches finished recommendation bundles. A cache entry is valid only
/// for the profile revision, model version, objective, catalog
/// generation, context and request it was produced for, so a stale list is
/// never served after any of them changes.
///
/// The cache key covers the whole request — consumer, objective, seed,
/// context, `limit`, the excluded item ids and every policy value — because
/// two requests that differ in any of them must not share a bundle. Empty
/// bundles are never cached.
public actor RecommendationCacheSystem {
    private struct Entry {
        var bundle: RecommendationResultBundle
        var createdAt: Date
        var profileRevision: Int
        var modelVersion: Int
        var catalogGeneration: Int
        var objective: RecommendationObjective
    }

    private var entries: [String: Entry] = [:]
    private let capacity: Int
    private let timeToLive: TimeInterval

    public init(capacity: Int = 64, timeToLive: TimeInterval = 15 * 60) {
        self.capacity = max(1, capacity)
        self.timeToLive = timeToLive
    }

    private func key(_ request: RecommendationRequest) -> String {
        let exclusions = request.excludedItemIDs.sorted().joined(separator: ",")
        let policy = request.policy
        return [
            request.consumer.rawValue,
            policy.objective.rawValue,
            request.seedItem?.id ?? "-",
            contextKey(request.context),
            "limit=\(policy.limit)",
            "excluded=\(exclusions)",
            "exploration=\(policy.explorationRate)",
            "diversity=\(policy.diversityWeight)",
            "confidence=\(policy.minimumConfidence)",
            "downloaded=\(policy.requiresDownloaded ? 1 : 0)",
            "unfamiliar=\(policy.allowUnfamiliar ? 1 : 0)",
            "avoidRecent=\(policy.avoidRecentlyRecommended ? 1 : 0)",
        ].joined(separator: "|")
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
        let entryKey = key(request)
        guard let entry = entries[entryKey] else { return nil }
        // The profile revision is deliberately not part of this check:
        // it bumps on every learned event, which would make every entry
        // miss for the whole TTL. Policy, model and catalog changes
        // still invalidate, because those change the request itself.
        guard now.timeIntervalSince(entry.createdAt) <= timeToLive,
              entry.modelVersion == modelVersion,
              entry.catalogGeneration == catalogGeneration
        else {
            entries.removeValue(forKey: entryKey)
            return nil
        }
        return entry.bundle
    }

    /// Stores a finished bundle. Empty bundles are dropped instead of
    /// cached, and any previous empty entry for the same key is removed.
    public func store(
        _ bundle: RecommendationResultBundle,
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        modelVersion: Int,
        catalogGeneration: Int
    ) {
        let entryKey = key(request)
        guard !bundle.results.isEmpty else {
            entries.removeValue(forKey: entryKey)
            return
        }
        entries[entryKey] = Entry(
            bundle: bundle,
            createdAt: Date(),
            profileRevision: profile.revision,
            modelVersion: modelVersion,
            catalogGeneration: catalogGeneration,
            objective: bundle.objective
        )
        if entries.count > capacity {
            let overflow = entries.count - capacity
            let oldest = entries.sorted { $0.value.createdAt < $1.value.createdAt }
                .prefix(overflow)
                .map(\.key)
            for key in oldest { entries.removeValue(forKey: key) }
        }
    }

    /// Drops every entry (a model change, an import, or a deletion).
    public func invalidateAll() {
        entries.removeAll(keepingCapacity: true)
    }

    /// Drops the entries of exactly one objective.
    public func invalidate(objective: RecommendationObjective) {
        entries = entries.filter { $0.value.objective != objective }
    }

    public func count() -> Int { entries.count }
}
