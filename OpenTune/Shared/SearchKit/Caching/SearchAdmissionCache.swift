import Foundation

/// Two-tier cache admission: first-seen keys land in a small probationary
/// tier and are promoted to the main tier only when they are requested a
/// second time within `probationTTL`. One-off queries therefore never displace
/// hot entries in the main cache.
actor SearchAdmissionCache<Key: Hashable & Sendable, Value: Sendable> {
    struct ProbationEntry: Sendable {
        var value: Value
        var storedAt: Date
        var lastTouched: Date
    }

    private var probationary: [Key: ProbationEntry] = [:]
    private var recency: [Key] = [] // most-recent first
    private var main: SearchMemoryCache<Key, Value>
    private let probationCapacity: Int
    private let probationTTL: TimeInterval

    init(probationCapacity: Int = 32, mainCapacity: Int = 128, probationTTL: TimeInterval = 30 * 60) {
        self.probationCapacity = max(probationCapacity, 4)
        main = SearchMemoryCache(capacity: mainCapacity)
        self.probationTTL = max(probationTTL, 10)
    }

    var probationCount: Int { probationary.count }
    var mainCount: Int { main.count }

    private func touch(_ key: Key) {
        recency.removeAll { $0 == key }
        recency.insert(key, at: 0)
    }

    /// Reads a value; on a probationary hit still inside its TTL the entry is
    /// promoted into the main cache.
    func value(for key: Key, at now: Date = Date()) -> Value? {
        if let value = main.value(for: key) { return value }
        guard let entry = probationary[key] else { return nil }
        guard now.timeIntervalSince(entry.storedAt) <= probationTTL else {
            probationary.removeValue(forKey: key)
            recency.removeAll { $0 == key }
            return nil
        }
        probationary.removeValue(forKey: key)
        recency.removeAll { $0 == key }
        main.insert(entry.value, for: key)
        return entry.value
    }

    /// Non-promoting read for callers that must not affect admission order.
    func peek(_ key: Key, at now: Date = Date()) -> Value? {
        if let value = main.peek(key) { return value }
        guard let entry = probationary[key], now.timeIntervalSince(entry.storedAt) <= probationTTL else { return nil }
        return entry.value
    }

    /// Writes always go to probation (or refresh the main entry directly).
    func insert(_ value: Value, for key: Key, at now: Date = Date()) {
        if main.peek(key) != nil {
            main.insert(value, for: key)
            return
        }
        var entry = probationary[key] ?? ProbationEntry(value: value, storedAt: now, lastTouched: now)
        entry.value = value
        entry.lastTouched = now
        probationary[key] = entry
        touch(key)
        while probationary.count > probationCapacity, let evicted = recency.popLast() {
            probationary.removeValue(forKey: evicted)
        }
    }

    func remove(_ key: Key) {
        probationary.removeValue(forKey: key)
        recency.removeAll { $0 == key }
        main.remove(key)
    }

    func removeAll() {
        probationary.removeAll()
        recency.removeAll()
        main.removeAll()
    }

    /// Drops expired probationary entries; returns how many were removed.
    @discardableResult
    func sweepProbation(at now: Date = Date()) -> Int {
        var removed = 0
        for (key, entry) in Array(probationary) where now.timeIntervalSince(entry.storedAt) > probationTTL {
            probationary.removeValue(forKey: key)
            recency.removeAll { $0 == key }
            removed += 1
        }
        return removed
    }
}
