import Foundation

/// Bounded in-memory cache for generation results. Keys fingerprint the
/// prompt, resolved intent, library state and memory revision so stale results
/// are never served after the library or taste changes. Memory-aware eviction
/// keeps the footprint small; entries expire quickly since tastes move.
public actor MIECacheManager {
    public static let shared = MIECacheManager()

    private struct Entry {
        var result: MIEGenerationResult
        var storedAt: Date
        var lastAccess: Date
    }

    private var entries: [String: Entry] = [:]
    private var accessOrder: [String] = []
    private let ttl: TimeInterval = 600
    private let capacity = 60

    public init() {}

    /// Fingerprint for a generation request.
    public static func key(
        for intent: MIEGenerationIntent,
        options: MIEGenerateOptions,
        libraryFingerprint: String,
        historyCount: Int
    ) -> String {
        var hasher = Hasher()
        hasher.combine(intent.rawPrompt)
        hasher.combine(intent.artistRequirements)
        hasher.combine(intent.excludedArtistNames)
        hasher.combine(intent.moods)
        hasher.combine(intent.genres)
        hasher.combine(intent.targetSongCount)
        hasher.combine(intent.minYear)
        hasher.combine(intent.maxYear)
        hasher.combine(intent.scope)
        hasher.combine(options.length)
        hasher.combine(options.allowExplicit)
        hasher.combine(libraryFingerprint)
        hasher.combine(historyCount)
        return String(hasher.finalize())
    }

    public func result(forKey key: String, now: Date = Date()) -> MIEGenerationResult? {
        guard var entry = entries[key] else { return nil }
        guard now.timeIntervalSince(entry.storedAt) < ttl else {
            entries.removeValue(forKey: key)
            accessOrder.removeAll { $0 == key }
            return nil
        }
        entry.lastAccess = now
        entries[key] = entry
        return entry.result
    }

    public func store(_ result: MIEGenerationResult, forKey key: String, now: Date = Date()) {
        entries[key] = Entry(result: result, storedAt: now, lastAccess: now)
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
        evictIfNeeded()
    }

    private func evictIfNeeded() {
        while entries.count > capacity, let oldest = accessOrder.first {
            accessOrder.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }

    public func removeAll() {
        entries.removeAll()
        accessOrder.removeAll()
    }
}
