import Foundation

/// Learns which typed prefixes historically ended in a selection, so typing
/// the first few characters of a familiar query can surface the entity the
/// user usually picks — before the query is even finished.
actor SearchPrefixLearningStore {
    struct Tally: Codable, Hashable, Sendable {
        var count: Double
        var lastAt: Date
    }

    struct Snapshot: Codable, Sendable {
        var version: Int
        var table: [String: [String: Tally]]

        private enum CodingKeys: String, CodingKey {
            case version
            case table
        }

        init(version: Int, table: [String: [String: Tally]]) {
            self.version = version
            self.table = table
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            table = try container.decodeIfPresent([String: [String: Tally]].self, forKey: .table) ?? [:]
        }
    }

    static let snapshotVersion = 1
    static let minimumPrefixLength = 2
    static let maximumPrefixLength = 12
    static let defaultHalfLife: TimeInterval = 45 * 24 * 3600
    private static let epsilon = 0.05

    private var table: [String: [String: Tally]] = [:]
    private let halfLife: TimeInterval
    private let maximumPrefixes: Int
    private let maximumEntitiesPerPrefix: Int

    init(
        halfLife: TimeInterval = SearchPrefixLearningStore.defaultHalfLife,
        maximumPrefixes: Int = 2_000,
        maximumEntitiesPerPrefix: Int = 24
    ) {
        self.halfLife = max(halfLife, 3600)
        self.maximumPrefixes = max(maximumPrefixes, 32)
        self.maximumEntitiesPerPrefix = max(maximumEntitiesPerPrefix, 4)
    }

    var prefixCount: Int { table.count }

    private func decayFactor(age: TimeInterval) -> Double {
        exp(-log(2) * max(0, age) / halfLife)
    }

    /// Records that typing `query` ended in selecting `entityID`. Every prefix
    /// of the normalized query (2…12 characters) gets credit.
    func recordSelection(query: String, entityID: String, at now: Date = Date()) {
        let key = SearchText.normalizedKey(query)
        guard !key.isEmpty, !entityID.isEmpty else { return }
        let upper = min(key.count, Self.maximumPrefixLength)
        guard upper >= Self.minimumPrefixLength else { return }
        for length in Self.minimumPrefixLength...upper {
            let prefix = String(key.prefix(length))
            var tallies = table[prefix] ?? [:]
            var tally = tallies[entityID] ?? Tally(count: 0, lastAt: now)
            tally.count = tally.count * decayFactor(age: now.timeIntervalSince(tally.lastAt)) + 1
            tally.lastAt = now
            tallies[entityID] = tally
            table[prefix] = tallies
        }
        if table.count > maximumPrefixes { pruneToCapacity(at: now) }
    }

    /// Entities most often selected after this prefix, with their decayed
    /// share of the prefix's selections — already normalized to `[0, 1]`.
    func likelySelections(forPrefix input: String, limit: Int = 5, at now: Date = Date()) -> [(entityID: String, weight: Double)] {
        let key = SearchText.normalizedKey(input)
        guard key.count >= Self.minimumPrefixLength, let tallies = table[key] else { return [] }
        var decayed: [(entityID: String, weight: Double)] = []
        var total = 0.0
        for (entityID, tally) in tallies {
            let weight = tally.count * decayFactor(age: now.timeIntervalSince(tally.lastAt))
            guard weight > Self.epsilon else { continue }
            decayed.append((entityID: entityID, weight: weight))
            total += weight
        }
        guard total > 0 else { return [] }
        return decayed
            .sorted { $0.weight == $1.weight ? $0.entityID < $1.entityID : $0.weight > $1.weight }
            .prefix(limit)
            .map { (entityID: $0.entityID, weight: $0.weight / total) }
    }

    /// Score in `[0, 1]` for one entity under a prefix, for ranking boosts.
    func confidence(forPrefix input: String, entityID: String, at now: Date = Date()) -> Double {
        likelySelections(forPrefix: input, limit: maximumEntitiesPerPrefix, at: now)
            .first { $0.entityID == entityID }?.weight ?? 0
    }

    func exportSnapshot() -> Snapshot {
        Snapshot(version: Self.snapshotVersion, table: table)
    }

    func restore(_ snapshot: Snapshot) {
        table = snapshot.table
    }

    /// Removes decayed-away tallies and the weakest prefixes over capacity.
    @discardableResult
    func prune(at now: Date = Date()) -> Int {
        let before = table.count
        for prefix in Array(table.keys) {
            guard let tallies = table[prefix] else { continue }
            let kept = tallies.filter { $0.value.count * decayFactor(age: now.timeIntervalSince($0.value.lastAt)) > Self.epsilon }
            if kept.isEmpty { table.removeValue(forKey: prefix) } else { table[prefix] = kept }
        }
        pruneToCapacity(at: now)
        return before - table.count
    }

    private func pruneToCapacity(at now: Date) {
        for prefix in Array(table.keys) {
            guard let tallies = table[prefix], tallies.count > maximumEntitiesPerPrefix else { continue }
            let strongest = tallies
                .map { (key: $0.key, weight: $0.value.count * decayFactor(age: now.timeIntervalSince($0.value.lastAt))) }
                .sorted { $0.weight > $1.weight }
                .prefix(maximumEntitiesPerPrefix)
            table[prefix] = Dictionary(uniqueKeysWithValues: strongest.map { ($0.key, tallies[$0.key]!) })
        }
        guard table.count > maximumPrefixes else { return }
        let weakest = table
            .map { prefix, tallies in
                (prefix: prefix, weight: tallies.values.reduce(0) {
                    $0 + $1.count * decayFactor(age: now.timeIntervalSince($1.lastAt))
                })
            }
            .sorted { $0.weight < $1.weight }
            .prefix(table.count - maximumPrefixes)
        for item in weakest {
            table.removeValue(forKey: item.prefix)
        }
    }
}
