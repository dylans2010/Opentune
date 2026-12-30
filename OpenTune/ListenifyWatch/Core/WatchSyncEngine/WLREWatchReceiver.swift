import Foundation
import os

/// watchOS-side receiver for Automatic Download Library.
///
/// The iPhone and the watch are independent nodes. This receiver validates
/// every envelope as untrusted input, stages incoming files synchronously in
/// the WatchConnectivity delegate callback, verifies and installs assets
/// atomically, maintains its own SQLite library and verified inventory, and
/// sends independent receipts. It never requires the iPhone to browse or play
/// the downloaded library.
@MainActor
final class WLREWatchReceiver {
    static let shared = WLREWatchReceiver()

    enum Keys {
        static let committedRevision = "wlreWatch.committedRevision"
        static let committedManifestID = "wlreWatch.committedManifestID"
        static let sessionID = "wlreWatch.sessionID"
        static let lastPageRequestAt = "wlreWatch.lastPageRequestAt"
        static let lastRootRequestAt = "wlreWatch.lastRootRequestAt"
        static let lastCompletionReceipt = "wlreWatch.lastCompletionReceipt"
    }

    /// Called on the main actor after the offline index or committed library
    /// changed so the UI layer can refresh its playable projection.
    var onLibraryChanged: (() -> Void)?

    weak var app: LWAppCoordinator?
    private(set) var isConfigured = false
    private(set) var accountScope: String?
    private(set) var companionDeviceID: String?
    private(set) var ownDeviceID: String = WSEWatchIdentity.installationID()
    private(set) var committedRevision: Int64 = 0
    private(set) var committedManifestID: UUID?
    private(set) var lastError: String?
    private(set) var installedAssetCount = 0
    private(set) var lastPlaybackLeaseDescription: String?

    private(set) var store: WLREPersistentStore?
    private(set) var layout: WLREFilesystemLayout?
    let offlineIndex = WLREOfflineAvailabilityIndex()
    let leases = WLREPlaybackAssetLeaseManager()

    private let logger = Logger(subsystem: "com.opentune.ios.watch", category: "watch.library.replication")
    var verificationRunning = false
    private var manifestWorkRunning = false
    private var pendingVolatileWork = 0
    private var didRecoverForCurrentIdentity = false
    private var inventoryDebounce: Task<Void, Never>?
    private var completionDebounce: Task<Void, Never>?

    private init() {}

    /// True while incoming content is being verified, installed or committed.
    /// The background task coordinator waits for this before completing a
    /// WatchConnectivity refresh task.
    var isBusy: Bool {
        verificationRunning || manifestWorkRunning || pendingVolatileWork > 0
    }

    // MARK: - Configuration

    /// Called once by `LWAppCoordinator.start()` after the session and engine
    /// exist. Does not start a WCSession or replace the delegate.
    func start(app: LWAppCoordinator) {
        self.app = app
        configureHandlersIfNeeded()
        if refreshIdentity() {
            recoverOnLaunchIfNeeded()
        }
    }

    /// Wires the receiver into the one watch WCSession delegate. Idempotent.
    private func configureHandlersIfNeeded() {
        let session = WSEWatchSessionManager.shared
        session.onWLREEnvelope = { envelope, done in
            Task { @MainActor in
                await WLREWatchReceiver.shared.handleIncomingEnvelope(envelope)
                done()
            }
        }
        session.onWLREFile = { url, journal, done in
            Task { @MainActor in
                WLREWatchReceiver.shared.handleStagedIncomingFile(url: url, journal: journal)
                done()
            }
        }
    }

    /// Resolves the authorized account scope and paired iPhone from the
    /// persisted pairing. Returns false when no pairing is authorized.
    @discardableResult
    func refreshIdentity() -> Bool {
        guard let engine = app?.engine, engine.isPaired, let peer = engine.peerDeviceID, !peer.isEmpty else {
            return false
        }
        let scope = engine.accountScope
        guard !scope.isEmpty else { return false }
        if !isConfigured || scope != accountScope || peer != companionDeviceID || store == nil {
            configureStore(scope: scope, companion: peer)
        }
        return isConfigured
    }

