import Foundation

/// Negative-result cache with a short TTL: queries that just produced zero
/// results are remembered briefly so repeated typing does not hammer the
/// providers again. Entries expire lazily on read and eagerly via `prune`.
actor SearchNegativeResultCache {
    static let defaultTTL: TimeInterval = 5 * 60
    static let defaultCapacity = 256

    private var expiries: [String: Date] = [:]
    private var order: [String] = [] // insertion/MRU order, newest last
    private let capacity: Int

    init(capacity: Int = SearchNegativeResultCache.defaultCapacity) {
        self.capacity = max(capacity, 8)
    }

    var count: Int { expiries.count }

    /// Marks a query key as "known empty" until `now + ttl`.
    func markEmpty(_ key: String, ttl: TimeInterval = SearchNegativeResultCache.defaultTTL, at now: Date = Date()) {
        guard !key.isEmpty else { return }
        if expiries[key] == nil { order.append(key) }
        expiries[key] = now.addingTimeInterval(max(ttl, 1))
        while expiries.count > capacity, let evicted = order.first {
            order.removeFirst()
            expiries.removeValue(forKey: evicted)
        }
    }

    /// True while the key is still inside its negative TTL.
    func isKnownEmpty(_ key: String, at now: Date = Date()) -> Bool {
        guard let expiry = expiries[key] else { return false }
        guard now < expiry else {
            expiries.removeValue(forKey: key)
            order.removeAll { $0 == key }
            return false
        }
        return true
    }

    /// Remaining negative lifetime, for diagnostics and jittered retries.
    func remainingTTL(for key: String, at now: Date = Date()) -> TimeInterval? {
        guard let expiry = expiries[key], now < expiry else { return nil }
        return expiry.timeIntervalSince(now)
    }

    /// Clears a key early — e.g. the user explicitly retried and got results.
    func invalidate(_ key: String) {
        expiries.removeValue(forKey: key)
        order.removeAll { $0 == key }
    }

    /// Removes expired entries; returns how many were evicted.
    @discardableResult
    func prune(at now: Date = Date()) -> Int {
        var removed = 0
        for (key, expiry) in Array(expiries) where now >= expiry {
            expiries.removeValue(forKey: key)
            order.removeAll { $0 == key }
            removed += 1
        }
        return removed
    }

    func removeAll() {
        expiries.removeAll()
        order.removeAll()
    }
}
