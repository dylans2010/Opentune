import Foundation

/// The result of comparing the watch's current content with the manifest the
/// iPhone asked for. Only differences travel; the whole library never does.
public struct LCWManifestDiff: Sendable, Equatable {
    public var missing: [LCWManifestEntry]
    public var updated: [LCWManifestEntry]
    public var removed: [LCWManifestEntry]
    public var valid: [LCWManifestEntry]
    public var unsupported: [LCWManifestEntry]
    public var corrupted: [LCWManifestEntry]

    public init(
        missing: [LCWManifestEntry] = [],
        updated: [LCWManifestEntry] = [],
        removed: [LCWManifestEntry] = [],
        valid: [LCWManifestEntry] = [],
        unsupported: [LCWManifestEntry] = [],
        corrupted: [LCWManifestEntry] = []
    ) {
        self.missing = missing
        self.updated = updated
        self.removed = removed
        self.valid = valid
        self.unsupported = unsupported
        self.corrupted = corrupted
    }

    /// Ordered by priority, then by size (small items keep progress visible).
    public var transferQueue: [LCWManifestEntry] {
        (missing + updated + corrupted).sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.expectedByteSize < rhs.expectedByteSize
        }
    }

    public var requiredBytes: Int64 {
        transferQueue.reduce(0) { $0 + max(0, $1.expectedByteSize) }
    }

    public var isEmpty: Bool {
        missing.isEmpty && updated.isEmpty && removed.isEmpty && corrupted.isEmpty
    }
}

public enum LCWManifestPlanner {
    /// Compares the desired manifest with what the watch already reports.
    /// `existing` carries the watch's stored entries with their real state.
    public static func diff(
        desired: LCWSyncManifest,
        existing: [LCWManifestEntry]
    ) -> LCWManifestDiff {
        var existingByID: [String: LCWManifestEntry] = [:]
        for entry in existing {
            existingByID[entry.id] = entry
        }
        var result = LCWManifestDiff()
        var desiredIDs = Set<String>()

        for entry in desired.entries {
            desiredIDs.insert(entry.id)
            if entry.eligibility == .notEligible {
                result.unsupported.append(entry)
                continue
            }
            guard let local = existingByID[entry.id] else {
                result.missing.append(entry)
                continue
            }
            if local.state == .failed {
                result.corrupted.append(entry)
            } else if local.contentRevision != entry.contentRevision {
                result.updated.append(entry)
            } else if entry.eligibility == .offline, local.state != .complete {
                result.missing.append(entry)
            } else {
                result.valid.append(entry)
            }
        }

        for entry in existing where !desiredIDs.contains(entry.id) {
            // Metadata entries are rewritten by the next snapshot; only real
            // files are removed, and only when they were part of the sync.
            if entry.kind == .audio || entry.kind == .artwork || entry.kind == .lyrics {
                result.removed.append(entry)
            }
        }
        return result
    }

    /// Bytes the watch would need to free before the queue fits.
    public static func storageShortfall(
        diff: LCWManifestDiff,
        availableBytes: Int64,
        limitBytes: Int64
    ) -> Int64 {
        let usable = min(LCWStorageMath.usableBytes(available: availableBytes), max(0, limitBytes))
        return max(0, diff.requiredBytes - usable)
    }
}

/// Transfer ordering: interactive work is never blocked by bulk music, and
/// priority ties are broken by the manifest's own order.
public enum LCWTransferPriority {
    public static let authorization = 1
    public static let configuration = 5
    public static let playbackState = 10
    public static let libraryMetadata = 20
    public static let currentArtwork = 25
    public static let favoritesMetadata = 30
    public static let selectedAudio = 40
    public static let upcomingArtwork = 50
    public static let remainingArtwork = 60
    public static let lyricsAndRecommendations = 70
}

/// Coalesces repeated sync requests so one library change does not start three
/// jobs.
public struct LCWTransferCoalescer: Sendable {
    private var pending: Set<String> = []
    private let limit: Int

    public init(limit: Int = 3) {
        self.limit = limit
    }

    public mutating func request(_ key: String) -> Bool {
        guard pending.count < limit, !pending.contains(key) else { return false }
        pending.insert(key)
        return true
    }

    public mutating func finish(_ key: String) {
        pending.remove(key)
    }

    public var isFull: Bool { pending.count >= limit }
}

/// Idempotent job bookkeeping, persisted between launches.
public struct LCWSyncJob: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var manifestRevision: Int64
    public var createdAt: Date
    public var updatedAt: Date
    public var completedIDs: [String]
    public var failedIDs: [String]
    public var pendingIDs: [String]
    public var verifiedBytes: Int64
    public var expectedBytes: Int64

    public init(
        id: String = UUID().uuidString,
        manifestRevision: Int64,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        completedIDs: [String] = [],
        failedIDs: [String] = [],
        pendingIDs: [String] = [],
        verifiedBytes: Int64 = 0,
        expectedBytes: Int64 = 0
    ) {
        self.id = id
        self.manifestRevision = manifestRevision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedIDs = completedIDs
        self.failedIDs = failedIDs
        self.pendingIDs = pendingIDs
        self.verifiedBytes = verifiedBytes
        self.expectedBytes = expectedBytes
    }

    public var isFinished: Bool { pendingIDs.isEmpty }

    public var progress: Double {
        guard expectedBytes > 0 else { return isFinished ? 1 : 0 }
        return min(1, max(0, Double(verifiedBytes) / Double(expectedBytes)))
    }

    /// Marks an item complete once. Returns false for a duplicate report.
    public mutating func markComplete(_ contentID: String, bytes: Int64, at date: Date = Date()) -> Bool {
        guard !completedIDs.contains(contentID) else { return false }
        completedIDs.append(contentID)
        pendingIDs.removeAll { $0 == contentID }
        failedIDs.removeAll { $0 == contentID }
        verifiedBytes += max(0, bytes)
        updatedAt = date
        return true
    }

    public mutating func markFailed(_ contentID: String, at date: Date = Date()) {
        guard !failedIDs.contains(contentID) else { return }
        failedIDs.append(contentID)
        pendingIDs.removeAll { $0 == contentID }
        updatedAt = date
    }
}
