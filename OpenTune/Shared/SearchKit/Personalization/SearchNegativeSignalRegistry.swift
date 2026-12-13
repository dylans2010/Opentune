import Foundation

/// Registry of negative personalization signals: suggestions the user skipped
/// past or explicitly dismissed are suppressed, and the suppression decays
/// with a half-life so taste can change.
///
/// Subjects are entity identifiers (e.g. `song:abc`) or normalized query keys,
/// matching the identifiers used elsewhere in SearchKit.
actor SearchNegativeSignalRegistry {
    struct Signal: Codable, Hashable, Sendable {
        var strength: Double
        var lastAt: Date
        var count: Int
    }

    /// Persisted form; additive decoding keeps older snapshots loadable.
    struct Snapshot: Codable, Sendable {
        var version: Int
        var signals: [String: Signal]

        private enum CodingKeys: String, CodingKey {
            case version
            case signals
        }

        init(version: Int, signals: [String: Signal]) {
            self.version = version
            self.signals = signals
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            signals = try container.decodeIfPresent([String: Signal].self, forKey: .signals) ?? [:]
        }
    }

    static let snapshotVersion = 1
    static let defaultHalfLife: TimeInterval = 14 * 24 * 3600
    static let suppressionThreshold = 0.5
    private static let epsilon = 0.02

    private var signals: [String: Signal] = [:]
    private let halfLife: TimeInterval
    private let capacity: Int

    init(halfLife: TimeInterval = SearchNegativeSignalRegistry.defaultHalfLife, capacity: Int = 1_000) {
        self.halfLife = max(halfLife, 3600)
        self.capacity = max(capacity, 16)
    }

    var count: Int { signals.count }

    private func decayFactor(age: TimeInterval) -> Double {
        exp(-log(2) * max(0, age) / halfLife)
    }

    /// Records a dismissal (skip, swipe-away, "not interested") for a subject.
    func noteDismissal(_ subject: String, amount: Double = 1, at now: Date = Date()) {
        guard !subject.isEmpty else { return }
        var signal = signals[subject] ?? Signal(strength: 0, lastAt: now, count: 0)
        let aged = signal.strength * decayFactor(age: now.timeIntervalSince(signal.lastAt))
        signal.strength = min(4, aged + max(0, amount))
        signal.lastAt = now
        signal.count += 1
        signals[subject] = signal
        if signals.count > capacity { pruneToCapacity(at: now) }
    }

    /// Forgiveness: a deliberate selection of a previously dismissed subject
    /// weakens its suppression rather than deleting it outright.
    func noteSelection(_ subject: String, at now: Date = Date()) {
        guard var signal = signals[subject] else { return }
        let aged = signal.strength * decayFactor(age: now.timeIntervalSince(signal.lastAt))
        signal.strength = max(0, aged - 1.5)
        signal.lastAt = now
        if signal.strength < Self.epsilon {
            signals.removeValue(forKey: subject)
        } else {
            signals[subject] = signal
        }
    }

    /// Penalty in `[0, 1]` to subtract from a candidate's score.
    func penalty(for subject: String, at now: Date = Date()) -> Double {
        guard let signal = signals[subject] else { return 0 }
        let aged = signal.strength * decayFactor(age: now.timeIntervalSince(signal.lastAt))
        return min(1, aged / 2)
    }

    /// Strongest penalty across the entity's identifier and its normalized
    /// title — a dismissed suggestion may be keyed either way.
    func penalty(for entity: SearchEntity, at now: Date = Date()) -> Double {
        max(
            penalty(for: entity.id, at: now),
            penalty(for: SearchText.normalizedKey(entity.title), at: now)
        )
    }

    func isSuppressed(_ subject: String, threshold: Double = suppressionThreshold, at now: Date = Date()) -> Bool {
        penalty(for: subject, at: now) >= threshold
    }

    func exportSnapshot() -> Snapshot {
        Snapshot(version: Self.snapshotVersion, signals: signals)
    }

    func restore(_ snapshot: Snapshot) {
        signals = snapshot.signals
    }

    /// Drops fully-decayed signals; returns how many were removed.
    @discardableResult
    func prune(at now: Date = Date()) -> Int {
        let before = signals.count
        signals = signals.filter { $0.value.strength * decayFactor(age: now.timeIntervalSince($0.value.lastAt)) > Self.epsilon }
        return before - signals.count
    }

    private func pruneToCapacity(at now: Date) {
        let weakest = signals
            .map { (key: $0.key, weight: $0.value.strength * decayFactor(age: now.timeIntervalSince($0.value.lastAt))) }
            .sorted { $0.weight < $1.weight }
            .prefix(signals.count - capacity)
        for item in weakest {
            signals.removeValue(forKey: item.key)
        }
    }
}
