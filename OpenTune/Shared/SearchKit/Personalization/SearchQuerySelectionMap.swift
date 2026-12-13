import Foundation

/// Tap-through learning: which entities the user actually opened for each
/// complete query. The map feeds `queryAffinity`-style boosts — picking the
/// same album twice for "after hours" makes it win that query next time.
struct SearchQuerySelectionMap: Codable, Sendable {
    struct Tally: Codable, Hashable, Sendable {
        var count: Double
        var lastAt: Date
    }

    static let defaultHalfLife: TimeInterval = 60 * 24 * 3600
    static let saturation = 5.0
    private static let epsilon = 0.05

    var halfLife: TimeInterval
    private(set) var table: [String: [String: Tally]]

    init(halfLife: TimeInterval = SearchQuerySelectionMap.defaultHalfLife, table: [String: [String: Tally]] = [:]) {
        self.halfLife = max(halfLife, 3600)
        self.table = table
    }

    private enum CodingKeys: String, CodingKey {
        case halfLife
        case table
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            halfLife: try container.decodeIfPresent(TimeInterval.self, forKey: .halfLife) ?? Self.defaultHalfLife,
            table: try container.decodeIfPresent([String: [String: Tally]].self, forKey: .table) ?? [:]
        )
    }

    var queryCount: Int { table.count }

    private static func key(for query: String) -> String {
        let normalized = SearchText.normalizedKey(query)
        return normalized.isEmpty ? SearchText.exactKey(query) : normalized
    }

    private func decayFactor(age: TimeInterval) -> Double {
        exp(-log(2) * max(0, age) / halfLife)
    }

    mutating func record(query: String, entityID: String, at now: Date = Date()) {
        let key = Self.key(for: query)
        guard !key.isEmpty, !entityID.isEmpty else { return }
        var tallies = table[key] ?? [:]
        var tally = tallies[entityID] ?? Tally(count: 0, lastAt: now)
        tally.count = tally.count * decayFactor(age: now.timeIntervalSince(tally.lastAt)) + 1
        tally.lastAt = now
        tallies[entityID] = tally
        table[key] = tallies
    }

    /// Affinity in `[0, 1]`: decayed selection share for the entity under this
    /// query, saturating so a single repeat can't dominate.
    func affinity(query: String, entityID: String, at now: Date = Date()) -> Double {
        let key = Self.key(for: query)
        guard let tally = table[key]?[entityID] else { return 0 }
        let weight = tally.count * decayFactor(age: now.timeIntervalSince(tally.lastAt))
        return min(1, log1p(weight) / log1p(Self.saturation))
    }

    /// Entities most often opened for this query, strongest first.
    func entities(forQuery query: String, limit: Int = 5, at now: Date = Date()) -> [(entityID: String, weight: Double)] {
        let key = Self.key(for: query)
        guard let tallies = table[key] else { return [] }
        var total = 0.0
        var rows: [(entityID: String, weight: Double)] = []
        for (entityID, tally) in tallies {
            let weight = tally.count * decayFactor(age: now.timeIntervalSince(tally.lastAt))
            guard weight > Self.epsilon else { continue }
            rows.append((entityID: entityID, weight: weight))
            total += weight
        }
        guard total > 0 else { return [] }
        return rows
            .sorted { $0.weight == $1.weight ? $0.entityID < $1.entityID : $0.weight > $1.weight }
            .prefix(limit)
            .map { (entityID: $0.entityID, weight: $0.weight / total) }
    }

    /// Every query key that selected this entity — used to warm suggestions.
    func queries(selecting entityID: String, at now: Date = Date()) -> [String] {
        table.filter { _, tallies in
            guard let tally = tallies[entityID] else { return false }
            return tally.count * decayFactor(age: now.timeIntervalSince(tally.lastAt)) > Self.epsilon
        }
        .map { $0.key }
        .sorted()
    }

    mutating func prune(at now: Date = Date()) {
        for key in Array(table.keys) {
            guard let tallies = table[key] else { continue }
            let kept = tallies.filter { $0.value.count * decayFactor(age: now.timeIntervalSince($0.value.lastAt)) > Self.epsilon }
            if kept.isEmpty { table.removeValue(forKey: key) } else { table[key] = kept }
        }
    }
}
