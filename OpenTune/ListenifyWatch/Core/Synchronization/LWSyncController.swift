import Combine
import Foundation
import os

/// Payload the watch reports back after a manifest arrives, so the iPhone can
/// see exactly what the watch holds before it sends anything.
struct LWStateReport: Codable, Sendable, Equatable {
    var phase: String
    var manifestRevision: Int64
    var existing: [LCWManifestEntry]
    var completedCount: Int
    var pendingCount: Int
    var failedCount: Int
    var verifiedBytes: Int64
    var expectedBytes: Int64
    var availableBytes: Int64
    var lastError: String?
}

/// The iPhone's offer for one asset.
struct LWTransferOffer: Codable, Sendable, Equatable {
    var entryID: String
    var contentID: String
    var byteSize: Int64
    var checksum: String?
}

/// What the watch reports after a file was verified and stored.
struct LWVerificationReport: Codable, Sendable, Equatable {
    var entryID: String
    var contentID: String
    var checksum: String
    var byteSize: Int64
    var fileName: String
    var verifiedAt: Date
}

/// Outcome of one asset, success or failure, so the iPhone never assumes.
struct LWTransferResultReport: Codable, Sendable, Equatable {
    var entryID: String
    var contentID: String
    var succeeded: Bool
    var reason: String?
    var reportedAt: Date
}

enum LWSyncPhase: String, Sendable, Equatable {
    case idle
    case preparing
    case transferring
    case verifying
    case finished
    case paused
    case failed

    var label: String {
        switch self {
        case .idle: return "Waiting"
        case .preparing: return "Preparing"
        case .transferring: return "Syncing"
        case .verifying: return "Verifying"
        case .finished: return "Up to Date"
        case .paused: return "Paused"
        case .failed: return "Needs Attention"
        }
    }
}

struct LWDownloadItem: Identifiable, Equatable {
    let id: String
    let title: String
    let artist: String
    let state: LCWTransferState
    let byteSize: Int64
}

/// The watch's synchronization source of truth. It only marks an asset
/// complete after the verifier accepted it and the durable write succeeded.
@MainActor
final class LWSyncController: ObservableObject {
    static let shared = LWSyncController()

    @Published private(set) var phase: LWSyncPhase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var completedCount: Int = 0
    @Published private(set) var pendingCount: Int = 0
    @Published private(set) var failedCount: Int = 0
    @Published private(set) var transferredBytes: Int64 = 0
    @Published private(set) var expectedBytes: Int64 = 0
    @Published private(set) var currentItemTitle: String?
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var pendingDownloads: [LWDownloadItem] = []
    @Published private(set) var lastError: String?

    private let logger = Logger(subsystem: "com.opentune.ios.watch", category: "sync")
    private let store = LWSyncJobStore.shared
    private let engine = LWMusicSyncEngine()
    private let queue = LWTransferQueue()
    private var sender: (@Sendable (LCWEnvelope) async -> Void)?
    private var accountScope: String?
    private var desiredManifest: LCWSyncManifest?
    private var offers: [String: LWTransferOffer] = [:]
    private var titles: [String: String] = [:]
    private var artists: [String: String] = [:]
    private var job: LCWSyncJob?
    private var limits = LCWStoragePreferences()

    private init() {}

    // MARK: Wiring

    /// Called by the app shell once WatchConnectivity is active.
    func attach(sender: @escaping @Sendable (LCWEnvelope) async -> Void, storageAccountScope: String?) {
        self.sender = sender
        self.accountScope = storageAccountScope
        store.cleanupStagingFiles(scope: storageAccountScope)
        job = store.loadJob(scope: storageAccountScope)
        if let job {
            pendingCount = job.pendingIDs.count
            completedCount = job.completedIDs.count
            failedCount = job.failedIDs.count
            transferredBytes = job.verifiedBytes
            expectedBytes = job.expectedBytes
            progress = job.progress
            if !job.isFinished { phase = .paused }
        }
        refreshPublishedState()
    }

    /// The app shell can hand over the library snapshot so Downloads can show
    /// real titles instead of identifiers.
    /// Storage limits and download choices chosen during setup on the iPhone.
    func apply(preferences: LCWSyncPreferences) {
        limits = preferences.storage
        refreshPublishedState()
    }

    func noteLibraryTitles(_ entries: [String: String], artists artistNames: [String: String]) {
        titles.merge(entries) { _, new in new }
        artists.merge(artistNames) { _, new in new }
        refreshPublishedState()
    }

    // MARK: Manifest handling

