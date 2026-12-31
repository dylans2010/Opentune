import Foundation
import WatchFaceKitCore

/// Memory-aware cache for prepared previews and processed artwork bytes.
/// Bounded by bytes and entry count; never touches user data on eviction.
public actor WFKCacheManager {
    public static let shared = WFKCacheManager()

    public struct Metrics: Codable, Hashable, Sendable {
        public var bytes: Int
        public var entries: Int
        public var hits: Int
        public var misses: Int
    }

    private var storage: [String: Data] = [:]
    private var order: [String] = []
    private var bytes = 0
    private var hits = 0
    private var misses = 0

    private let maxBytes: Int
    private let maxEntries: Int

    public init(maxBytes: Int = 24 * 1024 * 1024, maxEntries: Int = 96) {
        self.maxBytes = max(0, maxBytes)
        self.maxEntries = max(0, maxEntries)
    }

    public func data(forKey key: String) -> Data? {
        guard let value = storage[key] else {
            misses += 1
            return nil
        }
        hits += 1
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    public func store(_ data: Data, forKey key: String) {
        guard data.count <= maxBytes, maxEntries > 0 else { return }
        if let existing = storage[key] {
            bytes -= existing.count
            order.removeAll { $0 == key }
        }
        storage[key] = data
        order.append(key)
        bytes += data.count
        evictIfNeeded()
    }

    public func remove(_ key: String) {
        if let existing = storage.removeValue(forKey: key) {
            bytes -= existing.count
        }
        order.removeAll { $0 == key }
    }

    public func removeAll() {
        storage.removeAll()
        order.removeAll()
        bytes = 0
    }

    /// Drops decoded bytes (called on memory warnings) but keeps hit counters.
    public func purge() {
        storage.removeAll()
        order.removeAll()
        bytes = 0
    }

    public func metrics() -> Metrics {
        Metrics(bytes: bytes, entries: storage.count, hits: hits, misses: misses)
    }

    private func evictIfNeeded() {
        while (bytes > maxBytes || storage.count > maxEntries), !order.isEmpty {
            let oldest = order.removeFirst()
            if let removed = storage.removeValue(forKey: oldest) {
                bytes -= removed.count
            }
        }
    }
}
