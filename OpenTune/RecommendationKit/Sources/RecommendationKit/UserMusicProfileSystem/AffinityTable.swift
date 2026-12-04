import Foundation

/// One learned affinity: its time-decayed value in [-1, 1], the
/// confidence in that value, how many observations produced it and when
/// it last changed.
public struct AffinityEntry: Codable, Hashable, Sendable {
    public var value: Double
    public var confidence: Double
    public var observations: Int
    public var lastUpdated: Date

    public init(value: Double = 0, confidence: Double = 0, observations: Int = 0, lastUpdated: Date) {
        self.value = value.isFinite ? AffinityMath.clamp(value, -1, 1) : 0
        self.confidence = confidence.isFinite ? AffinityMath.clamp(confidence, 0, 1) : 0
        self.observations = max(0, observations)
        self.lastUpdated = lastUpdated
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let updatedAt = try container.decodeIfPresent(Date.self, forKey: .lastUpdated) ?? .distantPast
        let decodedValue = try container.decodeIfPresent(Double.self, forKey: .value) ?? 0
        let decodedConfidence = try container.decodeIfPresent(Double.self, forKey: .confidence) ?? 0
        value = Self.sanitize(decodedValue)
        confidence = Self.sanitize(decodedConfidence)
        observations = max(0, try container.decodeIfPresent(Int.self, forKey: .observations) ?? 0)
        lastUpdated = updatedAt
    }

    private static func sanitize(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, -1), 1)
    }
}

/// A keyed table of learned affinities. Values decay with a half-life so
/// old taste fades instead of dominating forever; observations raise
/// confidence; the table stays bounded by pruning its weakest entries.
public struct AffinityTable: Codable, Hashable, Sendable {
    public var entries: [String: AffinityEntry]
    public var halfLife: TimeInterval

    public init(entries: [String: AffinityEntry] = [:], halfLife: TimeInterval = 30 * 86_400) {
        self.entries = entries
        self.halfLife = halfLife.isFinite && halfLife > 0 ? halfLife : 30 * 86_400
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decodeIfPresent([String: AffinityEntry].self, forKey: .entries) ?? [:]
        let decodedHalfLife = try container.decodeIfPresent(TimeInterval.self, forKey: .halfLife) ?? 0
        halfLife = decodedHalfLife.isFinite && decodedHalfLife > 0 ? decodedHalfLife : 30 * 86_400
    }

    public var count: Int { entries.count }

    public func value(for key: String, at now: Date = Date()) -> Double {
        guard let entry = entries[key] else { return 0 }
        return AffinityMath.decay(entry.value, from: entry.lastUpdated, to: now, halfLife: halfLife)
    }

    public func confidence(for key: String, at now: Date = Date()) -> Double {
        guard let entry = entries[key] else { return 0 }
        // Confidence is evidence, not magnitude: it fades with time and is
        // never rescaled by the learned value itself.
        return AffinityMath.clamp(
            AffinityMath.decay(entry.confidence, from: entry.lastUpdated, to: now, halfLife: halfLife),
            0, 1
        )
    }

    /// The decayed magnitude of an affinity, independent of how confident
    /// the profile is in it.
    public func magnitude(for key: String, at now: Date = Date()) -> Double {
        abs(value(for: key, at: now))
    }

    /// Records one observation. `target` is the evidence in [-1, 1] and
    /// `weight` its strength; unreliable evidence should not be passed in.
    public mutating func observe(
        key: String,
        target: Double,
        weight: Double,
        at date: Date,
        capacity: Int = 4_096
    ) {
        guard !key.isEmpty, target.isFinite, weight.isFinite, weight > 0 else { return }
        let existing = entries[key] ?? AffinityEntry(value: 0, confidence: 0, observations: 0, lastUpdated: date)
        let decayed = AffinityMath.decay(existing.value, from: existing.lastUpdated, to: date, halfLife: halfLife)
        let safeWeight = min(weight, 4)
        let nextConfidence = AffinityMath.confidence(
            observations: Double(existing.observations) + safeWeight,
            mass: 6
        )
        let blended = AffinityMath.blend(
            current: decayed,
            target: target,
            confidence: existing.confidence * 0.5 + nextConfidence * 0.5
        )
        entries[key] = AffinityEntry(
            value: blended,
            confidence: nextConfidence,
            observations: existing.observations + 1,
            lastUpdated: date
        )
        if entries.count > capacity { prune(capacity: capacity, now: date) }
    }

    /// Drops the weakest entries. Strength is the time-decayed magnitude
    /// times the time-decayed confidence, so an old strong value that has
    /// faded is pruned before a fresh one.
    private mutating func prune(capacity: Int, now: Date) {
        guard entries.count > capacity else { return }
        let ordered = entries
            .map { (key: $0.key, strength: abs(value(for: $0.key, at: now))
                * confidence(for: $0.key, at: now)) }
            .sorted { $0.strength > $1.strength }
        let keep = Set(ordered.prefix(capacity).map(\.key))
        entries = entries.filter { keep.contains($0.key) }
    }

    /// Ranked positive affinities at `now`, strongest first, with a
    /// deterministic key tie-break.
    public func ranked(at now: Date = Date(), limit: Int = 20) -> [(key: String, value: Double, confidence: Double)] {
        entries
            .map { (key: $0.key, value: value(for: $0.key, at: now), confidence: confidence(for: $0.key, at: now)) }
            .filter { $0.value > 0 && $0.confidence > 0.05 }
            .sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key < $1.key
            }
            .prefix(limit)
            .map { $0 }
    }

    public mutating func forget(_ key: String) {
        entries.removeValue(forKey: key)
    }

    public mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
    }
}
