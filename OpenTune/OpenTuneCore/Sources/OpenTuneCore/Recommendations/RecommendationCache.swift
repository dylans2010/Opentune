import Foundation

private struct CachedRecommendationList: Codable, Sendable {
    var seedVideoId: String
    var contextHash: String
    var cachedAt: Date
    var songs: [Song]
}

public actor RecommendationCache: FeatureCacheParticipant {
    public static let shared = RecommendationCache()

    public static let maxDiskBytes: Int64 = 100 * 1024 * 1024
    public static let timeToLive: TimeInterval = 7 * 86_400
    private static let maxMemoryEntries = 32

    public nonisolated let cacheID = "Recommendations"
    public nonisolated let cacheDisplayName = "Recommendations"

    private var memory: [String: CachedRecommendationList] = [:]
    private var memoryOrder: [String] = []

    public init() {}

    private var directory: URL { FeatureCacheDirectory.url("Recommendations") }

    public static func contextHash(for context: RecommendationContext) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        func mix(_ string: String) {
            for byte in string.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x100000001b3
            }
            hash ^= 0xff
            hash &*= 0x100000001b3
        }
        mix(context.seedSong.videoId)
        for videoId in context.playlistSongs.map(\.videoId).sorted() { mix(videoId) }
        for videoId in context.excludedVideoIds.sorted() { mix(videoId) }
        return String(format: "%016llx", hash)
    }

    public func loadRecommendations(seedVideoId: String, contextHash: String) async -> [Song]? {
        let key = cacheKey(seedVideoId: seedVideoId, contextHash: contextHash)
        if let entry = memory[key], !isExpired(entry) { return entry.songs }
        let url = fileURL(forKey: key)
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(CachedRecommendationList.self, from: data) else {
            return nil
        }
        guard !isExpired(entry) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        remember(entry, key: key)
        return entry.songs
    }

    public func storeRecommendations(_ songs: [Song], seedVideoId: String, contextHash: String) async {
        guard !songs.isEmpty else { return }
        let key = cacheKey(seedVideoId: seedVideoId, contextHash: contextHash)
        let entry = CachedRecommendationList(
            seedVideoId: seedVideoId,
            contextHash: contextHash,
            cachedAt: Date(),
            songs: songs
        )
        remember(entry, key: key)
        let url = fileURL(forKey: key)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: usage.bytes,
            diskEntries: usage.entries,
            memoryEntries: memory.count
        )
    }

    public func purgeCacheMemory() async {
        memory.removeAll()
        memoryOrder.removeAll()
    }

    public func clearCache() async {
        memory.removeAll()
        memoryOrder.removeAll()
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in contents {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func pruneCache() async {
        memory = memory.filter { !isExpired($0.value) }
        memoryOrder = memoryOrder.filter { memory[$0] != nil }
        FeatureCacheDirectory.prune(directory, maxBytes: Self.maxDiskBytes, maxAge: Self.timeToLive)
    }

    private func cacheKey(seedVideoId: String, contextHash: String) -> String {
        "\(sanitized(seedVideoId))-\(contextHash)"
    }

    private func fileURL(forKey key: String) -> URL {
        directory.appendingPathComponent("\(key).json")
    }

    private func isExpired(_ entry: CachedRecommendationList) -> Bool {
        Date().timeIntervalSince(entry.cachedAt) > Self.timeToLive
    }

    private func remember(_ entry: CachedRecommendationList, key: String) {
        if memory[key] == nil {
            memoryOrder.append(key)
            while memoryOrder.count > Self.maxMemoryEntries, let oldest = memoryOrder.first {
                memoryOrder.removeFirst()
                memory.removeValue(forKey: oldest)
            }
        }
        memory[key] = entry
    }

    private func sanitized(_ videoId: String) -> String {
        String(videoId.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
    }
}
