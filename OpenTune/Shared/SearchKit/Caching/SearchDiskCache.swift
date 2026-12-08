import Foundation
import OpenTuneCore

actor SearchDiskCache {
    enum Area: String, CaseIterable, Sendable {
        case results
        case suggestions
        case entities
    }

    let root: URL
    private var preparedAreas: Set<Area> = []
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(root: URL) {
        self.root = root
    }

    private func directory(for area: Area) -> URL {
        let url = root.appendingPathComponent(area.rawValue, isDirectory: true)
        if !preparedAreas.contains(area) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            preparedAreas.insert(area)
        }
        return url
    }

    private func fileURL(_ fileName: String, in area: Area) -> URL {
        directory(for: area).appendingPathComponent(fileName, isDirectory: false)
    }

    func read<Value: Codable & Sendable>(
        _ type: Value.Type,
        area: Area,
        fileName: String,
        key: String
    ) -> SearchCacheEnvelope<Value>? {
        let url = fileURL(fileName, in: area)
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        guard let envelope = try? decoder.decode(SearchCacheEnvelope<Value>.self, from: data),
              envelope.version == SearchCacheSchema.version,
              envelope.key == key else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return envelope
    }

    func write<Value: Codable & Sendable>(_ envelope: SearchCacheEnvelope<Value>, area: Area, fileName: String) {
        guard let data = try? encoder.encode(envelope) else { return }
        try? data.write(to: fileURL(fileName, in: area), options: .atomic)
    }

    func remove(area: Area, fileName: String) {
        try? FileManager.default.removeItem(at: fileURL(fileName, in: area))
    }

    static func entityShardFileName(_ shard: Int) -> String {
        "shard-\(shard).json"
    }

    static func entityShardKey(_ shard: Int) -> String {
        "v\(SearchCacheSchema.version)|entities|\(shard)"
    }

    func entity(id: String, shard: Int) -> SearchCachedEntity? {
        entityShard(shard)[id]
    }

    private func entityShard(_ shard: Int) -> [String: SearchCachedEntity] {
        read(
            [String: SearchCachedEntity].self,
            area: .entities,
            fileName: Self.entityShardFileName(shard),
            key: Self.entityShardKey(shard)
        )?.value ?? [:]
    }

    func mergeEntities(_ entities: [String: SearchCachedEntity], shard: Int, capacity: Int) {
        guard !entities.isEmpty else { return }
        var merged = entityShard(shard)
        merged.merge(entities) { _, new in new }
        if merged.count > capacity {
            let newest = merged.sorted { $0.value.storedAt > $1.value.storedAt }.prefix(max(capacity, 1))
            merged = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        let envelope = SearchCacheEnvelope(
            version: SearchCacheSchema.version,
            key: Self.entityShardKey(shard),
            storedAt: Date(),
            isComplete: true,
            value: merged
        )
        write(envelope, area: .entities, fileName: Self.entityShardFileName(shard))
    }

    func usage() -> (bytes: Int64, entries: Int) {
        FeatureCacheDirectory.usage(of: root)
    }

    func prune(maxBytes: Int64, maxAge: TimeInterval) {
        FeatureCacheDirectory.prune(root, maxBytes: maxBytes, maxAge: maxAge)
    }

    func removeAll() {
        for area in Area.allCases {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(area.rawValue, isDirectory: true))
        }
        preparedAreas.removeAll()
    }
}