    private func configureStore(scope: String, companion: String) {
        accountScope = scope
        companionDeviceID = companion
        ownDeviceID = WSEWatchIdentity.installationID()
        let layout = WLREFilesystemLayout.defaultLayout(accountID: scope)
        do {
            try layout.prepare()
            let store = try WLREPersistentStore(url: layout.databaseURL, createDirectories: true)
            self.layout = layout
            self.store = store
            WLREIncomingStager.shared.configure(stagingDirectory: layout.staging)
            committedRevision = store.intValue(forKey: Keys.committedRevision) ?? 0
            committedManifestID = store.value(forKey: Keys.committedManifestID).flatMap(UUID.init(uuidString:))
            if store.value(forKey: Keys.sessionID) == nil {
                store.setValue(UUID().uuidString, forKey: Keys.sessionID)
            }
            isConfigured = true
            didRecoverForCurrentIdentity = false
            lastError = nil
            rebuildOfflineIndex()
            logger.info("WLRE watch receiver configured")
        } catch {
            isConfigured = false
            lastError = "The watch library database could not be opened."
            logger.error("WLRE watch store failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Called when the iPhone connection becomes active or reachable so the
    /// receiver can flush pending receipts and reconcile after being offline.
    func connectionChanged() {
        guard refreshIdentity() else { return }
        recoverOnLaunchIfNeeded()
        Task { @MainActor in
            await self.sendPendingState(includeStorage: true, includeInventory: true, includeCompletion: true)
        }
    }

    private func recoverOnLaunchIfNeeded() {
        guard !didRecoverForCurrentIdentity else { return }
        didRecoverForCurrentIdentity = true
        Task { @MainActor in
            await self.recoverOnLaunch(now: Date())
        }
    }

    // MARK: - Offline availability queries

    /// Local file for a track when a verified asset is installed. Used by the
    /// watch playback resolver before any streaming path.
    func verifiedLocalFileURL(forTrack trackID: String) -> URL? {
        guard refreshIdentity() else { return nil }
        guard let url = offlineIndex.fileURL(forTrack: trackID) else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func hasVerifiedLocalAsset(forTrack trackID: String) -> Bool {
        verifiedLocalFileURL(forTrack: trackID) != nil
    }

    /// Keeps an in-memory lease on the asset that is playing so pruning,
    /// removal and replacement never delete a file under the player.
    func updatePlaybackLease(trackID: String?) {
        leases.releaseAll(owner: "watch-player")
        guard let trackID, let asset = offlineIndex.asset(forTrack: trackID) else {
            lastPlaybackLeaseDescription = nil
            return
        }
        leases.acquire(assetID: asset.assetID, owner: "watch-player")
        lastPlaybackLeaseDescription = "Offline playback is using this downloaded song."
    }

    // MARK: - Incoming envelopes

    func handleIncomingEnvelope(_ envelope: WLRETransportEnvelope) async {
        guard refreshIdentity(), store != nil else { return }
        let now = Date()
        let context = WLREValidationContext(now: now, localDeviceID: ownDeviceID, accountID: accountScope)
        do {
            try envelope.validate(context)
        } catch {
            let (category, code) = WLREFailureClassifier.classify(error)
            recordRecovery(kind: "invalidEnvelope", detail: code, outcome: "rejected_\(category.rawValue)", now: now)
            return
        }
        guard let kind = envelope.kind else { return }
        switch kind {
        case .libraryManifest:
            await handleManifestRoot(envelope, now: now)
        case .libraryManifestPage:
            if let payload = envelope.payload {
                await handleManifestPageData(payload, manifestID: envelope.manifestID, expectedDigest: envelope.sha256, pageIndexHint: envelope.pageIndex, now: now)
            } else {
                recordRecovery(kind: "manifestPageWithoutPayload", detail: "inline payload missing", outcome: "requestAgain", now: now)
                await requestManifestPages(manifestID: envelope.manifestID, pageIndices: envelope.pageIndex.map { [$0] } ?? [], now: now, markRequest: true)
            }
        case .libraryAudioAsset:
            // Audio must arrive as a file that was staged synchronously. A
            // payload-only audio envelope is never trusted as downloaded audio.
            recordRecovery(kind: "audioEnvelopeWithoutFile", detail: envelope.assetID ?? "unknown", outcome: "rejected", now: now)
        case .libraryControl:
            await handleControl(envelope, now: now)
        case .libraryInventoryRequest:
            await handleInventoryRequest(envelope, now: now)
        default:
            // Watch -> iPhone kinds are not valid inbound on the watch.
            break
        }
    }

    // MARK: - Manifest reception and commit

    private func handleManifestRoot(_ envelope: WLRETransportEnvelope, now: Date) async {
        guard let payload = envelope.payload, let store else { return }
        guard let root = try? WLRECodec.decode(WLREManifestRoot.self, from: payload) else {
            recordRecovery(kind: "malformedManifestRoot", detail: "decode", outcome: "ignored", now: now)
            return
        }
        guard envelope.manifestID == nil || envelope.manifestID == root.manifestID else {
            recordRecovery(kind: "manifestRootIDMismatch", detail: "envelope", outcome: "ignored", now: now)
            return
        }
        do {
            try WLREManifestAssembler.validate(root: root, expectedAccountID: accountScope, expectedDeviceID: ownDeviceID)
        } catch {
            let (_, code) = WLREFailureClassifier.classify(error)
            recordRecovery(kind: "invalidManifestRoot", detail: code, outcome: "ignored", now: now)
            return
        }
        if let committedManifestID, root.libraryRevision <= committedRevision {
            // Duplicate or stale revision: never regress the committed library.
            if root.manifestID == committedManifestID {
                await sendCommitReport(now: now)
            }
            return
        }
        if store.fetchManifestRoot(manifestID: root.manifestID) == nil {
            do {
                try store.saveManifestRoot(root)
                store.appendEvent(category: "manifest", name: WLREEventName.manifestRootCreated, correlationID: root.manifestID.uuidString, text: "received")
            } catch {
                recordRecovery(kind: "manifestRootPersistFailed", detail: "sqlite", outcome: "retryLater", now: now)
                return
            }
        }
        await tryCommitManifestIfReady(now: now)
    }

    func handleManifestPageData(
        _ data: Data,
        manifestID: UUID?,
        expectedDigest: String?,
        pageIndexHint: Int?,
        now: Date
    ) async {
        guard let store else { return }
        let page: WLREManifestPage
        do {
            page = try WLREManifestAssembler.decodeAndValidatePage(
                data: data,
                expectedManifestID: manifestID,
                expectedRevision: nil,
                expectedDigest: expectedDigest
            )
        } catch {
            let (category, code) = WLREFailureClassifier.classify(error)
            recordRecovery(kind: "invalidManifestPage", detail: "\(code)_page=\(pageIndexHint.map(String.init) ?? "?")", outcome: "requestAgain_\(category.rawValue)", now: now)
            await requestManifestPages(manifestID: manifestID, pageIndices: pageIndexHint.map { [$0] } ?? [], now: now, markRequest: true)
            return
        }
        if let root = store.fetchManifestRoot(manifestID: page.manifestID) {
            do {
                try WLREManifestAssembler.validate(page: page, against: root)
            } catch {
                recordRecovery(kind: "manifestPageConflictsWithRoot", detail: "page=\(page.pageIndex)", outcome: "requestAgain", now: now)
                await requestManifestPages(manifestID: page.manifestID, pageIndices: [page.pageIndex], now: now, markRequest: true)
                return
            }
        }

        let alreadyHave = store.fetchManifestPagePayload(manifestID: page.manifestID, pageIndex: page.pageIndex) != nil
        if alreadyHave {
            // Duplicate page delivery is harmless.
            await tryCommitManifestIfReady(now: now)
            return
        }

        // The page payload is stored with a per-page crash journal: a crash
        // between writing the file and the DB row is reconciled on launch.
        let pageJournal = layout?.journals.appendingPathComponent("page-\(page.manifestID.uuidString)-\(page.pageIndex).json")
        if let pageJournal {
            let dir = pageJournal.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: pageJournal, options: .atomic)
        }
        do {
            try store.saveManifestPage(page, payload: data)
            try? store.recordManifestPageReceipt(manifestID: page.manifestID, pageIndex: page.pageIndex, deviceID: ownDeviceID, stage: "verified", digest: page.digest)
        } catch {
            recordRecovery(kind: "manifestPagePersistFailed", detail: "page=\(page.pageIndex)", outcome: "retryLater", now: now)
            return
        }
        if let pageJournal {
            try? FileManager.default.removeItem(at: pageJournal)
        }
        store.appendEvent(category: "manifest", name: WLREEventName.manifestPageReceived, correlationID: page.manifestID.uuidString, number: Double(page.pageIndex))
        store.appendEvent(category: "manifest", name: WLREEventName.manifestPageVerified, correlationID: page.manifestID.uuidString, number: Double(page.pageIndex))
        await tryCommitManifestIfReady(now: now)
    }

    private func tryCommitManifestIfReady(now: Date) async {
        guard refreshIdentity(), let store else { return }
        guard !manifestWorkRunning else { return }
        guard let root = store.latestManifestRoot(accountID: accountScope ?? "", deviceID: ownDeviceID) else { return }
        if let committedManifestID, root.manifestID == committedManifestID, store.manifestCompletedAt(manifestID: root.manifestID) != nil {
            return
        }
        if committedManifestID != nil, root.libraryRevision <= committedRevision {
            // Never replace a newer committed library with an older revision.
            return
        }
        let received = Set(store.manifestPageIndices(manifestID: root.manifestID))
        let missing = root.pageIndex.map(\.pageIndex).filter { !received.contains($0) }
        if !missing.isEmpty {
            let last = store.value(forKey: Keys.lastPageRequestAt).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
            if last == nil || now.timeIntervalSince(last!) > 30 {
                await requestManifestPages(manifestID: root.manifestID, pageIndices: missing, now: now, markRequest: true)
            }
            return
        }

        manifestWorkRunning = true
        pendingVolatileWork += 1
        defer {
            manifestWorkRunning = false
            pendingVolatileWork = max(0, pendingVolatileWork - 1)
            notifyBackgroundCoordinator()
        }

        let scope = accountScope ?? ""
        let deviceID = ownDeviceID
        do {
            let payloads: [Data] = root.pageIndex.compactMap { store.fetchManifestPagePayload(manifestID: root.manifestID, pageIndex: $0.pageIndex) }
            guard payloads.count == root.pageIndex.count else { return }
            let output: WLREWatchCommitOutput = try await Task.detached(priority: .utility) {
                var entities: [WLRELibraryEntityRecord] = []
                for data in payloads {
                    let page = try WLREManifestAssembler.decodeAndValidatePage(data: data, expectedManifestID: root.manifestID, expectedRevision: root.libraryRevision, expectedDigest: nil)
                    try WLREManifestAssembler.validate(page: page, against: root)
                    entities.append(contentsOf: page.records)
                }
                let desired = WLREManifestAssembler.desiredAssets(from: entities)
                let eligibleBytes = WLREStorageMath.summingClamped(desired.filter { $0.eligibility.isEligible }.map { $0.expectedByteCount ?? 0 })
                return WLREWatchCommitOutput(entities: entities, desired: desired, eligibleBytes: eligibleBytes)
            }.value

            guard output.entities.count == root.expectedEntityCount else {
                recordRecovery(
                    kind: "manifestEntityCountMismatch",
                    detail: "expected=\(root.expectedEntityCount)_actual=\(output.entities.count)",
                    outcome: "rejectRevision",
                    now: now
                )
                return
            }
            // The manifest records are committed together: library entities,
            // desired assets and the commit marker. A crash between these
            // statements is re-run idempotently from the persisted pages.
            try store.replaceLibraryEntities(accountID: scope, deviceID: deviceID, revision: root.libraryRevision, entities: output.entities, manifestID: root.manifestID, eligibleBytes: output.eligibleBytes, now: now)
            try store.replaceDesiredAssets(accountID: scope, deviceID: deviceID, revision: root.libraryRevision, assets: output.desired, now: now)
            try store.markManifestCompleted(manifestID: root.manifestID, at: now)
            store.setValue(String(root.libraryRevision), forKey: Keys.committedRevision)
            store.setValue(root.manifestID.uuidString, forKey: Keys.committedManifestID)
            committedRevision = root.libraryRevision
            committedManifestID = root.manifestID
            store.appendEvent(category: "manifest", name: WLREEventName.manifestCommitted, correlationID: root.manifestID.uuidString, number: Double(output.entities.count))
            await finalizeCommit(root: root, now: now)
        } catch {
            if error is WLREManifestValidationError || error is WLREProtocolError {
                recordRecovery(kind: "manifestValidationFailed", detail: "pages", outcome: "retryLater", now: now)
            } else {
                recordRecovery(kind: "manifestCommitFailed", detail: "database", outcome: "retryLater", now: now)
            }
        }
    }

    private func finalizeCommit(root: WLREManifestRoot, now: Date) async {
        await pruneUnreferencedAssets(now: now)
        rebuildOfflineIndex()
        onLibraryChanged?()
        await sendCommitReport(now: now)
        await sendInventory(now: now, pageIndices: nil)
        await sendStorageReport(now: now)
        await sendCompletionReceiptIfReady(now: now)
    }

    func requestManifestPages(manifestID: UUID?, pageIndices: [Int], now: Date, markRequest: Bool) async {
        guard let manifestID, !pageIndices.isEmpty else { return }
        if markRequest, let store {
            store.setValue(String(now.timeIntervalSince1970), forKey: Keys.lastPageRequestAt)
        }
        guard let payload = try? WLRECodec.encode(WLREPageRequestBody(manifestID: manifestID, pageIndices: pageIndices)) else { return }
        sendEnvelope(kind: .libraryManifestPageRequest, payload: payload, manifestID: manifestID)
        store?.appendEvent(category: "manifest", name: WLREEventName.recoveryInconsistencyDetected, correlationID: manifestID.uuidString, number: Double(pageIndices.count), text: "requestedMissingPages")
    }

    // MARK: - Inventory, storage, commit report, completion

    func currentInventoryEntries() -> [WLREInventoryEntry] {
        guard let store, let scope = accountScope else { return [] }
        return store.assetStorageRecords(accountID: scope, deviceID: ownDeviceID)
            .filter { $0.verifiedAt != nil }
            .map { WLREInventoryEntry(assetID: $0.assetID, assetVersion: $0.assetVersion, sha256: $0.sha256, byteCount: $0.byteCount) }
            .sorted { lhs, rhs in
                lhs.assetID == rhs.assetID ? lhs.assetVersion < rhs.assetVersion : lhs.assetID < rhs.assetID
            }
    }

    func sendInventory(now: Date = Date(), pageIndices: [Int]?) async {
        guard refreshIdentity(), let scope = accountScope, let store else { return }
        let entries = currentInventoryEntries()
        let digest = WLREReconciliationEngine.inventoryDigest(entries)
        let digestPayload = WLREInventoryDigest(
            accountID: scope,
            deviceID: ownDeviceID,
            manifestID: committedManifestID,
            libraryRevision: committedRevision,
            entryCount: entries.count,
            digest: digest,
            generatedAt: now
        )
        let chunk = max(1, WLREConstants.inventoryPageRecords)
        let pageCount = entries.isEmpty ? 0 : (entries.count + chunk - 1) / chunk
        let requested = pageIndices ?? Array(0..<pageCount)
        for index in requested where index >= 0 && index < pageCount {
            let start = index * chunk
            let end = min(entries.count, start + chunk)
            let slice = Array(entries[start..<end])
            let page = WLREInventoryPage(
                accountID: scope,
                deviceID: ownDeviceID,
                pageIndex: index,
                pageCount: pageCount,
                entries: slice,
                digest: WLREReconciliationEngine.inventoryDigest(slice)
            )
            if let payload = try? WLRECodec.encode(page) {
                sendEnvelope(kind: .libraryInventoryPage, payload: payload, manifestID: committedManifestID, pageIndex: index)
            }
        }
        if let payload = try? WLRECodec.encode(digestPayload) {
            sendEnvelope(kind: .libraryInventoryDigest, payload: payload, manifestID: committedManifestID)
        }
        store.appendEvent(category: "inventory", name: WLREEventName.inventoryReported, number: Double(entries.count), text: "sent")
    }

    private func handleInventoryRequest(_ envelope: WLRETransportEnvelope, now: Date) async {
        guard let payload = envelope.payload, let request = try? WLRECodec.decode(WLREInventoryRequest.self, from: payload) else { return }
        await sendInventory(now: now, pageIndices: request.pageIndices)
    }

    private func sendCommitReport(now: Date) async {
        guard let store, let manifestID = committedManifestID,
              let root = store.fetchManifestRoot(manifestID: manifestID) else { return }
        let entries = currentInventoryEntries()
        let report = WLREWatchCommitReport(
            manifestID: manifestID,
            libraryRevision: root.libraryRevision,
            committedAt: now,
            entityCount: root.expectedEntityCount,
            desiredAssetCount: root.expectedUniqueAssetCount,
            inventoryDigest: WLREReconciliationEngine.inventoryDigest(entries),
            inventoryEntryCount: entries.count,
            status: "committed",
            storage: makeStorageReport()
        )
        guard let payload = try? WLRECodec.encode(report) else { return }
        sendEnvelope(kind: .libraryReconciliation, payload: payload, manifestID: manifestID)
    }

    func sendStorageReport(now: Date = Date()) async {
        guard refreshIdentity() else { return }
        let report = makeStorageReport()
        guard let payload = try? WLRECodec.encode(report) else { return }
        sendEnvelope(kind: .libraryStorageReport, payload: payload, manifestID: committedManifestID)
    }

    /// Sends the final completion receipt only when every unique eligible
    /// asset of the committed revision is installed and verified. Empty
    /// libraries produce a completion receipt for the committed empty revision.
    func sendCompletionReceiptIfReady(now: Date = Date()) async {
        guard refreshIdentity(), let store, let manifestID = committedManifestID, let scope = accountScope else { return }
        let desired = store.desiredAssets(accountID: scope, deviceID: ownDeviceID, revision: committedRevision)
        let eligible = desired.filter { $0.eligibility.isEligible }
        var uniqueEligible: [String: WLREDesiredAsset] = [:]
        for asset in eligible {
            let key = "\(asset.assetID)|\(asset.assetVersion)"
            if uniqueEligible[key] == nil { uniqueEligible[key] = asset }
        }
        let entries = currentInventoryEntries()
        let byAsset = Dictionary(grouping: entries, by: \.assetID)
        var verifiedCount = 0
        for (_, asset) in uniqueEligible {
            let matched = (byAsset[asset.assetID] ?? []).contains { entry in
                guard entry.assetVersion == asset.assetVersion else { return false }
                if let expectedSHA = asset.expectedSHA256, !expectedSHA.isEmpty, expectedSHA != entry.sha256 { return false }
                if let expectedBytes = asset.expectedByteCount, expectedBytes > 0, expectedBytes != entry.byteCount { return false }
                return WLREDigest.isValidSHA256Hex(entry.sha256)
            }
            if matched { verifiedCount += 1 }
        }
        guard verifiedCount == uniqueEligible.count else { return }
        let restricted = desired.contains { $0.eligibility.isPermanentlyUnavailable }
        let status: WLRECompletionStatus = restricted ? .completeWithUnavailable : .complete
        let receipt = WLREWatchCompletionReceipt(
            manifestID: manifestID,
            libraryRevision: committedRevision,
            inventoryDigest: WLREReconciliationEngine.inventoryDigest(entries),
            eligibleCount: uniqueEligible.count,
            verifiedCount: verifiedCount,
            committedAt: now,
            status: status
        )
        guard let payload = try? WLRECodec.encode(receipt) else { return }
        if let text = try? WLRECodec.encodeString(receipt) {
            if store.value(forKey: Keys.lastCompletionReceipt) == text { return }
            store.setValue(text, forKey: Keys.lastCompletionReceipt)
        }
        sendEnvelope(kind: .libraryCompletion, payload: payload, manifestID: manifestID)
        store.appendEvent(category: "completion", name: WLREEventName.libraryCompletionConfirmed, correlationID: manifestID.uuidString, number: Double(verifiedCount), text: "watchConfirmed:\(status.rawValue)")
    }

    private func sendPendingState(includeStorage: Bool, includeInventory: Bool, includeCompletion: Bool) async {
        guard refreshIdentity(), let store else { return }
        if let manifestID = committedManifestID, let root = store.fetchManifestRoot(manifestID: manifestID) {
            let entries = currentInventoryEntries()
            let report = WLREWatchCommitReport(
                manifestID: manifestID,
                libraryRevision: root.libraryRevision,
                committedAt: Date(),
                entityCount: root.expectedEntityCount,
                desiredAssetCount: root.expectedUniqueAssetCount,
                inventoryDigest: WLREReconciliationEngine.inventoryDigest(entries),
                inventoryEntryCount: entries.count,
                status: "committed",
                storage: includeStorage ? makeStorageReport() : nil
            )
            if let payload = try? WLRECodec.encode(report) {
                sendEnvelope(kind: .libraryReconciliation, payload: payload, manifestID: manifestID)
            }
        }
        if includeInventory { await sendInventory(now: Date(), pageIndices: nil) }
        if includeStorage && committedManifestID == nil { await sendStorageReport(now: Date()) }
        if includeCompletion { await sendCompletionReceiptIfReady(now: Date()) }
    }

    /// Coalesces inventory digests during a burst of installs so the iPhone
    /// learns about verified assets without one message per file.
    func scheduleInventoryDigest() {
        inventoryDebounce?.cancel()
        inventoryDebounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await self?.sendInventory(now: Date(), pageIndices: nil)
            await self?.sendCompletionReceiptIfReady(now: Date())
        }
    }

    func scheduleCompletionCheck() {
        completionDebounce?.cancel()
        completionDebounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            await self?.sendCompletionReceiptIfReady(now: Date())
        }
    }

    // MARK: - Storage report

    func makeStorageReport() -> WLREStorageReport {
        guard let layout else {
            return WLREStorageReport(state: .unknown)
        }
        let available = Self.probeAvailableBytes(layout: layout)
        let total = Self.probeTotalBytes(layout: layout)
        let databaseBytes = WLREFilesystemLayout.directoryBytes(layout.database)
        return WLREStorageReport(
            state: available.map { .known(availableBytes: $0) } ?? .unknown,
            totalBytes: total,
            permanentAudioBytes: WLREFilesystemLayout.directoryBytes(layout.audio),
            artworkBytes: WLREFilesystemLayout.directoryBytes(layout.artwork),
            lyricsBytes: WLREFilesystemLayout.directoryBytes(layout.lyrics),
            databaseBytes: databaseBytes,
            stagingBytes: WLREFilesystemLayout.directoryBytes(layout.staging),
            reservedBytes: 0,
            safetyReserveBytes: WLREConstants.safetyReserveBytes,
            measuredAt: Date()
        )
    }

    /// Public Foundation capacity query. Returns nil when the system cannot
    /// provide a positive reading — unknown capacity is never zero bytes.
    static func probeAvailableBytes(layout: WLREFilesystemLayout) -> Int64? {
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: layout.accountRoot.path),
           let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value, free > 0 {
            return free
        }
        if let values = try? layout.accountRoot.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let capacity = values.volumeAvailableCapacity, capacity > 0 {
            return Int64(capacity)
        }
        return nil
    }