    /// The iPhone's desired content. Only differences are queued.
    func apply(manifest: LCWSyncManifest) {
        guard job == nil || job?.isFinished == true || desiredManifest?.revision != manifest.revision || queue.pendingCount == 0 else {
            // A running job for the same content is not restarted.
            return
        }
        desiredManifest = manifest
        phase = .preparing
        lastError = nil

        let available = engine.availableStorageBytes(scope: accountScope)
        let limit = limits.audioLimitBytes + limits.artworkLimitBytes
        var plan = engine.plan(desired: manifest, availableBytes: available, limitBytes: limit, scope: accountScope)

        if plan.diff.isEmpty && plan.diff.removed.isEmpty {
            finishEmptyPlan(revision: manifest.revision)
            return
        }

        if plan.shortfall > 0 {
            let released = engine.evict(plan.evictionCandidates, scope: accountScope)
            logger.info("Evicted artwork for \(released, privacy: .public) bytes before sync")
            let newAvailable = available + released
            plan = engine.plan(desired: manifest, availableBytes: newAvailable, limitBytes: limit, scope: accountScope)
        }

        _ = engine.applyRemovals(plan.diff.removed, scope: accountScope)

        guard plan.canStart else {
            phase = .failed
            lastError = LWSyncEngineError.storageShortfall(
                needed: plan.shortfall,
                available: LCWStorageMath.usableBytes(available: available)
            ).errorDescription
            sendState()
            return
        }

        // Persist the desired entries, then the ones we still need.
        var entries = store.loadManifest(scope: accountScope)
        for entry in manifest.entries where !entries.contains(where: { $0.id == entry.id }) && entry.eligibility != .notEligible {
            var copy = entry
            copy.state = .pending
            entries.append(copy)
        }
        store.saveManifest(entries, scope: accountScope)

        // Metadata entries carry no files: they count as complete once stored.
        for entry in plan.diff.transferQueue where entry.kind == .metadata || entry.kind == .playlist {
            store.updateEntry(marked(entry, as: .complete), scope: accountScope)
        }

        let fileQueue = plan.diff.transferQueue.filter { $0.kind != .metadata && $0.kind != .playlist }
        queue.reset(with: fileQueue)
        job = engine.makeJob(for: LWSyncPlan(
            desiredRevision: plan.desiredRevision,
            diff: LCWManifestDiff(missing: fileQueue),
            availableBytes: plan.availableBytes,
            limitBytes: plan.limitBytes,
            shortfall: plan.shortfall,
            evictionCandidates: []
        ))
        if let job { store.saveJob(job, scope: accountScope) }

        refreshPublishedState()
        phase = fileQueue.isEmpty ? .finished : .transferring
        lastSyncAt = fileQueue.isEmpty ? Date() : lastSyncAt
        sendState()
    }

    private func finishEmptyPlan(revision: Int64) {
        // Nothing differs: nothing is offered, and no file is touched.
        if let job, job.isFinished {
            phase = .finished
            lastSyncAt = Date()
        } else if job == nil {
            phase = .finished
            lastSyncAt = Date()
        }
        clearFinishedJob()
        refreshPublishedState()
        sendState()
    }

    func noteTransferOffer(entryID: String, byteSize: Int64) {
        var offer = offers[entryID] ?? LWTransferOffer(entryID: entryID, contentID: entryID, byteSize: byteSize)
        offer.byteSize = byteSize
        offers[entryID] = offer
        if let item = queue.item(id: entryID) {
            queue.markVerifying(id: item.id)
            phase = .transferring
            currentItemTitle = displayTitle(for: item.entry)
        }
        refreshPublishedState()
    }

    func noteTransferOffer(_ offer: LWTransferOffer) {
        var copy = offer
        if copy.contentID.isEmpty { copy.contentID = offer.entryID }
        offers[offer.entryID] = copy
        if let item = queue.item(id: offer.entryID) {
            queue.markVerifying(id: item.id)
        }
        phase = .transferring
        refreshPublishedState()
    }

    /// Verifies and stores one received file. Throws when the file is refused;
    /// a refused file is deleted and its entry stays retryable.
    func noteReceivedFile(entryID: String, temporaryURL: URL) async throws {
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        let resolved = queue.item(id: entryID)?.entry
            ?? store.loadManifest(scope: accountScope).first(where: { $0.id == entryID })
        guard var entry = resolved else {
            throw LWTransferVerificationError.missingFile
        }
        if let offer = offers[entryID], offer.byteSize > 0 {
            entry.expectedByteSize = offer.byteSize
        }
        entry.state = .verifying
        store.updateEntry(entry, scope: accountScope)

        do {
            let verified = try LWTransferVerifier.verify(
                temporaryURL: temporaryURL,
                entry: entry,
                knownChecksums: store.knownAudioChecksums(scope: accountScope)
            )
            let finalURL = try store.store(verified: verified, entry: entry, scope: accountScope)

            entry.state = .complete
            entry.checksum = verified.checksum
            store.updateEntry(entry, scope: accountScope)

            completeJobItem(entry, bytes: verified.byteSize)
            queue.markComplete(id: entryID)
            offers.removeValue(forKey: entryID)
            currentItemTitle = nil
            lastError = nil
            await sendVerification(entry: entry, checksum: verified.checksum, byteSize: verified.byteSize, fileName: finalURL.lastPathComponent)
            settlePhase()
            refreshPublishedState()
            sendState()
        } catch {
            entry.state = .failed
            store.updateEntry(entry, scope: accountScope)
            noteFailure(entryID: entryID, reason: error.localizedDescription)
            throw error
        }
    }

