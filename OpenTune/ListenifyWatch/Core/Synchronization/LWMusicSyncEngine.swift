import Foundation

/// The result of planning one synchronization round: what differs, what must
/// be freed first, and what the watch can accept right now.
struct LWSyncPlan: Sendable {
    var desiredRevision: Int64
    var diff: LCWManifestDiff
    var availableBytes: Int64
    var limitBytes: Int64
    var shortfall: Int64
    var evictionCandidates: [LCWManifestEntry]

    var canStart: Bool { shortfall == 0 }
    var requiredBytes: Int64 { diff.requiredBytes }
}

enum LWSyncEngineError: Error, Equatable, LocalizedError {
    case storageUnavailable
    case storageShortfall(needed: Int64, available: Int64)

    var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "The watch storage could not be read."
        case .storageShortfall(let needed, let available):
            return "\(Self.bytes(needed)) more space is needed. Only \(Self.bytes(available)) is free."
        }
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

/// Planning and eviction only. Transferring and verifying live in the
/// controller and the verifier so each part can be reasoned about alone.
@MainActor
final class LWMusicSyncEngine {
    private let store: LWSyncJobStore

    init(store: LWSyncJobStore = .shared) {
        self.store = store
    }

    func plan(
        desired: LCWSyncManifest,
        availableBytes: Int64,
        limitBytes: Int64,
        scope: String?
    ) -> LWSyncPlan {
        let existing = store.loadManifest(scope: scope)
        let diff = LCWManifestPlanner.diff(desired: desired, existing: existing)
        let shortfall = LCWManifestPlanner.storageShortfall(
            diff: diff,
            availableBytes: availableBytes,
            limitBytes: limitBytes
        )
        // Artwork goes before audio is ever refused.
        let eviction: [LCWManifestEntry] = shortfall > 0 ? store.evictableArtwork(scope: scope) : []
        return LWSyncPlan(
            desiredRevision: desired.revision,
            diff: diff,
            availableBytes: availableBytes,
            limitBytes: limitBytes,
            shortfall: shortfall,
            evictionCandidates: eviction
        )
    }

    /// Removes only what is no longer desired, and only files that were really
    /// stored. A failed read never produces removals.
    func applyRemovals(_ entries: [LCWManifestEntry], scope: String?) -> Int {
        var removed = 0
        for entry in entries {
            guard entry.kind == .audio || entry.kind == .artwork || entry.kind == .lyrics else { continue }
            store.removeFile(for: entry, scope: scope)
            store.removeEntry(id: entry.id, scope: scope)
            removed += 1
        }
        return removed
    }

    /// Frees cache space, returning the bytes released.
    func evict(_ entries: [LCWManifestEntry], scope: String?) -> Int64 {
        var released: Int64 = 0
        for entry in entries {
            if let url = store.fileURL(for: entry, scope: scope),
               let size = LWTransferVerifier.fileSize(at: url) {
                released += size
            }
            store.removeFile(for: entry, scope: scope)
            store.removeEntry(id: entry.id, scope: scope)
        }
        return released
    }

    func availableStorageBytes(scope: String?) -> Int64 {
        guard let directory = store.accountDirectory(scope: scope) else { return 0 }
        // watchOS does not expose the important-usage capacity, so the volume
        // capacity is the only honest number available.
        if let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let capacity = values.volumeAvailableCapacity {
            return Int64(max(0, capacity))
        }
        return 0
    }

    /// Builds the job that will be resumed after a relaunch.
    func makeJob(for plan: LWSyncPlan) -> LCWSyncJob {
        let queue = plan.diff.transferQueue
        return LCWSyncJob(
            manifestRevision: plan.desiredRevision,
            pendingIDs: queue.map(\.contentID),
            expectedBytes: queue.reduce(0) { $0 + max(0, $1.expectedByteSize) }
        )
    }
}