    static func probeTotalBytes(layout: WLREFilesystemLayout) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: layout.accountRoot.path),
              let total = (attributes[.systemSize] as? NSNumber)?.int64Value, total > 0 else {
            return nil
        }
        return total
    }

    // MARK: - Controls

    private func handleControl(_ envelope: WLRETransportEnvelope, now: Date) async {
        guard let payload = envelope.payload, let control = try? WLRECodec.decode(WLREControlMessage.self, from: payload) else { return }
        switch control.action {
        case .removeDownloadedMusic:
            let result = removeAllDownloadedAssets(now: now)
            rebuildOfflineIndex()
            onLibraryChanged?()
            let report = WLREWatchControlReport(
                action: .removeDownloadedMusic,
                completedAt: Date(),
                removedAssetCount: result.removed,
                remainingInstalledAssetCount: result.remaining,
                deferredByPlaybackLease: result.deferred,
                inventoryDigest: WLREReconciliationEngine.inventoryDigest(currentInventoryEntries())
            )
            if let reportPayload = try? WLRECodec.encode(report) {
                sendEnvelope(kind: .libraryControl, payload: reportPayload, manifestID: committedManifestID)
            }
            store?.appendEvent(category: "storage", name: WLREEventName.controlApplied, number: Double(result.removed), text: "removeDownloadedMusic")
            await sendInventory(now: Date(), pageIndices: nil)
        case .reportStorage:
            await sendStorageReport(now: now)
        case .refreshInventory:
            await sendInventory(now: now, pageIndices: nil)
        case .verifyDownloadedLibrary:
            await verifyInstalledAssets(now: now)
            rebuildOfflineIndex()
            onLibraryChanged?()
            let report = WLREWatchControlReport(
                action: .verifyDownloadedLibrary,
                completedAt: Date(),
                removedAssetCount: 0,
                remainingInstalledAssetCount: installedAssetCount,
                deferredByPlaybackLease: 0,
                inventoryDigest: WLREReconciliationEngine.inventoryDigest(currentInventoryEntries())
            )
            if let reportPayload = try? WLRECodec.encode(report) {
                sendEnvelope(kind: .libraryControl, payload: reportPayload, manifestID: committedManifestID)
            }
            await sendInventory(now: Date(), pageIndices: nil)
            await sendCompletionReceiptIfReady(now: Date())
        case .pruneUnreferencedAssets:
            await pruneUnreferencedAssets(now: now)
            rebuildOfflineIndex()
            onLibraryChanged?()
            await sendInventory(now: now, pageIndices: nil)
        case .pauseDownloads, .resumeDownloads:
            // The watch does not schedule new transfers; receipts and safe
            // installation of already delivered files continue.
            break
        }
    }

    // MARK: - Outgoing envelopes

    @discardableResult
    func sendEnvelope(
        kind: WLREMessageKind,
        payload: Data?,
        manifestID: UUID? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        operationID: UUID? = nil,
        pageIndex: Int? = nil
    ) -> Bool {
        guard let scope = accountScope, let companion = companionDeviceID, let store else { return false }
        let sessionID = store.value(forKey: Keys.sessionID).flatMap(UUID.init(uuidString:)) ?? UUID()
        if store.value(forKey: Keys.sessionID) == nil {
            store.setValue(sessionID.uuidString, forKey: Keys.sessionID)
        }
        let envelope = WLRETransportEnvelope(
            operationID: operationID ?? UUID(),
            replicationSessionID: sessionID,
            accountID: scope,
            targetDeviceID: companion,
            manifestID: manifestID,
            assetID: assetID,
            assetVersion: assetVersion,
            payloadKind: kind,
            createdAt: Date(),
            pageIndex: pageIndex,
            payload: payload
        )
        let queued = WSEWatchSessionManager.shared.sendWLREUserInfo(envelope)
        if queued {
            store.appendEvent(category: "transport", name: WLREEventName.watchReceiptSubmitted, operationID: envelope.operationID.uuidString, text: kind.rawValue)
        } else {
            recordRecovery(kind: "watchEnvelopeNotQueued", detail: kind.rawValue, outcome: "resendOnReconnect", now: Date())
        }
        return queued
    }

    // MARK: - Helpers

    func recordRecovery(kind: String, detail: String, outcome: String, now: Date) {
        guard let store, let scope = accountScope else { return }
        store.recordRecovery(kind: kind, detail: detail, outcome: outcome, accountID: scope, deviceID: ownDeviceID, resolved: false, now: now)
    }

    private func notifyBackgroundCoordinator() {
        Task { @MainActor in
            WSEWatchBackgroundCoordinator.shared.sessionContentStateChanged()
        }
    }
}

/// Output of off-main manifest assembly.
struct WLREWatchCommitOutput: Sendable {
    let entities: [WLRELibraryEntityRecord]
    let desired: [WLREDesiredAsset]
    let eligibleBytes: Int64
}