    func noteFailure(entryID: String, reason: String) {
        let retryable = queue.markFailed(id: entryID, reason: reason)
        job?.markFailed(entryID)
        if let job { store.saveJob(job, scope: accountScope) }
        lastError = reason
        phase = retryable ? .transferring : .failed
        currentItemTitle = nil
        let entry = queue.item(id: entryID)?.entry
        Task { [weak self] in
            await self?.sendResult(entry: entry, entryID: entryID, succeeded: false, reason: reason)
        }
        refreshPublishedState()
    }

    // MARK: Control

    func requestSync() {
        phase = .preparing
        lastError = nil
        let installID = LWInstallationIdentity.currentID()
        let envelope = LCWEnvelope(
            type: .syncRequest,
            originInstallationID: installID,
            accountScope: accountScope,
            requiresAcknowledgement: true
        )
        Task { [weak self] in
            await self?.send(envelope)
        }
        refreshPublishedState()
    }

    func retryFailed() {
        queue.resetFailed()
        job?.failedIDs.removeAll { id in !queue.items.contains { $0.entry.contentID == id || $0.id == id } }
        for item in queue.items where item.state == .pending {
            if !(job?.pendingIDs.contains(item.entry.contentID) ?? false) {
                job?.pendingIDs.append(item.entry.contentID)
            }
            job?.failedIDs.removeAll { $0 == item.entry.contentID }
        }
        if let job { store.saveJob(job, scope: accountScope) }
        phase = queue.items.isEmpty ? .idle : .transferring
        lastError = nil
        refreshPublishedState()
        sendState()
    }

    func cancelPending() {
        queue.reset(with: [])
        job?.pendingIDs = []
        if let job { store.saveJob(job, scope: accountScope) }
        phase = .idle
        refreshPublishedState()
        sendState()
    }

    func pause() {
        queue.pause()
        phase = .paused
    }

    func resume() {
        queue.resume()
        if queue.pendingCount > 0 {
            phase = .transferring
            sendState()
        } else {
            phase = .idle
        }
        refreshPublishedState()
    }

    /// Removes one downloaded asset (or every asset of a song when the id is a
    /// track id). Never touches the Listenify library itself.
    func removeDownload(id: String) {
        let entries = store.loadManifest(scope: accountScope).filter { $0.id == id || $0.trackID == id || $0.contentID == id }
        for entry in entries {
            store.removeFile(for: entry, scope: accountScope)
            store.removeEntry(id: entry.id, scope: accountScope)
            queue.reset(with: queue.items.filter { $0.id != entry.id }.map(\.entry))
            job?.completedIDs.removeAll { $0 == entry.contentID }
        }
        if let job { store.saveJob(job, scope: accountScope) }
        refreshPublishedState()
        sendState()
    }

    func storageReport() -> LCWStorageReport {
        return LCWStorageReport(
            availableBytes: engine.availableStorageBytes(scope: accountScope),
            audioBytes: store.bytesUsed(kind: .audio, scope: accountScope),
            artworkBytes: store.bytesUsed(kind: .artwork, scope: accountScope),
            metadataBytes: store.metadataBytes(scope: accountScope),
            limitBytes: limits.audioLimitBytes + limits.artworkLimitBytes
        )
    }

    /// Re-checks every stored file. Corrupted files are deleted and marked
    /// failed so the next sync sends them again.
    func verifyAll() async -> (verified: Int, failed: Int) {
        var verified = 0
        var failed = 0
        for var entry in store.loadManifest(scope: accountScope) where entry.state == .complete {
            guard entry.kind == .audio || entry.kind == .artwork || entry.kind == .lyrics else { continue }
            guard let url = store.fileURL(for: entry, scope: accountScope),
                  let size = LWTransferVerifier.fileSize(at: url), size > 0 else {
                entry.state = .failed
                store.updateEntry(entry, scope: accountScope)
                failed += 1
                continue
            }
            if let expected = entry.checksum, !expected.isEmpty {
                let actual = (try? LWTransferVerifier.sha256(of: url)) ?? ""
                guard LCWSecurity.secureEquals(expected.lowercased(), actual) else {
                    store.removeFile(for: entry, scope: accountScope)
                    entry.state = .failed
                    store.updateEntry(entry, scope: accountScope)
                    failed += 1
                    continue
                }
            }
            verified += 1
        }
        lastError = failed > 0 ? "\(failed) file(s) need to be synced again." : nil
        refreshPublishedState()
        await sendStateAsync()
        return (verified, failed)
    }

