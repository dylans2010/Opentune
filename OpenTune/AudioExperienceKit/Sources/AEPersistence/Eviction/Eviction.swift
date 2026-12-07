import Foundation
import AEFoundation

/// Preventative guard that refuses to delete user-owned assets.
///
/// Protection is path-based and boundary-aware: `/x/Containers2` is not protected by a
/// `/x/Containers` root. The guard is intentionally cheap so eviction loops can call it per file.
public struct AEProtectedAssetGuard: Sendable, Hashable {
    public let protectedRoots: [URL]

    public init(protectedRoots: [URL]) {
        self.protectedRoots = protectedRoots.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
    }

    public func isProtected(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        for root in protectedRoots {
            let rootPath = root.path
            if path == rootPath || path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") {
                return true
            }
        }
        return false
    }

    public func assertDeletable(_ url: URL) throws(AEError) {
        guard !isProtected(url) else {
            throw AEError(
                code: .invalidState,
                message: "Refusing to delete a protected Audio Experience asset.",
                context: ["name": url.lastPathComponent]
            )
        }
    }
}

/// One eviction, kept for the audit log.
public struct AEEvictionRecord: Sendable, Codable, Hashable {
    public var path: String
    public var bytes: Int64
    public var reason: String
    public var timestamp: Date

    public init(path: String, bytes: Int64, reason: String, timestamp: Date = Date()) {
        self.path = path
        self.bytes = bytes
        self.reason = reason
        self.timestamp = timestamp
    }
}

/// Priority-weighted LRU eviction for disposable caches.
///
/// Entries are evicted lowest priority first, then least-recently-used. Protected paths are never
/// candidates, and the manager re-checks the guard at delete time even if a caller registered a
/// path as evictable.
public actor AEEvictableCacheQuotaManager {
    public struct Entry: Sendable, Hashable {
        public var url: URL
        public var bytes: Int64
        public var priority: Int
        public var lastAccess: Date

        public init(url: URL, bytes: Int64, priority: Int, lastAccess: Date) {
            self.url = url
            self.bytes = bytes
            self.priority = priority
            self.lastAccess = lastAccess
        }
    }

    public let protectedGuard: AEProtectedAssetGuard
    public private(set) var quotaBytes: Int64
    public var freeSpaceFloorBytes: Int64
    public private(set) var auditLog: [AEEvictionRecord] = []

    private var entries: [String: Entry] = [:]

    public init(
        quotaBytes: Int64,
        protectedGuard: AEProtectedAssetGuard,
        freeSpaceFloorBytes: Int64 = 1_000_000_000
    ) {
        self.quotaBytes = max(0, quotaBytes)
        self.protectedGuard = protectedGuard
        self.freeSpaceFloorBytes = max(0, freeSpaceFloorBytes)
    }

    public func setQuota(_ bytes: Int64) {
        quotaBytes = max(0, bytes)
    }

    public func register(url: URL, bytes: Int64, priority: Int, lastAccess: Date = Date()) {
        let standardized = url.standardizedFileURL
        entries[standardized.path] = Entry(
            url: standardized,
            bytes: max(0, bytes),
            priority: priority,
            lastAccess: lastAccess
        )
    }

    public func register(contentsOf directory: URL, priority: Int, lastAccess: Date = Date()) {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        ) else { return }
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            register(
                url: url,
                bytes: Int64(values?.fileSize ?? 0),
                priority: priority,
                lastAccess: values?.contentModificationDate ?? lastAccess
            )
        }
    }

    public func touch(url: URL, now: Date = Date()) {
        let path = url.standardizedFileURL.path
        guard var entry = entries[path] else { return }
        entry.lastAccess = now
        entries[path] = entry
    }

    public func unregister(url: URL) {
        entries.removeValue(forKey: url.standardizedFileURL.path)
    }

    public func currentBytes() -> Int64 {
        entries.values.reduce(0) { $0 + $1.bytes }
    }

    public func snapshot() -> [Entry] {
        entries.values.sorted { $0.lastAccess > $1.lastAccess }
    }

    public func clearAuditLog() {
        auditLog.removeAll()
    }

    /// Evicts until the quota is met and the free-space floor is respected.
    ///
    /// A missing file is simply forgotten; a file that cannot be deleted stays registered and the
    /// loop stops so callers can surface a real I/O failure instead of spinning.
    @discardableResult
    public func evictIfNeeded(now: Date = Date()) throws(AEError) -> [AEEvictionRecord] {
        var removed: [AEEvictionRecord] = []
        var current = currentBytes()
        let manager = FileManager.default

        var lowSpace = false
        if freeSpaceFloorBytes > 0, let free = Self.availableBytes(at: commonRoot()) {
            lowSpace = free < freeSpaceFloorBytes
        }

        while current > quotaBytes || lowSpace {
            let candidates = entries.values
                .filter { !protectedGuard.isProtected($0.url) }
                .sorted { lhs, rhs in
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    return lhs.lastAccess < rhs.lastAccess
                }
            guard let candidate = candidates.first else { break }
            try protectedGuard.assertDeletable(candidate.url)

            if manager.fileExists(atPath: candidate.url.path) {
                do {
                    try manager.removeItem(at: candidate.url)
                } catch {
                    throw .io("Unable to evict \(candidate.url.lastPathComponent).", url: candidate.url)
                }
            }
            entries.removeValue(forKey: candidate.url.path)
            current -= candidate.bytes
            let record = AEEvictionRecord(
                path: candidate.url.lastPathComponent,
                bytes: candidate.bytes,
                reason: lowSpace ? "free-space-floor" : "quota",
                timestamp: now
            )
            removed.append(record)
            auditLog.append(record)

            if lowSpace, let free = Self.availableBytes(at: commonRoot()) {
                lowSpace = free < freeSpaceFloorBytes
            } else {
                lowSpace = false
            }
        }
        return removed
    }

    // MARK: Internals

    private func commonRoot() -> URL {
        entries.values.first?.url.deletingLastPathComponent() ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    static func availableBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}
