import CryptoKit
import Foundation

/// Disposable on-disk cache under `Caches/OpenTune/Social/` with TTL pruning,
/// byte-budget enforcement, privacy revocation purging, and metrics reporting.
public actor SocialCacheManager {
    public static let cacheIdentifier = "com.opentune.cache.social"
    public static let cacheDisplayName = "Social Cache"

    private struct CacheEnvelope: Codable {
        var key: String
        var ownerUserId: String?
        var createdAt: Date
        var expiresAt: Date
        var data: Data
    }

    private let cacheDirectory: URL
    private let fileManager: FileManager
    private let maxDiskBytes: Int64
    private let defaultTTL: TimeInterval
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var lastPrunedAt: Date?

    public init(
        cacheDirectory: URL? = nil,
        maxDiskBytes: Int64 = 32 * 1024 * 1024,
        defaultTTL: TimeInterval = 24 * 60 * 60,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        self.maxDiskBytes = max(1024 * 1024, maxDiskBytes)
        self.defaultTTL = max(60, defaultTTL)
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.cacheDirectory = caches
                .appendingPathComponent("OpenTune", isDirectory: true)
                .appendingPathComponent("Social", isDirectory: true)
        }
        self.encoder = FirestoreCodableHelpers.makeJSONEncoder()
        self.decoder = FirestoreCodableHelpers.makeJSONDecoder()
    }

    /// Registers this cache with the host app's `SocialCacheBridge` (e.g., `GlobalCacheManager`).
    public func register(with bridge: any SocialCacheBridge) async {
        await bridge.registerSocialCache(
            identifier: Self.cacheIdentifier,
            displayName: Self.cacheDisplayName,
            sizeProvider: { [self] in
                await self.metrics()
            },
            purgeHandler: { [self] in
                await self.purgeAll()
            }
        )
    }

    /// Stores a `Codable` value under `key` with an optional owner user ID (for privacy revocation purges).
    public func set<T: Codable>(
        _ value: T,
        forKey key: String,
        ownerUserId: String? = nil,
        ttl: TimeInterval? = nil
    ) throws {
        try ensureDirectoryExists()
        let payload = try encoder.encode(value)
        let now = Date()
        let envelope = CacheEnvelope(
            key: key,
            ownerUserId: ownerUserId,
            createdAt: now,
            expiresAt: now.addingTimeInterval(ttl ?? defaultTTL),
            data: payload
        )
        let encoded = try encoder.encode(envelope)
        let fileURL = url(forKey: key)
        try encoded.write(to: fileURL, options: [.atomic])
    }

    /// Loads a `Codable` value for `key`, returning `nil` if missing or expired.
    public func get<T: Codable>(_ type: T.Type, forKey key: String) -> T? {
        let fileURL = url(forKey: key)
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        do {
            let raw = try Data(contentsOf: fileURL)
            let envelope = try decoder.decode(CacheEnvelope.self, from: raw)
            if envelope.expiresAt < Date() {
                try? fileManager.removeItem(at: fileURL)
                return nil
            }
            return try decoder.decode(type, from: envelope.data)
        } catch {
            try? fileManager.removeItem(at: fileURL)
            return nil
        }
    }

    /// Removes a single cached key.
    public func remove(forKey key: String) {
        let fileURL = url(forKey: key)
        try? fileManager.removeItem(at: fileURL)
    }

    /// Removes all cached entries associated with a specific user ID (e.g., after blocking or privacy revocation).
    public func purgeEntries(forUserId userId: String) {
        guard let files = try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for fileURL in files {
            guard let raw = try? Data(contentsOf: fileURL),
                  let envelope = try? decoder.decode(CacheEnvelope.self, from: raw) else {
                continue
            }
            if envelope.ownerUserId == userId {
                try? fileManager.removeItem(at: fileURL)
            }
        }
    }

    /// Prunes expired entries and evicts oldest files if total size exceeds `maxDiskBytes`.
    public func prune() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else {
            return
        }

        let now = Date()
        var surviving: [(url: URL, size: Int64, modifiedAt: Date)] = []
        var totalBytes: Int64 = 0

        for fileURL in files {
            if let raw = try? Data(contentsOf: fileURL),
               let envelope = try? decoder.decode(CacheEnvelope.self, from: raw),
               envelope.expiresAt < now {
                try? fileManager.removeItem(at: fileURL)
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? .distantPast
            surviving.append((fileURL, size, modified))
            totalBytes += size
        }

        if totalBytes > maxDiskBytes {
            surviving.sort { $0.modifiedAt < $1.modifiedAt }
            for entry in surviving {
                guard totalBytes > maxDiskBytes else { break }
                try? fileManager.removeItem(at: entry.url)
                totalBytes -= entry.size
            }
        }

        lastPrunedAt = now
    }

    /// Clears the entire disposable social cache directory.
    public func purgeAll() {
        guard fileManager.fileExists(atPath: cacheDirectory.path) else { return }
        try? fileManager.removeItem(at: cacheDirectory)
        lastPrunedAt = Date()
    }

    /// Reports current disk usage and entry count.
    public func metrics() -> SocialCacheMetrics {
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return SocialCacheMetrics(diskBytes: 0, entryCount: 0, lastPrunedAt: lastPrunedAt)
        }

        var totalBytes: Int64 = 0
        for fileURL in files {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
            totalBytes += Int64(values?.fileSize ?? 0)
        }
        return SocialCacheMetrics(
            diskBytes: totalBytes,
            entryCount: files.count,
            lastPrunedAt: lastPrunedAt
        )
    }

    // MARK: - Private

    private func ensureDirectoryExists() throws {
        if !fileManager.fileExists(atPath: cacheDirectory.path) {
            try fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    private func url(forKey key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).cache", isDirectory: false)
    }
}
