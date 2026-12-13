import Foundation

/// Session-local boost: entities opened during this app session are boosted in
/// later searches, decaying over a short half-life and forgotten entirely when
/// the process restarts. Purely in-memory by design.
actor SearchSessionBoost {
    struct OpenedEntry: Sendable {
        var entityID: String
        var kind: SearchEntityKind
        var openedAt: Date
        var opens: Int
    }

    static let defaultHalfLife: TimeInterval = 20 * 60
    static let defaultCapacity = 200
    static let maximumBoost = 0.3

    private var entries: [String: OpenedEntry] = [:]
    private var recency: [String] = []
    private let halfLife: TimeInterval
    private let capacity: Int

    init(halfLife: TimeInterval = SearchSessionBoost.defaultHalfLife, capacity: Int = SearchSessionBoost.defaultCapacity) {
        self.halfLife = max(halfLife, 60)
        self.capacity = max(capacity, 8)
    }

    var count: Int { entries.count }

    func noteOpened(_ entity: SearchEntity, at now: Date = Date()) {
        var entry = entries[entity.id] ?? OpenedEntry(entityID: entity.id, kind: entity.kind, openedAt: now, opens: 0)
        entry.opens += 1
        entry.openedAt = now
        entries[entity.id] = entry
        recency.removeAll { $0 == entity.id }
        recency.insert(entity.id, at: 0)
        while recency.count > capacity, let evicted = recency.popLast() {
            entries.removeValue(forKey: evicted)
        }
    }

    /// Boost in `[0, maximumBoost]`, decayed by time since the last open and
    /// grown (saturating) by repeated opens.
    func boost(for entityID: String, at now: Date = Date()) -> Double {
        guard let entry = entries[entityID] else { return 0 }
        let age = max(0, now.timeIntervalSince(entry.openedAt))
        let freshness = exp(-log(2) * age / halfLife)
        let strength = min(1, log1p(Double(entry.opens)) / log1p(4))
        let boost = Self.maximumBoost * freshness * (0.5 + 0.5 * strength)
        return boost.isFinite ? boost : 0
    }

    /// Which kinds the user has been opening this session — lets ranking lean
    /// into "artist browsing mode" vs "song hunting mode".
    func kindTendencies() -> [SearchEntityKind: Double] {
        var totals: [SearchEntityKind: Double] = [:]
        let now = Date()
        for entry in entries.values {
            let age = max(0, now.timeIntervalSince(entry.openedAt))
            totals[entry.kind, default: 0] += Double(entry.opens) * exp(-log(2) * age / halfLife)
        }
        return totals
    }

    func recentlyOpened(limit: Int) -> [OpenedEntry] {
        recency.prefix(limit).compactMap { entries[$0] }
    }

    func reset() {
        entries.removeAll()
        recency.removeAll()
    }
}
