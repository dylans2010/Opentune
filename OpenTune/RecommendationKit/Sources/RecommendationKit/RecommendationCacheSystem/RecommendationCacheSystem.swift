import Foundation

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
        let origin = context.playbackOrigin
        let anchor = context.searchAnchor
        return [
            context.source.rawValue,
            String(hour),
            context.isOffline ? "1" : "0",
            origin?.kind.rawValue ?? "-",
            origin?.identifier ?? "-",
            origin?.searchQuery ?? "-",
            origin?.sessionID?.uuidString ?? "-",
            anchor?.item.id ?? "-",
            anchor.map { String($0.generation) } ?? "-",
        ].joined(separator: "|")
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
        guard now.timeIntervalSince(entry.createdAt) <= timeToLive,
              entry.modelVersion == modelVersion,
              entry.catalogGeneration == catalogGeneration
        else {
            entries.removeValue(forKey: entryKey)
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

    public func invalidateAll() {
        entries.removeAll(keepingCapacity: true)
    }

    public func invalidate(objective: RecommendationObjective) {
        entries = entries.filter { $0.value.objective != objective }
    }

    public func count() -> Int { entries.count }
}
