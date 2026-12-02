import Foundation

/// Small JSON-on-disk cache owned by RadioService. Entries carry their own TTL
/// so station lists (minutes) and facets (a day) can share one directory.
actor RadioCache {
    struct Record<Value: Codable & Sendable>: Codable, Sendable {
        var storedAt: Date
        var ttl: TimeInterval
        var value: Value
    }

    private struct MemoryEntry {
        var data: Data
        var storedAt: Date
        var ttl: TimeInterval
    }

    nonisolated let directory: URL

    private let memoryLimit: Int
    private let diskLimit: Int64
    private var memory: [String: MemoryEntry] = [:]
    private var order: [String] = []

    init(directory: URL, memoryLimit: Int = 48, diskLimit: Int64 = 12 * 1_024 * 1_024) {
        self.directory = directory
        self.memoryLimit = max(1, memoryLimit)
        self.diskLimit = max(1_024, diskLimit)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var memoryCount: Int { memory.count }

    /// Returns a cached value. Fresh entries are always returned; stale entries
    /// only when allowStale is true (offline fallback).
    func load<Value: Codable & Sendable>(
        _ type: Value.Type = Value.self,
        key: String,
        allowStale: Bool,
        now: Date = Date()
    ) -> Value? {
        if let entry = memory[key] {
            if let value = decode(Value.self, from: entry.data),
               RadioCachePolicy.isFresh(storedAt: entry.storedAt, ttl: entry.ttl, now: now) || allowStale {
                touch(key)
                return value
            }
            if !allowStale { return nil }
        }

        let url = fileURL(key)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record<Value>.self, from: data) else {
            return nil
        }
        let fresh = RadioCachePolicy.isFresh(storedAt: record.storedAt, ttl: record.ttl, now: now)
        guard fresh || allowStale else { return nil }
        remember(key: key, data: data, storedAt: record.storedAt, ttl: record.ttl)
        return record.value
    }

    func store<Value: Codable & Sendable>(
        _ value: Value,
        key: String,
        ttl: TimeInterval,
        now: Date = Date()
    ) {
        let record = Record(storedAt: now, ttl: max(1, ttl), value: value)
        guard let data = try? JSONEncoder().encode(record) else { return }
        remember(key: key, data: data, storedAt: record.storedAt, ttl: record.ttl)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(key), options: .atomic)
    }

    func purgeMemory() {
        memory.removeAll()
        order.removeAll()
    }

    func clear() {
        purgeMemory()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    func pruneDisk() {
        FeatureCacheDirectory.prune(directory, maxBytes: diskLimit, maxAge: 14 * 86_400)
    }

    private func decode<Value: Codable & Sendable>(_ type: Value.Type, from data: Data) -> Value? {
        (try? JSONDecoder().decode(Record<Value>.self, from: data))?.value
    }

    private func remember(key: String, data: Data, storedAt: Date, ttl: TimeInterval) {
        memory[key] = MemoryEntry(data: data, storedAt: storedAt, ttl: ttl)
        touch(key)
        while order.count > memoryLimit, let oldest = order.first {
            order.removeFirst()
            memory.removeValue(forKey: oldest)
        }
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func fileURL(_ key: String) -> URL {
        directory.appendingPathComponent(CacheStorage.fnv1a(key) + ".json")
    }
}
