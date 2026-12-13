import Foundation

/// A keyed affinity table where every signal decays exponentially with a
/// configurable half-life. Fresh behaviour dominates and stale taste fades
/// smoothly instead of being reset, so the model can stay on disk indefinitely.
///
/// Keys are arbitrary strings (normalized artist names, entity identifiers,
/// `SearchEntityKind` raw values); weights are clamped to `maximumWeight` so a
/// single repeated signal saturates instead of growing without bound.
struct SearchAffinityDecayModel: Codable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var weight: Double
        var lastUpdated: Date
    }

    static let defaultHalfLife: TimeInterval = 21 * 24 * 3600
    static let defaultMaximumWeight = 4.0
    static let decayEpsilon = 0.01

    var halfLife: TimeInterval
    var maximumWeight: Double
    private(set) var entries: [String: Entry]

    init(
        halfLife: TimeInterval = SearchAffinityDecayModel.defaultHalfLife,
        maximumWeight: Double = SearchAffinityDecayModel.defaultMaximumWeight,
        entries: [String: Entry] = [:]
    ) {
        self.halfLife = max(halfLife, 60)
        self.maximumWeight = max(maximumWeight, 0.1)
        self.entries = entries
    }

    private enum CodingKeys: String, CodingKey {
        case halfLife
        case maximumWeight
        case entries
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let halfLife = try container.decodeIfPresent(TimeInterval.self, forKey: .halfLife)
            ?? Self.defaultHalfLife
        let maximumWeight = try container.decodeIfPresent(Double.self, forKey: .maximumWeight)
            ?? Self.defaultMaximumWeight
        self.init(
            halfLife: halfLife,
            maximumWeight: maximumWeight,
            entries: try container.decodeIfPresent([String: Entry].self, forKey: .entries) ?? [:]
        )
    }

    var isEmpty: Bool { entries.isEmpty }

    func decayFactor(age: TimeInterval) -> Double {
        exp(-log(2) * max(0, age) / halfLife)
    }

    func decayedWeight(_ entry: Entry, at now: Date) -> Double {
        entry.weight * decayFactor(age: now.timeIntervalSince(entry.lastUpdated))
    }

    /// Current decayed affinity in `[0, maximumWeight]`.
    func value(for key: String, at now: Date = Date()) -> Double {
        guard let entry = entries[key] else { return 0 }
        return decayedWeight(entry, at: now)
    }

    /// Normalized affinity in `[0, 1]` for ranking.
    func normalizedValue(for key: String, at now: Date = Date()) -> Double {
        let value = value(for: key, at: now)
        return min(1, value / maximumWeight)
    }

    /// Adds `amount` to the key after decaying its stored weight to `now`.
    mutating func record(_ key: String, amount: Double = 1, at now: Date = Date()) {
        guard !key.isEmpty else { return }
        let current = entries[key].map { decayedWeight($0, at: now) } ?? 0
        entries[key] = Entry(weight: min(maximumWeight, current + max(0, amount)), lastUpdated: now)
    }

    /// Absorbs another model, decaying both sides to `now` before summing.
    mutating func merge(_ other: SearchAffinityDecayModel, at now: Date = Date()) {
        for (key, entry) in other.entries {
            let incoming = other.decayedWeight(entry, at: now)
            guard incoming > Self.decayEpsilon else { continue }
            record(key, amount: incoming, at: now)
        }
    }

    /// Keys ordered by decayed weight, strongest first.
    func topKeys(limit: Int, at now: Date = Date()) -> [(key: String, weight: Double)] {
        var ranked: [(key: String, weight: Double)] = []
        ranked.reserveCapacity(entries.count)
        for (key, entry) in entries {
            let weight = decayedWeight(entry, at: now)
            if weight > Self.decayEpsilon {
                ranked.append((key: key, weight: weight))
            }
        }
        ranked.sort { lhs, rhs in
            lhs.weight == rhs.weight ? lhs.key < rhs.key : lhs.weight > rhs.weight
        }
        if ranked.count > limit {
            ranked.removeSubrange(limit...)
        }
        return ranked
    }

    /// Drops entries whose decayed weight fell below `minimumWeight`.
    mutating func prune(minimumWeight: Double = SearchAffinityDecayModel.decayEpsilon, at now: Date = Date()) {
        entries = entries.filter { decayedWeight($0.value, at: now) > minimumWeight }
    }
}
