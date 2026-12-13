import Foundation

/// Tracks which issued queries produced a selection. A query is "issued" when
/// submitted and "resolved" when the user picks a result afterwards; the
/// per-key and overall success rates expose how well search is actually
/// serving real intent.
struct SearchQuerySuccessTracker: Codable, Sendable {
    struct Stats: Codable, Hashable, Sendable {
        var issued: Int
        var resolved: Int
        var lastIssuedAt: Date
        var lastResolvedAt: Date?

        var rate: Double {
            issued > 0 ? Double(resolved) / Double(issued) : 0
        }
    }

    private(set) var stats: [String: Stats]
    var maximumKeys: Int

    init(stats: [String: Stats] = [:], maximumKeys: Int = 2_000) {
        self.stats = stats
        self.maximumKeys = max(maximumKeys, 32)
    }

    private enum CodingKeys: String, CodingKey {
        case stats
        case maximumKeys
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            stats: try container.decodeIfPresent([String: Stats].self, forKey: .stats) ?? [:],
            maximumKeys: try container.decodeIfPresent(Int.self, forKey: .maximumKeys) ?? 2_000
        )
    }

    private static func key(for query: String) -> String {
        let normalized = SearchText.normalizedKey(query)
        return normalized.isEmpty ? SearchText.exactKey(query) : normalized
    }

    var totalIssued: Int { stats.values.reduce(0) { $0 + $1.issued } }
    var totalResolved: Int { stats.values.reduce(0) { $0 + $1.resolved } }

    var overallSuccessRate: Double {
        totalIssued > 0 ? Double(totalResolved) / Double(totalIssued) : 0
    }

    mutating func noteIssued(_ query: String, at now: Date = Date()) {
        let key = Self.key(for: query)
        guard !key.isEmpty else { return }
        var value = stats[key] ?? Stats(issued: 0, resolved: 0, lastIssuedAt: now, lastResolvedAt: nil)
        value.issued += 1
        value.lastIssuedAt = now
        stats[key] = value
        if stats.count > maximumKeys { evictOldest() }
    }

    /// Marks the last issued query as resolved. Resolved never exceeds issued.
    mutating func noteResolved(_ query: String, at now: Date = Date()) {
        let key = Self.key(for: query)
        guard var value = stats[key] else { return }
        value.resolved = min(value.issued, value.resolved + 1)
        value.lastResolvedAt = now
        stats[key] = value
    }

    func successRate(for query: String) -> Double? {
        stats[Self.key(for: query)]?.rate
    }

    /// Queries that repeatedly fail — candidates for "did you mean" work.
    func leastSuccessful(limit: Int = 10, minimumIssued: Int = 3) -> [(key: String, rate: Double, issued: Int)] {
        stats
            .filter { $0.value.issued >= minimumIssued }
            .sorted { $0.value.rate == $1.value.rate ? $0.value.issued > $1.value.issued : $0.value.rate < $1.value.rate }
            .prefix(limit)
            .map { (key: $0.key, rate: $0.value.rate, issued: $0.value.issued) }
    }

    /// Drops keys inactive since `staleAfter`, then enforces the size cap by
    /// evicting the least recently issued.
    mutating func prune(staleAfter: TimeInterval = 90 * 24 * 3600, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-staleAfter)
        stats = stats.filter { $0.value.lastIssuedAt >= cutoff }
        if stats.count > maximumKeys { evictOldest() }
    }

    private mutating func evictOldest() {
        let victims = stats
            .sorted { $0.value.lastIssuedAt < $1.value.lastIssuedAt }
            .prefix(stats.count - maximumKeys)
        for victim in victims {
            stats.removeValue(forKey: victim.key)
        }
    }
}