    // MARK: Internal

    private func marked(_ entry: LCWManifestEntry, as state: LCWTransferState) -> LCWManifestEntry {
        var copy = entry
        copy.state = state
        return copy
    }

    private func displayTitle(for entry: LCWManifestEntry) -> String {
        if let trackID = entry.trackID, let title = titles[trackID], !title.isEmpty {
            return title
        }
        return entry.trackID ?? entry.contentID
    }

    private func completeJobItem(_ entry: LCWManifestEntry, bytes: Int64) {
        guard var job else { return }
        _ = job.markComplete(entry.contentID, bytes: bytes)
        self.job = job
        store.saveJob(job, scope: accountScope)
    }

    private func settlePhase() {
        if queue.pendingCount == 0 {
            if queue.failedCount > 0 {
                phase = .failed
            } else {
                phase = .finished
                lastSyncAt = Date()
                clearFinishedJob()
            }
        } else {
            phase = .transferring
        }
    }

    private func clearFinishedJob() {
        guard let job, job.isFinished else { return }
        store.clearJob(scope: accountScope)
        self.job = nil
    }

    private func refreshPublishedState() {
        completedCount = queue.completedCount + (job?.completedIDs.count ?? 0)
        pendingCount = queue.pendingCount
        failedCount = queue.failedCount
        let bytes = queue.completedBytes + (job?.verifiedBytes ?? 0)
        transferredBytes = bytes
        expectedBytes = max(queue.expectedBytes, job?.expectedBytes ?? 0)
        progress = expectedBytes > 0 ? min(1, max(0, Double(transferredBytes) / Double(expectedBytes))) : (phase == .finished ? 1 : 0)
        pendingDownloads = queue.items.filter { $0.state != .complete }.map { item in
            LWDownloadItem(
                id: item.id,
                title: displayTitle(for: item.entry),
                artist: item.entry.trackID.flatMap { artists[$0] } ?? "",
                state: item.state,
                byteSize: item.entry.expectedByteSize
            )
        }
    }

    private func send(_ envelope: LCWEnvelope) async {
        guard let sender else { return }
        await sender(envelope)
    }

    private func sendState() {
        Task { [weak self] in
            await self?.sendStateAsync()
        }
    }

    private func sendStateAsync() async {
        let report = LWStateReport(
            phase: phase.rawValue,
            manifestRevision: desiredManifest?.revision ?? 0,
            existing: store.loadManifest(scope: accountScope),
            completedCount: completedCount,
            pendingCount: pendingCount,
            failedCount: failedCount,
            verifiedBytes: transferredBytes,
            expectedBytes: expectedBytes,
            availableBytes: engine.availableStorageBytes(scope: accountScope),
            lastError: lastError
        )
        guard let envelope = try? LCWEnvelope(
            type: .syncState,
            originInstallationID: LWInstallationIdentity.currentID(),
            accountScope: accountScope,
            revision: report.manifestRevision,
            body: report
        ) else { return }
        await send(envelope)
    }

    private func sendVerification(entry: LCWManifestEntry, checksum: String, byteSize: Int64, fileName: String) async {
        let report = LWVerificationReport(
            entryID: entry.id,
            contentID: entry.contentID,
            checksum: checksum,
            byteSize: byteSize,
            fileName: fileName,
            verifiedAt: Date()
        )
        guard let envelope = try? LCWEnvelope(
            type: .transferVerification,
            originInstallationID: LWInstallationIdentity.currentID(),
            accountScope: accountScope,
            body: report
        ) else { return }
        await send(envelope)
    }

    private func sendResult(entry: LCWManifestEntry?, entryID: String, succeeded: Bool, reason: String?) async {
        let report = LWTransferResultReport(
            entryID: entryID,
            contentID: entry?.contentID ?? entryID,
            succeeded: succeeded,
            reason: reason,
            reportedAt: Date()
        )
        guard let envelope = try? LCWEnvelope(
            type: .transferResult,
            originInstallationID: LWInstallationIdentity.currentID(),
            accountScope: accountScope,
            body: report
        ) else { return }
        await send(envelope)
    }
}

/// Stable per-install identity, kept in UserDefaults because it is not secret.
enum LWInstallationIdentity {
    private static let lock = NSLock()

    static func currentID() -> String {
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: LCWIdentity.installationIDDefaultsKey), !existing.isEmpty {
            return existing
        }
        let created = LCWSecurity.randomHex(byteCount: 16)
        defaults.set(created, forKey: LCWIdentity.installationIDDefaultsKey)
        return created
    }
}
