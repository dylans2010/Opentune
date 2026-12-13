import Foundation

/// TTL jitter: expands each key's effective lifetime by a deterministic,
/// key-derived offset so a batch of entries stored together does not all
/// expire at the same instant (anti-thundering-herd).
///
/// The jitter is derived from the key's SHA-256 (via `SearchCacheHash`), so it
/// is stable across launches and identical on every device path — no stored
/// randomness needed.
struct SearchTTLJitter: Hashable, Sendable {
    /// Maximum fractional expansion applied to the base TTL, in `[0, 0.5]`.
    var fraction: Double

    init(fraction: Double = 0.15) {
        self.fraction = min(0.5, max(0, fraction))
    }

    /// Deterministic jitter multiplier in `[1, 1 + fraction]`.
    func multiplier(for key: String) -> Double {
        guard fraction > 0, !key.isEmpty else { return 1 }
        let digest = SearchCacheHash.hex(key)
        let bits = UInt64(digest.prefix(16), radix: 16) ?? 0
        return 1 + fraction * (Double(bits) / Double(UInt64.max))
    }

    /// Effective lifetime for a key: `base` expanded by the key's jitter.
    func lifetime(base: TimeInterval, for key: String) -> TimeInterval {
        base * multiplier(for: key)
    }

    /// Absolute expiry for an entry stored at `storedAt`.
    func expiry(storedAt: Date, base: TimeInterval, key: String) -> Date {
        storedAt.addingTimeInterval(lifetime(base: base, for: key))
    }

    func isFresh(storedAt: Date, base: TimeInterval, key: String, at now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(storedAt)
        return age >= 0 && age <= lifetime(base: base, for: key)
    }
}
