import Foundation

/// Revalidation queue for cached entities: remembers when each entity was
/// written and hands back the ids that have gone stale, oldest first, so a
/// background pass can refresh metadata without rescanning the whole cache.
struct SearchEntityRevalidationQueue: Codable, Sendable {
    static let defaultStaleAfter: TimeInterval = 7 * 24 * 3600

    var staleAfter: TimeInterval
    private(set) var storedAt: [String: Date]

    init(staleAfter: TimeInterval = SearchEntityRevalidationQueue.defaultStaleAfter, storedAt: [String: Date] = [:]) {
        self.staleAfter = max(staleAfter, 600)
        self.storedAt = storedAt
    }

    private enum CodingKeys: String, CodingKey {
        case staleAfter
        case storedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            staleAfter: try container.decodeIfPresent(TimeInterval.self, forKey: .staleAfter) ?? Self.defaultStaleAfter,
            storedAt: try container.decodeIfPresent([String: Date].self, forKey: .storedAt) ?? [:]
        )
    }

    var count: Int { storedAt.count }

    mutating func noteStored(_ entityID: String, at now: Date = Date()) {
        guard !entityID.isEmpty else { return }
        storedAt[entityID] = now
    }

    /// Called when a revalidation pass confirms/refreshes the entity.
    mutating func noteValidated(_ entityID: String, at now: Date = Date()) {
        noteStored(entityID, at: now)
    }

    mutating func remove(_ entityID: String) {
        storedAt.removeValue(forKey: entityID)
    }

    /// Age past the staleness threshold; 0 while still fresh.
    func staleness(of entityID: String, at now: Date = Date()) -> TimeInterval {
        guard let stored = storedAt[entityID] else { return .greatestFiniteMagnitude }
        return max(0, now.timeIntervalSince(stored) - staleAfter)
    }

    /// Ids overdue for revalidation, most stale first.
    func due(at now: Date = Date(), limit: Int = 50) -> [String] {
        let cutoff = now.addingTimeInterval(-staleAfter)
        return storedAt
            .filter { $0.value < cutoff }
            .sorted { $0.value < $1.value }
            .prefix(limit)
            .map { $0.key }
    }

    /// Drops bookkeeping for entities no longer in the cache.
    mutating func reconcile(keeping entityIDs: Set<String>) {
        storedAt = storedAt.filter { entityIDs.contains($0.key) }
    }
}
