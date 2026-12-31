import CryptoKit
import Foundation
import OSLog

/// Why a reconciliation pass was requested. Triggers are recorded in the
/// reconciliation journal and coalesced by the coordinator.
enum WLRETrigger: String, Sendable {
    case automaticLibraryDownload
    case initialPairing
    case enabledPreference
    case downloadNow
    case libraryMutation
    case watchInventoryUpdate
    case fileTransferCompleted
    case verificationReceipt
    case applicationLaunch
    case watchReconnection
    case backgroundOpportunity
    case resume
    case retryFailed
    case recovery
    case removeDownloadedMusic
}

enum WLRERemotePreparationOutcome: Sendable {
    case started
    case alreadyQueued
    case notRemote
    case failed(WLREFailureCategory, String)
}

enum WLREPreparationJobState: Sendable {
    case active
    case succeeded
    case failed(WLREFailureCategory, String)
    case unknown
}

struct WLRELocalSource: Sendable {
    let url: URL
    let format: String
}

struct WLREEnumerationResult: Sendable {
    let records: [WLRELibraryEntityRecord]
    let discoveredTrackCount: Int
    let discoveredAssetCount: Int
    let complete: Bool
    let issues: [String]
}

/// The library-facing operations the engine needs. Implemented by
/// `WLRECoordinator` on the main actor because the Listenify library lives on
/// the main actor. Keeping this a narrow protocol lets tests use a fixture host.
@MainActor
protocol WLRELibraryHost: AnyObject {
    func enumerateLibrary(accountID: String, deviceID: String) async throws -> WLREEnumerationResult
    func resolveLocalSource(trackID: String) -> WLRELocalSource?
    func requestRemoteDownload(trackID: String) -> WLRERemotePreparationOutcome
    func preparationJobState(trackID: String) -> WLREPreparationJobState
}

/// Everything the UI and diagnostics need, derived only from persisted state.
struct WLREProgressSnapshot: Sendable, Equatable {
    var sessionState: WLRESessionState = .idle
    var ledger: WLRELedgerSummary = WLRELedgerSummary()
    var completion: WLRECompletionReport
    var watchStorage: WLREStorageReport?
    var manifestID: UUID?
    var libraryRevision: Int64 = 0
    var expectedPages: Int = 0
    var receivedPages: Int = 0
    var lastSuccessfulReplication: Date?
    var lastError: String?
    var lifecycleStage: String = "idle"
    var reconciliationRunning: Bool = false

    init(
        sessionState: WLRESessionState = .idle,
        ledger: WLRELedgerSummary = WLRELedgerSummary(),
        completion: WLRECompletionReport? = nil,
        watchStorage: WLREStorageReport? = nil,
        manifestID: UUID? = nil,
        libraryRevision: Int64 = 0,
        expectedPages: Int = 0,
        receivedPages: Int = 0,
        lastSuccessfulReplication: Date? = nil,
        lastError: String? = nil,
        lifecycleStage: String = "idle",
        reconciliationRunning: Bool = false
    ) {
        self.sessionState = sessionState
        self.ledger = ledger
        self.completion = completion ?? Self.emptyCompletion
        self.watchStorage = watchStorage
        self.manifestID = manifestID
        self.libraryRevision = libraryRevision
        self.expectedPages = expectedPages
        self.receivedPages = receivedPages
        self.lastSuccessfulReplication = lastSuccessfulReplication
        self.lastError = lastError
        self.lifecycleStage = lifecycleStage
        self.reconciliationRunning = reconciliationRunning
    }

    static let emptyCompletion = WLRECompletionReport(
        manifestID: nil,
        libraryRevision: 0,
        discoveryComplete: false,
        manifestValidated: false,
        allPagesReceived: false,
        relationshipsCommitted: false,
        allEligibleInstalled: false,
        allEligibleVerified: false,
        noUnresolvedFailures: false,
        inventoryMatches: false,
        offlineIndexConsistent: false,
        eligibleCount: 0,
        verifiedCount: 0,
        unavailableCount: 0,
        restrictedCount: 0,
        storageBlockedCount: 0,
        status: .incomplete
    )

    var discoveryFraction: Double? {
        guard ledger.totalAssets > 0 || completion.barrierPassed else { return reconciliationRunning ? nil : 0 }
        return completion.discoveryComplete ? 1 : (reconciliationRunning ? nil : 0)
    }

    var preparationFraction: Double? {
        fraction(done: ledger.verifiedOfflineAssets + pendingVerificationCount, total: ledger.eligibleAssets)
    }

    var transferFraction: Double? {
        fraction(done: ledger.verifiedOfflineAssets + pendingVerificationCount, total: ledger.eligibleAssets)
    }

    var verificationFraction: Double? {
        fraction(done: ledger.verifiedOfflineAssets, total: ledger.eligibleAssets)
    }

    var reconciliationFraction: Double? {
        guard expectedPages > 0 else { return completion.allPagesReceived ? 1 : nil }
        return min(1, Double(receivedPages) / Double(expectedPages))
    }

    private var pendingVerificationCount: Int {
        max(0, ledger.eligibleAssets - ledger.verifiedOfflineAssets - ledger.awaitingPreparation - ledger.awaitingTransport - ledger.temporarilyUnavailable)
    }

    private func fraction(done: Int, total: Int) -> Double? {
        guard total > 0 else { return completion.barrierPassed ? 1 : 0 }
        return min(1, max(0, Double(done) / Double(total)))
    }
}

/// The iOS-side replication engine. All methods run on the main actor; heavy
/// file hashing, manifest page encoding and bulk SQLite work are moved off the
/// main actor inside the engine.
@MainActor
final class WLREReplicationEngine {
    enum Keys {
        static let revision = "wlre.libraryRevision"
        static let fingerprint = "wlre.libraryFingerprint"
        static let lastSuccessfulAt = "wlre.lastSuccessfulAt"
        static let lastSuccessfulManifest = "wlre.lastSuccessfulManifest"
        static let watchStorageReport = "wlre.watchStorageReport"
        static let watchCommitReport = "wlre.watchCommitReport"
        static let watchCompletionReceipt = "wlre.watchCompletionReceipt"
        static let lastInventoryRequestAt = "wlre.lastInventoryRequestAt"
        static let lastStorageRequestAt = "wlre.lastStorageRequestAt"
        static let lastManifestRequestAt = "wlre.lastManifestRequestAt"
        static let suppressedRevision = "wlre.suppressedRevision"
        static let pendingInventoryPrefix = "wlre.inv.pending."
    }

    let store: WLREPersistentStore
    let transport: any WLRETransport
    let layout: WLREFilesystemLayout
    let accountID: String
    /// Target watch device identifier (also the storage partition key).
    let deviceID: String
    /// This iPhone's own device identifier. Inbound watch messages are
    /// addressed to the iPhone, so they must be validated against this value.
    let localDeviceID: String
    let replicationSessionID: UUID
    weak var host: (any WLRELibraryHost)?

    private let logger = Logger(subsystem: "com.opentune.app", category: "WLRE")
    var machine: WLRESessionStateMachine
    var window = WLREAdaptiveTransferWindow()
    var metrics = WLREMetricsCollector()
    var watchStorage: WLREStorageReport?
    private(set) var completion: WLRECompletionReport = WLREProgressSnapshot.emptyCompletion
    private(set) var lastReconcileError: String?
    private(set) var lifecycleStage: String = "idle"
    private(set) var reconciliationRunning = false
    private var inFlightPreparations = Set<String>()

    init(
        accountID: String,
        deviceID: String,
        localDeviceID: String,
        store: WLREPersistentStore,
        transport: any WLRETransport,
        layout: WLREFilesystemLayout
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.localDeviceID = localDeviceID
        self.store = store
        self.transport = transport
        self.layout = layout
        let session = WLREReplicationEngine.loadOrCreateSession(store: store, accountID: accountID, deviceID: deviceID)
        self.replicationSessionID = session.sessionID
        self.machine = WLRESessionStateMachine(initial: WLRESessionState(rawValue: session.state) ?? .idle)
        if let json = store.value(forKey: Keys.watchStorageReport)?.data(using: .utf8),
           let report = try? WLRECodec.decode(WLREStorageReport.self, from: json) {
            self.watchStorage = report
        }
        self.completion = WLREReplicationEngine.storedCompletion(store: store, accountID: accountID, deviceID: deviceID)
    }

    // MARK: - Session helpers

    private static func loadOrCreateSession(store: WLREPersistentStore, accountID: String, deviceID: String) -> WLREPersistedSession {
        if let existing = store.fetchSession(accountID: accountID, deviceID: deviceID) {
            return existing
        }
        let now = Date()
        let session = WLREPersistedSession(
            sessionID: UUID(),
            accountID: accountID,
            deviceID: deviceID,
            pairingGeneration: nil,
            libraryRevision: store.intValue(forKey: Keys.revision) ?? 0,
            state: WLRESessionState.idle.rawValue,
            createdAt: now,
            updatedAt: now
        )
        try? store.saveSession(session)
        return session
    }

    private static func storedCompletion(store: WLREPersistentStore, accountID: String, deviceID: String) -> WLRECompletionReport {
        guard let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID) else {
            return WLREProgressSnapshot.emptyCompletion
        }
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        let inventory = store.inventoryEntries(accountID: accountID, deviceID: deviceID)
        let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
        let digest = WLREReconciliationEngine.inventoryDigest(inventory)
        let manifestCompleted = store.manifestCompletedAt(manifestID: root.manifestID) != nil
        let digestMatches = manifestCompleted && meta?.digest == digest && meta?.manifestID == root.manifestID && meta?.libraryRevision == root.libraryRevision
        let repaired = WLREReconciliationEngine.applyInventoryToLedger(ledger: ledger, inventory: inventory, inventoryDigestMatches: digestMatches)
        let offlineConsistent = digestMatches && repaired.filter { $0.desiredRevision == root.libraryRevision && $0.isAvailableOfflineOnWatch }.count == inventory.count
        let blocked = repaired.filter { $0.desiredRevision == root.libraryRevision && $0.eligibility.isEligible && !$0.isAvailableOfflineOnWatch && $0.lastErrorCode == "storageBlocked" }.count
        return WLREReconciliationEngine.completionReport(
            manifestID: root.manifestID,
            libraryRevision: root.libraryRevision,
            discoveryComplete: root.libraryRevision == (store.intValue(forKey: Keys.revision) ?? -1),
            manifestValidated: true,
            allPagesReceived: manifestCompleted,
            relationshipsCommitted: manifestCompleted,
            ledger: repaired,
            inventory: inventory,
            inventoryDigestMatches: digestMatches,
            offlineIndexConsistent: offlineConsistent,
            storageBlockedCount: blocked
        )
    }

    private func persistSession() {
        let session = WLREPersistedSession(
            sessionID: replicationSessionID,
            accountID: accountID,
            deviceID: deviceID,
            pairingGeneration: nil,
            libraryRevision: store.intValue(forKey: Keys.revision) ?? 0,
            state: machine.state.rawValue,
            createdAt: store.fetchSession(accountID: accountID, deviceID: deviceID)?.createdAt ?? Date(),
            updatedAt: Date()
        )
        try? store.saveSession(session)
    }

    func progressSnapshot() -> WLREProgressSnapshot {
        let revision = store.intValue(forKey: Keys.revision) ?? 0
        let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID)
        let summary = store.ledgerSummary(accountID: accountID, deviceID: deviceID, revision: revision)
        let pages = root.map { store.manifestPageIndices(manifestID: $0.manifestID).count } ?? 0
        let lastAt = store.value(forKey: Keys.lastSuccessfulAt).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
        return WLREProgressSnapshot(
            sessionState: machine.state,
            ledger: summary,
            completion: completion,
            watchStorage: watchStorage,
            manifestID: root?.manifestID,
            libraryRevision: revision,
            expectedPages: root?.expectedPageCount ?? 0,
            receivedPages: pages,
            lastSuccessfulReplication: lastAt,
            lastError: lastReconcileError,
            lifecycleStage: lifecycleStage,
            reconciliationRunning: reconciliationRunning
        )
    }

    // MARK: - Off-main helpers

    private struct ManifestBuildOutput: Sendable {
        let root: WLREManifestRoot
        let desired: [WLREDesiredAsset]
    }

    private static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .utility) { () async throws -> T in
            try work()
        }.value
    }

    private nonisolated static func computeFingerprint(records: [WLRELibraryEntityRecord]) throws -> String {
        var hasher = SHA256()
        for record in records {
            let data = try WLRECodec.encode(record)
            hasher.update(data: data)
            hasher.update(data: Data([0x0A]))
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func buildManifest(
        records: [WLRELibraryEntityRecord],
        store: WLREPersistentStore,
        manifestID: UUID,
        accountID: String,
        deviceID: String,
        revision: Int64
    ) async throws -> ManifestBuildOutput {
        let build: ManifestBuildOutput = try await Task.detached(priority: .utility) {
            let builder = WLREManifestBuilder(
                manifestID: manifestID,
                accountID: accountID,
                targetDeviceID: deviceID,
                libraryRevision: revision
            )
            for record in records {
                try builder.append(record) { page, data in
                    // Pages are persisted while the build streams, so a crash
                    // mid-build never leaves a root that points at lost pages.
                    try store.saveManifestPage(page, payload: data)
                }
            }
            // The final pending page is sealed inside finish(); persist it
            // through the same emit closure or the root points at a page
            // that was never stored and the watch can never commit it.
            let root = try builder.finish { page, data in
                try store.saveManifestPage(page, payload: data)
            }
            for reference in root.pageIndex {
                store.appendEvent(
                    category: "manifest",
                    name: WLREEventName.manifestPageCreated,
                    correlationID: manifestID.uuidString,
                    number: Double(reference.pageIndex)
                )
            }
            return ManifestBuildOutput(root: root, desired: builder.collectedDesiredAssets())
        }.value
        return build
    }

    // MARK: - Reconcile

    /// Runs one complete reconciliation pass and returns true when more work
    /// remains that a later execution opportunity should pick up. It never
    /// waits for the watch to become reachable.
    func reconcile(
        trigger: WLRETrigger,
        automaticDownloadEnabled: Bool,
        paused: Bool,
        watchAppInstalled: Bool,
        sessionActivated: Bool
    ) async -> Bool {
        // Local copies keep off-main closures free of actor-isolated access.
        let store = self.store
        let accountID = self.accountID
        let deviceID = self.deviceID
        let now = Date()
        let startedAt = Date()
        reconciliationRunning = true
        defer { reconciliationRunning = false }
        let jobID = store.beginReconciliationJob(trigger: trigger.rawValue, accountID: accountID, deviceID: deviceID, now: now)
        var followUp = false
        var finishState = "finished"
        var finishCategory: String?

        let schedulingAllowed = automaticDownloadEnabled && !paused
        let suppressedRevision = store.intValue(forKey: Keys.suppressedRevision)
        let removalSuppressed = trigger != .downloadNow && suppressedRevision != nil && suppressedRevision == (store.intValue(forKey: Keys.revision) ?? 0)

        if !schedulingAllowed {
            machine.apply(.paused)
        } else if removalSuppressed {
            // Remove Downloaded Music: keep metadata and stay idle until the
            // library revision changes or the user explicitly chooses Download Now.
            machine.apply(.paused)
        } else {
            _ = machine.apply(.start)
        }

        store.appendEvent(category: "reconcile", name: WLREEventName.reconciliationStarted, correlationID: jobID.uuidString, text: trigger.rawValue)

        do {
            try Task.checkCancellation()
            guard let host else {
                throw NSError(domain: "WLRE", code: 1, userInfo: [NSLocalizedDescriptionKey: "The library is not available yet."])
            }

            // 1. Recovery of persisted inconsistencies before new work.
            lifecycleStage = "recovery"
            machine.apply(.recoveryNeeded)
            await performRecovery(now: now)
            machine.apply(.validated)

            // 2. Complete library enumeration.
            lifecycleStage = "discovery"
            store.appendEvent(category: "library", name: WLREEventName.libraryEnumerationStarted, correlationID: jobID.uuidString)
            let enumeration: WLREEnumerationResult
            do {
                enumeration = try await host.enumerateLibrary(accountID: accountID, deviceID: deviceID)
            } catch {
                let (category, code) = WLREFailureClassifier.classify(error)
                store.appendEvent(category: "library", name: WLREEventName.libraryEnumerationCompleted, correlationID: jobID.uuidString, text: "failed:\(code)")
                throw NSError(domain: "WLRE", code: 2, userInfo: [NSLocalizedDescriptionKey: category.summary])
            }
            metrics.enumerations += 1
            store.appendEvent(
                category: "library",
                name: WLREEventName.libraryEnumerationCompleted,
                correlationID: jobID.uuidString,
                number: Double(enumeration.records.count),
                text: enumeration.complete ? "complete" : "incomplete:\(enumeration.issues.first ?? "unknown")"
            )
            if !enumeration.complete {
                // Never advance the manifest revision on an incomplete
                // enumeration: an eligible track could silently disappear.
                machine.apply(.failure)
                lastReconcileError = "Library discovery is incomplete."
                store.recordRecovery(kind: "incompleteEnumeration", detail: enumeration.issues.first ?? "unknown", outcome: "retryLater", accountID: accountID, deviceID: deviceID, resolved: false, now: now)
                finishState = "incompleteDiscovery"
                followUp = schedulingAllowed && !removalSuppressed
                store.finishReconciliationJob(jobID, state: finishState, errorCategory: finishCategory, now: Date())
                persistSession()
                return followUp
            }
            _ = machine.apply(.discoveryFinished)
            try Task.checkCancellation()

            // 3. Library revision and manifest.
            lifecycleStage = "manifest"
            let manifestStart = Date()
            let fingerprint = try await Self.offMain { try Self.computeFingerprint(records: enumeration.records) }
            let storedFingerprint = store.value(forKey: Keys.fingerprint)
            let storedRevision = store.intValue(forKey: Keys.revision) ?? 0
            let existingRoot = store.latestManifestRoot(accountID: accountID, deviceID: deviceID)
            let revision: Int64
            let root: WLREManifestRoot

            if let existingRoot, storedFingerprint == fingerprint, existingRoot.libraryRevision == storedRevision {
                revision = existingRoot.libraryRevision
                root = existingRoot
                // Rebuild desired assets if the ledger side was lost but pages survive.
                let desiredCount = store.desiredAssets(accountID: accountID, deviceID: deviceID, revision: revision).count
                if desiredCount == 0, existingRoot.expectedEntityCount > 0 {
                    let pageData = existingRoot.pageIndex.compactMap { store.fetchManifestPagePayload(manifestID: existingRoot.manifestID, pageIndex: $0.pageIndex) }
                    let rebuilt: [WLREDesiredAsset] = try await Self.offMain {
                        var records: [WLRELibraryEntityRecord] = []
                        for data in pageData {
                            let page = try WLREManifestAssembler.decodeAndValidatePage(data: data, expectedManifestID: existingRoot.manifestID, expectedRevision: existingRoot.libraryRevision, expectedDigest: nil)
                            records.append(contentsOf: page.records)
                        }
                        return WLREManifestAssembler.desiredAssets(from: records)
                    }
                    if !rebuilt.isEmpty {
                        try await Self.offMain { try store.replaceDesiredAssets(accountID: accountID, deviceID: deviceID, revision: revision, assets: rebuilt, now: now) }
                    }
                }
            } else {
                revision = max(storedRevision, existingRoot?.libraryRevision ?? 0) + 1
                let manifestID = UUID()
                let output = try await Self.buildManifest(
                    records: enumeration.records,
                    store: store,
                    manifestID: manifestID,
                    accountID: accountID,
                    deviceID: deviceID,
                    revision: revision
                )
                try store.saveManifestRoot(output.root)
                try await Self.offMain {
                    try store.replaceDesiredAssets(accountID: accountID, deviceID: deviceID, revision: revision, assets: output.desired, now: now)
                }
                store.setValue(fingerprint, forKey: Keys.fingerprint)
                store.setInt(revision, forKey: Keys.revision)
                store.pruneManifestRoots(accountID: accountID, deviceID: deviceID, keeping: WLREConstants.retainedLibraryRevisions)
                metrics.manifestsBuilt += 1
                metrics.lastManifestBuildDuration = Date().timeIntervalSince(manifestStart)
                store.appendEvent(
                    category: "manifest",
                    name: WLREEventName.manifestRootCreated,
                    correlationID: manifestID.uuidString,
                    number: Double(output.root.expectedPageCount),
                    text: "revision=\(revision)"
                )
                root = output.root
                // A new revision ends any "Remove Downloaded Music" suppression.
                if let suppressedRevision, suppressedRevision != revision {
                    store.setValue(nil, forKey: Keys.suppressedRevision)
                }
            }
            _ = machine.apply(.manifestBuilt)

            // 4. Desired state for manifest pages not yet confirmed committed.
            if schedulingAllowed && !removalSuppressed {
                ensureManifestTransportJobs(root: root, now: now)
                _ = machine.apply(.manifestQueued)
            }

            // 5. Inventory reconciliation: repair ledger from verified watch
            // inventory, and demote assets the watch no longer has.
            lifecycleStage = "inventory"
            var ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
            let inventory = store.inventoryEntries(accountID: accountID, deviceID: deviceID)
            let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
            let inventoryDigest = WLREReconciliationEngine.inventoryDigest(inventory)
            let manifestCompleted = store.manifestCompletedAt(manifestID: root.manifestID) != nil
            let digestMatches = manifestCompleted && meta?.digest == inventoryDigest && meta?.manifestID == root.manifestID && meta?.libraryRevision == revision
            let originalByAsset = Dictionary(ledger.map { ($0.assetID, $0) }, uniquingKeysWith: { first, _ in first })
            var repaired = WLREReconciliationEngine.applyInventoryToLedger(ledger: ledger, inventory: inventory, inventoryDigestMatches: digestMatches, now: now)
            repaired = Self.demoteMissingInventoryEntries(ledger: repaired, inventory: inventory, digestMatches: digestMatches, now: now)
            let changed = repaired.filter { originalByAsset[$0.assetID] != $0 }
            if !changed.isEmpty {
                try? await Self.offMain {
                    try store.transaction {
                        for entry in changed { try store.saveLedger(entry) }
                    }
                }
                let offlineKeys = Set(changed.compactMap { entry -> String? in
                    guard entry.isAvailableOfflineOnWatch, originalByAsset[entry.assetID]?.isAvailableOfflineOnWatch == false else { return nil }
                    return "\(entry.assetID)\u{1F}\(entry.assetVersion)"
                })
                let missingKeys = Set(changed.compactMap { entry -> String? in
                    guard originalByAsset[entry.assetID]?.isAvailableOfflineOnWatch == true else { return nil }
                    return "\(entry.assetID)\u{1F}\(entry.assetVersion)"
                })
                let repairedOfflineAssets = Set(changed.compactMap { entry -> String? in
                    guard entry.isAvailableOfflineOnWatch, originalByAsset[entry.assetID]?.isAvailableOfflineOnWatch == false else { return nil }
                    return entry.assetID
                })
                let missingAssets = Set(changed.compactMap { entry -> String? in
                    guard originalByAsset[entry.assetID]?.isAvailableOfflineOnWatch == true else { return nil }
                    return entry.assetID
                })
                try? await Self.offMain {
                    try? store.transaction {
                        if !offlineKeys.isEmpty || !missingKeys.isEmpty {
                            for var job in store.fetchTransportJobs(accountID: accountID, deviceID: deviceID) where job.kind == .libraryAudioAsset {
                                guard let assetID = job.assetID, let version = job.assetVersion else { continue }
                                let key = "\(assetID)\u{1F}\(version)"
                                if offlineKeys.contains(key), job.state != .completed {
                                    job.state = .completed
                                    job.completedAt = now
                                    job.updatedAt = now
                                    job.nextRetryDate = nil
                                    try? store.saveTransportJob(job)
                                    store.releaseReservations(operationID: job.operationID)
                                } else if missingKeys.contains(key), job.state != .submitted {
                                    store.releaseReservations(operationID: job.operationID)
                                    store.deleteTransportJob(operationID: job.operationID)
                                }
                            }
                        }
                        for entry in changed {
                            if repairedOfflineAssets.contains(entry.assetID) {
                                store.appendEvent(category: "inventory", name: WLREEventName.inventoryReconciled, assetID: entry.assetID, text: "repairedFromInventory")
                            } else if missingAssets.contains(entry.assetID) {
                                store.appendEvent(category: "inventory", name: WLREEventName.recoveryInconsistencyDetected, assetID: entry.assetID, text: "missingFromWatchInventory")
                            }
                        }
                    }
                }
                ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
            }
            _ = machine.apply(.inventoryReconciled)

            // Ask the watch for a fresh inventory when confirmations are pending
            // or when every eligible asset looks offline but the completion
            // barrier still lacks a digest-backed inventory.
            let allLookOffline = completion.eligibleCount > 0 && completion.verifiedCount >= completion.eligibleCount && !completion.barrierPassed
            if schedulingAllowed && !removalSuppressed
                && (ledger.contains(where: { $0.isAwaitingWatch && !$0.isAvailableOfflineOnWatch }) || allLookOffline) {
                await requestInventoryRefreshIfNeeded(now: now, force: false)
            }

            // 6. Asset preparation and transport jobs.
            try Task.checkCancellation()
            if schedulingAllowed && !removalSuppressed {
                lifecycleStage = "preparation"
                await preparePendingAssets(now: now)
                await ensureAudioTransportJobs(root: root, now: now)
                _ = machine.apply(.workQueued)
            }

            // 7. Bounded transport submission.
            try Task.checkCancellation()
            if schedulingAllowed && !removalSuppressed {
                lifecycleStage = "transfer"
                if sessionActivated && watchAppInstalled {
                    await pumpTransport(root: root, now: now)
                    _ = machine.apply(.transfersSubmitted)
                } else {
                    machine.apply(.sessionUnavailable)
                }
                lifecycleStage = "awaitingVerification"
                _ = machine.apply(.waitingForWatch)
            }

            // 8. Completion barrier.
            evaluateCompletion(root: root, discoveryComplete: true, now: now)
            persistSession()

            // 9. Housekeeping.
            store.pruneCompletedTransportJobs(olderThan: now.addingTimeInterval(-7 * 24 * 60 * 60))
            store.pruneReceipts(olderThan: now.addingTimeInterval(-WLREConstants.receiptRetention))
            store.pruneEvents(now: now)

            lastReconcileError = nil
            followUp = schedulingAllowed && !removalSuppressed && shouldContinueWorking(root: root, sessionActivated: sessionActivated, watchAppInstalled: watchAppInstalled)
        } catch is CancellationError {
            finishState = "cancelled"
            machine.apply(.failure)
            followUp = false
        } catch {
            let (category, code) = WLREFailureClassifier.classify(error)
            lastReconcileError = category.summary
            metrics.recordFailure()
            finishState = "failed"
            finishCategory = category.rawValue
            machine.apply(.failure)
            store.appendEvent(category: "reconcile", name: WLREEventName.recoveryInconsistencyDetected, correlationID: jobID.uuidString, text: "reconcileFailed:\(code)")
            store.recordRecovery(kind: "reconciliationFailure", detail: code, outcome: "retryLater", accountID: accountID, deviceID: deviceID, resolved: false, now: now)
            followUp = schedulingAllowed && !removalSuppressed
        }

        metrics.recordReconcile(duration: Date().timeIntervalSince(startedAt))
        store.finishReconciliationJob(jobID, state: finishState, errorCategory: finishCategory, now: Date())
        store.appendEvent(category: "reconcile", name: WLREEventName.reconciliationFinished, correlationID: jobID.uuidString, number: metrics.lastReconcileDuration, text: finishState)
        logger.debug("WLRE reconcile finished trigger=\(trigger.rawValue, privacy: .public) state=\(self.machine.state.rawValue, privacy: .public) followUp=\(followUp, privacy: .public)")
        return followUp
    }

    private func shouldContinueWorking(root: WLREManifestRoot, sessionActivated: Bool, watchAppInstalled: Bool) -> Bool {
        if completion.barrierPassed { return false }
        let summary = store.ledgerSummary(accountID: accountID, deviceID: deviceID, revision: root.libraryRevision)
        if !sessionActivated || !watchAppInstalled { return true }
        if summary.awaitingPreparation > 0 || summary.awaitingTransport > 0 || summary.awaitingVerification > 0 { return true }
        if store.manifestCompletedAt(manifestID: root.manifestID) == nil { return true }
        if store.manifestCompletedAt(manifestID: root.manifestID) != nil && !completion.barrierPassed && summary.eligibleAssets > 0 { return true }
        if summary.temporarilyUnavailable > 0 { return true }
        // Storage-blocked or freshly prepared assets still need a later pass.
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        if ledger.contains(where: { $0.desiredRevision == root.libraryRevision && $0.eligibility.isEligible && !$0.isAvailableOfflineOnWatch }) {
            return root.libraryRevision > 0
        }
        return false
    }

    // MARK: - Recovery

    private struct RecoverySummary: Sendable {
        var expired = 0
        var recovered = 0
        var resetJobs = 0
    }

    /// Deterministic reconciliation of persisted inconsistencies. Idempotent.
    /// Runs off the main actor so a large library cannot stall the UI.
    private func performRecovery(now: Date) async {
        let store = self.store
        let accountID = self.accountID
        let deviceID = self.deviceID
        let revisionKey = Keys.revision
        let summary = (try? await Self.offMain { () throws -> RecoverySummary in
            var summary = RecoverySummary()
            summary.expired = store.expireReservations(now: now)
            if summary.expired > 0 {
                store.recordRecovery(kind: "staleStorageReservations", detail: "expired=\(summary.expired)", outcome: "released", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            }
            let revision = store.intValue(forKey: revisionKey) ?? 0
            let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
            var resetKeys: Set<String> = []
            try store.transaction {
                for var entry in ledger where !entry.isAvailableOfflineOnWatch {
                    // A prepared asset whose source file disappeared is prepared again.
                    if entry.preparationState == .prepared, let path = entry.sourceFilePath, !FileManager.default.fileExists(atPath: path) {
                        entry.preparationState = .pending
                        entry.transportState = .none
                        entry.updatedAt = now
                        try? store.saveLedger(entry)
                        summary.recovered += 1
                        store.recordRecovery(kind: "preparedSourceMissing", detail: "asset=\(entry.assetID)", outcome: "requeuedPreparation", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
                        resetKeys.insert("\(entry.assetID)\u{1F}\(entry.assetVersion)")
                    }
                    if entry.preparationState == .verifyingSource || entry.preparationState == .resolvingSource {
                        entry.preparationState = .pending
                        entry.updatedAt = now
                        try? store.saveLedger(entry)
                        summary.recovered += 1
                        store.recordRecovery(kind: "interruptedPreparation", detail: "asset=\(entry.assetID)", outcome: "requeuedPreparation", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
                    }
                    if entry.transportState == .submitted {
                        // Transport is outstanding. The pump reconciles submitted jobs
                        // that leave the system queue without a receipt; the watch
                        // inventory resolves a lost acknowledgement.
                    }
                    if entry.desiredRevision != revision && entry.eligibility.isEligible && !entry.isAvailableOfflineOnWatch {
                        // Old revision, not confirmed offline: the ledger will be
                        // replaced when the new revision is applied.
                        continue
                    }
                }
                if !resetKeys.isEmpty {
                    for job in store.fetchTransportJobs(accountID: accountID, deviceID: deviceID) where job.kind == .libraryAudioAsset && job.state != .submitted {
                        guard let assetID = job.assetID, let version = job.assetVersion, resetKeys.contains("\(assetID)\u{1F}\(version)") else { continue }
                        store.releaseReservations(operationID: job.operationID)
                        store.deleteTransportJob(operationID: job.operationID)
                        summary.resetJobs += 1
                    }
                }
            }
            if summary.recovered > 0 {
                store.appendEvent(category: "recovery", name: WLREEventName.recoveryInconsistencyResolved, number: Double(summary.recovered), text: "preparationJobsRequeued")
            }
            // Manifest page receipts that were "requested" are retried by the pump.
            return summary
        }) ?? RecoverySummary()
        if summary.expired > 0 { metrics.recoveries += 1 }
        if summary.recovered > 0 { metrics.recoveries += summary.recovered }
    }

    // MARK: - Preparation

    private func preparePendingAssets(now: Date) async {
        guard let host else { return }
        let revision = store.intValue(forKey: Keys.revision) ?? 0
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        var remoteInFlight = ledger.filter { $0.preparationState == .downloading }.count
        let candidates = ledger.filter { entry in
            entry.desiredRevision == revision
                && entry.eligibility.isEligible
                && !entry.isAvailableOfflineOnWatch
                && !inFlightPreparations.contains(entry.assetID)
                && (entry.preparationState == .none || entry.preparationState == .pending || entry.preparationState == .downloading || entry.preparationState == .failed || entry.preparationState == .verifyingSource || entry.preparationState == .resolvingSource || entry.preparationState == .unavailable)
                && (entry.nextRetryDate == nil || entry.nextRetryDate! <= now)
        }.sorted { lhs, rhs in
            // Songs already downloaded on the iPhone reach the Watch first.
            let lhsLocal = lhs.eligibility == .eligibleLocal
            let rhsLocal = rhs.eligibility == .eligibleLocal
            if lhsLocal != rhsLocal { return lhsLocal }
            return lhs.attemptCount == rhs.attemptCount ? lhs.assetID < rhs.assetID : lhs.attemptCount < rhs.attemptCount
        }
        for var entry in candidates {
            if entry.preparationState == .prepared { continue }
            // 1. Local file already available (downloaded, imported or from the library cache).
            if let local = host.resolveLocalSource(trackID: entry.trackID) {
                await prepareLocal(entry: entry, local: local, now: now)
                continue
            }
            // 2. A remote preparation may already be active or may have failed.
            if entry.preparationState == .downloading {
                switch host.preparationJobState(trackID: entry.trackID) {
                case .active, .succeeded, .unknown:
                    continue
                case .failed(let category, let code):
                    entry.preparationState = .pending
                    entry.eligibility = entry.eligibility == .eligibleRemote ? .temporarilyUnavailable : entry.eligibility
                    entry.attemptCount += 1
                    entry.lastErrorDomain = "WLRE"
                    entry.lastErrorCode = code
                    entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
                    entry.updatedAt = now
                    try? store.saveLedger(entry)
                }
                continue
            }
            if remoteInFlight >= WLREConstants.defaultWindowFiles { continue }
            // 3. Ask the library host to download the authorized source.
            let outcome = host.requestRemoteDownload(trackID: entry.trackID)
            switch outcome {
            case .started, .alreadyQueued:
                entry.preparationState = .downloading
                entry.eligibility = .eligibleRemote
                entry.lastErrorDomain = nil
                entry.lastErrorCode = nil
                entry.updatedAt = now
                try? store.saveLedger(entry)
                remoteInFlight += 1
                store.appendEvent(category: "asset", name: WLREEventName.assetPreparationStarted, assetID: entry.assetID, text: "remote")
            case .notRemote:
                entry.eligibility = .temporarilyUnavailable
                entry.preparationState = .pending
                entry.attemptCount += 1
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = "noLocalOrRemoteSource"
                entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: .remoteSourceResolution, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
                entry.updatedAt = now
                try? store.saveLedger(entry)
                store.appendEvent(category: "asset", name: WLREEventName.assetPreparationFailed, assetID: entry.assetID, text: "noLocalOrRemoteSource")
            case .failed(let category, let code):
                entry.preparationState = .pending
                entry.attemptCount += 1
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = code
                if entry.eligibility == .eligibleLocal { entry.eligibility = .temporarilyUnavailable }
                entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
                entry.updatedAt = now
                try? store.saveLedger(entry)
                store.appendEvent(category: "asset", name: WLREEventName.assetPreparationFailed, assetID: entry.assetID, text: code)
            }
        }
    }

    private func prepareLocal(entry: WLREAssetLedgerEntry, local: WLRELocalSource, now: Date) async {
        let original = entry
        var entry = original
        inFlightPreparations.insert(entry.assetID)
        defer { inFlightPreparations.remove(entry.assetID) }
        entry.preparationState = .verifyingSource
        entry.sourceFilePath = local.url.path
        entry.format = WLREFilesFormat.normalized(local.format.isEmpty ? local.url.pathExtension : local.format)
        entry.updatedAt = now
        try? store.saveLedger(entry)
        store.appendEvent(category: "asset", name: WLREEventName.assetPreparationStarted, assetID: entry.assetID, text: "local")
        do {
            let url = local.url
            let format = entry.format
            let verification: (digest: String, byteCount: Int64, format: String) = try await Self.offMain {
                let size = Int64((try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard size > 0 else {
                    throw NSError(domain: "WLRE", code: 10, userInfo: [NSLocalizedDescriptionKey: "The audio file is empty."])
                }
                let ext = format ?? WLREFilesFormat.normalized(url.pathExtension)
                guard WLREFilesFormat.isSupported(ext) else {
                    throw NSError(domain: "WLRE", code: WLREErrorCode.unsupportedFormat, userInfo: [NSLocalizedDescriptionKey: "Unsupported audio format."])
                }
                let digest = try WLREDigest.sha256Hex(ofFileAt: url)
                return (digest, size, ext)
            }
            entry.expectedByteCount = verification.byteCount
            entry.expectedSHA256 = verification.digest
            entry.format = verification.format
            entry.preparationState = .prepared
            entry.eligibility = .eligibleLocal
            entry.lastErrorDomain = nil
            entry.lastErrorCode = nil
            entry.nextRetryDate = nil
            entry.updatedAt = now
            try store.saveLedger(entry)
            store.appendEvent(category: "asset", name: WLREEventName.assetPreparationCompleted, assetID: entry.assetID, number: Double(verification.byteCount))
        } catch {
            let nsError = error as NSError
            if nsError.code == WLREErrorCode.unsupportedFormat {
                entry.eligibility = .unsupportedFormat
                entry.preparationState = .unavailable
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = WLREFailureCategory.unsupportedAudioFormat.rawValue
                entry.nextRetryDate = nil
            } else {
                let (category, code) = WLREFailureClassifier.classify(error)
                entry.preparationState = .failed
                entry.attemptCount += 1
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = code
                entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
            }
            entry.updatedAt = now
            try? store.saveLedger(entry)
            store.appendEvent(category: "asset", name: WLREEventName.assetPreparationFailed, assetID: entry.assetID, text: entry.lastErrorCode ?? "preparationFailed")
        }
    }

    // MARK: - Transport jobs

    func jobDedupKey(kind: WLREMessageKind, manifestID: UUID?, pageIndex: Int?, assetID: String?, assetVersion: String?) -> String {
        [
            accountID,
            deviceID,
            kind.rawValue,
            manifestID?.uuidString ?? "",
            pageIndex.map(String.init) ?? "",
            assetID ?? "",
            assetVersion ?? "",
        ].joined(separator: "|")
    }

    private func ensureManifestTransportJobs(root: WLREManifestRoot, now: Date) {
        guard store.manifestCompletedAt(manifestID: root.manifestID) == nil else { return }
        let rootKey = jobDedupKey(kind: .libraryManifest, manifestID: root.manifestID, pageIndex: nil, assetID: nil, assetVersion: nil)
        if store.fetchTransportJob(dedupKey: rootKey) == nil {
            do {
                let data = try WLREManifestWire.encode(root)
                guard WLREManifestWire.fitsInline(data) else { throw WLREProtocolError.payloadTooLarge(data.count) }
                let job = WLRETransportJob(
                    replicationSessionID: replicationSessionID,
                    accountID: accountID,
                    targetDeviceID: deviceID,
                    manifestID: root.manifestID,
                    kind: .libraryManifest,
                    payloadData: data,
                    expectedByteCount: Int64(data.count),
                    sha256: root.rootDigest
                )
                try store.saveTransportJob(job)
                store.appendEvent(category: "transport", name: WLREEventName.transportJobPersisted, correlationID: root.manifestID.uuidString, operationID: job.operationID.uuidString)
            } catch {
                lastReconcileError = WLREFailureClassifier.classify(error).category.summary
            }
        }
        for reference in root.pageIndex {
            if store.manifestPageReceiptStage(manifestID: root.manifestID, pageIndex: reference.pageIndex, deviceID: deviceID) == "committed" { continue }
            let key = jobDedupKey(kind: .libraryManifestPage, manifestID: root.manifestID, pageIndex: reference.pageIndex, assetID: nil, assetVersion: nil)
            if store.fetchTransportJob(dedupKey: key) != nil { continue }
            guard let data = store.fetchManifestPagePayload(manifestID: root.manifestID, pageIndex: reference.pageIndex) else {
                store.recordRecovery(kind: "missingLocalManifestPage", detail: "page=\(reference.pageIndex)", outcome: "rebuildManifestNeeded", accountID: accountID, deviceID: deviceID, resolved: false, now: now)
                continue
            }
            var job = WLRETransportJob(
                replicationSessionID: replicationSessionID,
                accountID: accountID,
                targetDeviceID: deviceID,
                manifestID: root.manifestID,
                kind: .libraryManifestPage,
                pageIndex: reference.pageIndex,
                expectedByteCount: Int64(data.count),
                sha256: reference.digest
            )
            if WLREManifestWire.fitsInline(data) {
                job.payloadData = data
            } else {
                let directory = layout.manifests.appendingPathComponent(root.manifestID.uuidString, isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent("page-\(reference.pageIndex).json")
                    try data.write(to: url, options: .atomic)
                    job.sourceFilePath = url.path
                } catch {
                    continue
                }
            }
            do {
                try store.saveTransportJob(job)
                store.appendEvent(category: "transport", name: WLREEventName.transportJobPersisted, correlationID: root.manifestID.uuidString, operationID: job.operationID.uuidString, number: Double(reference.pageIndex))
            } catch {
                lastReconcileError = WLREFailureClassifier.classify(error).category.summary
            }
        }
    }

    private func ensureAudioTransportJobs(root: WLREManifestRoot, now: Date) async {
        let store = self.store
        let accountID = self.accountID
        let deviceID = self.deviceID
        let replicationSessionID = self.replicationSessionID
        let revision = root.libraryRevision
        let result = try? await Self.offMain { () throws -> String? in
            var failure: String?
            do {
                try store.transaction {
                    let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
                    for var entry in ledger where entry.desiredRevision == revision
                        && entry.eligibility.isEligible
                        && !entry.isAvailableOfflineOnWatch
                        && entry.preparationState == .prepared
                        && entry.transportState != .submitted
                        && entry.transportState != .completed {
                        guard let path = entry.sourceFilePath, FileManager.default.fileExists(atPath: path) else {
                            entry.preparationState = .pending
                            entry.transportState = .none
                            entry.updatedAt = now
                            try? store.saveLedger(entry)
                            continue
                        }
                        let key = [accountID, deviceID, WLREMessageKind.libraryAudioAsset.rawValue, "", "", entry.assetID, entry.assetVersion].joined(separator: "|")
                        if let existing = store.fetchTransportJob(dedupKey: key) {
                            // A failed job becomes due again through the pump. A completed
                            // job without offline state means the watch has not confirmed
                            // yet; the inventory protocol will resolve it.
                            if existing.state == .cancelled {
                                store.deleteTransportJob(operationID: existing.operationID)
                            } else {
                                if existing.state == .failed, entry.transportState == .none {
                                    entry.transportState = .failed
                                    entry.nextRetryDate = existing.nextRetryDate
                                    entry.updatedAt = now
                                    try? store.saveLedger(entry)
                                }
                                continue
                            }
                        }
                        let job = WLRETransportJob(
                            replicationSessionID: replicationSessionID,
                            accountID: accountID,
                            targetDeviceID: deviceID,
                            kind: .libraryAudioAsset,
                            assetID: entry.assetID,
                            assetVersion: entry.assetVersion,
                            sourceFilePath: path,
                            expectedByteCount: entry.expectedByteCount,
                            sha256: entry.expectedSHA256
                        )
                        do {
                            try store.saveTransportJob(job)
                            entry.transportState = .queued
                            entry.updatedAt = now
                            try store.saveLedger(entry)
                            store.appendEvent(category: "transport", name: WLREEventName.transportJobPersisted, assetID: entry.assetID, operationID: job.operationID.uuidString, number: entry.expectedByteCount.map(Double.init))
                        } catch {
                            failure = WLREFailureClassifier.classify(error).category.summary
                        }
                    }
                }
            } catch {
                failure = WLREFailureClassifier.classify(error).category.summary
            }
            return failure
        }
        if let failure = result ?? nil { lastReconcileError = failure }
    }

    private func priority(_ kind: WLREMessageKind) -> Int {
        switch kind {
        case .libraryManifest: return 0
        case .libraryManifestPage: return 1
        case .libraryControl: return 2
        case .libraryInventoryRequest: return 3
        case .libraryAudioAsset: return 4
        default: return 5
        }
    }

    // MARK: - Transport pump

    private func pumpTransport(root: WLREManifestRoot, now: Date) async {
        let outstanding = await transport.outstandingOperationIDs()
        var jobs = store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)

        // 1. Submitted jobs the system no longer owns. A receipt may still
        // arrive; after a grace period the job is re-queued with backoff.
        for index in jobs.indices {
            if index % 16 == 0 { await Task.yield() }
            let job = jobs[index]
            guard job.state == .submitted, let submittedAt = job.submittedAt else { continue }
            if outstanding.contains(job.operationID) { continue }
            guard now.timeIntervalSince(submittedAt) > 20 else { continue }
            var updated = job
            if job.kind == .libraryAudioAsset, let assetID = job.assetID,
               let entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
               entry.isAvailableOfflineOnWatch {
                updated.state = .completed
                updated.completedAt = now
                updated.updatedAt = now
                try? store.saveTransportJob(updated)
                jobs[index] = updated
                continue
            }
            let attempts = max(1, store.transportAttemptCount(operationID: job.operationID))
            updated.state = .failed
            updated.submittedAt = nil
            updated.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: .fileTransport, attempts: attempts, now: now, randomUnit: .random(in: 0...1))
            updated.lastErrorDomain = "WLRE"
            updated.lastErrorCode = "outstandingTransferLost"
            updated.updatedAt = now
            try? store.saveTransportJob(updated)
            jobs[index] = updated
            store.releaseReservations(operationID: job.operationID)
            store.recordTransportAttempt(operationID: job.operationID, outcome: "lost", errorCode: "outstandingTransferLost", at: now)
            store.recordRecovery(kind: "submittedTransferNotOutstanding", detail: "kind=\(job.kind.rawValue)", outcome: "requeued", accountID: accountID, deviceID: deviceID, resolved: true, now: now)
            if job.kind == .libraryAudioAsset, let assetID = job.assetID,
               var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
               !entry.isAvailableOfflineOnWatch {
                entry.transportState = .failed
                entry.attemptCount += 1
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = WLREFailureCategory.fileTransport.rawValue
                entry.nextRetryDate = updated.nextRetryDate
                entry.updatedAt = now
                try? store.saveLedger(entry)
                window.recordFailure()
            }
        }

        // 2. Schedule due jobs in priority order: manifest first, then control,
        // then audio within the adaptive window and storage plan.
        jobs = store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)
        let due = jobs.filter { job in
            (job.state == .queued || job.state == .failed) && (job.nextRetryDate == nil || job.nextRetryDate! <= now)
        }.sorted { lhs, rhs in
            let lp = priority(lhs.kind), rp = priority(rhs.kind)
            if lp != rp { return lp < rp }
            return lhs.createdAt < rhs.createdAt
        }
        var outstandingFiles = jobs.filter { $0.state == .submitted && $0.sourceFilePath != nil }.count
        var outstandingBytes = WLREStorageMath.summingClamped(jobs.filter { $0.kind == .libraryAudioAsset && $0.state == .submitted }.map { $0.expectedByteCount ?? 0 })
        var storageBlockedNow = false

        var processedDue = 0
        for job in due {
            processedDue += 1
            if processedDue % 8 == 0 { await Task.yield() }
            if job.kind != .libraryAudioAsset {
                if (job.kind == .libraryManifest || job.kind == .libraryManifestPage),
                   let manifestID = job.manifestID, store.manifestCompletedAt(manifestID: manifestID) != nil {
                    // The watch already reported this revision committed.
                    var done = job
                    done.state = .completed
                    done.completedAt = now
                    done.updatedAt = now
                    done.nextRetryDate = nil
                    try? store.saveTransportJob(done)
                    continue
                }
                _ = await submit(job: job, now: now)
                continue
            }
            guard let assetID = job.assetID, var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID) else { continue }
            if entry.isAvailableOfflineOnWatch || !entry.eligibility.isEligible {
                var done = job
                done.state = .completed
                done.completedAt = now
                done.updatedAt = now
                try? store.saveTransportJob(done)
                store.releaseReservations(operationID: job.operationID)
                continue
            }
            guard entry.desiredRevision == root.libraryRevision else { continue }
            guard entry.preparationState == .prepared, let path = entry.sourceFilePath, FileManager.default.fileExists(atPath: path) else {
                entry.preparationState = .pending
                entry.transportState = .none
                entry.updatedAt = now
                try? store.saveLedger(entry)
                store.releaseReservations(operationID: job.operationID)
                store.deleteTransportJob(operationID: job.operationID)
                continue
            }
            let bytes = max(0, entry.expectedByteCount ?? Int64((try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))

            if case .waitForWindow = window.decide(outstandingFiles: outstandingFiles, outstandingBytes: outstandingBytes, nextByteCount: bytes, constrained: false) {
                continue
            }
            let reservedBySender = store.reservedBytes(accountID: accountID, deviceID: deviceID, now: now)
            let storageDecision = WLREStorageReservationPlanner.decide(reserving: bytes, watchReport: watchStorage, senderReservedBytes: reservedBySender)
            switch storageDecision {
            case .waitForStorage(let needed, let available):
                if entry.lastErrorCode != "storageBlocked" || job.state != .failed {
                    entry.transportState = .failed
                    entry.lastErrorDomain = "WLRE"
                    entry.lastErrorCode = "storageBlocked"
                    entry.attemptCount += 1
                    entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: .insufficientWatchStorage, attempts: entry.attemptCount, now: now, randomUnit: .random(in: 0...1))
                    entry.updatedAt = now
                    try? store.saveLedger(entry)
                    var blocked = job
                    blocked.state = .failed
                    blocked.lastErrorDomain = "WLRE"
                    blocked.lastErrorCode = "storageBlocked"
                    blocked.nextRetryDate = entry.nextRetryDate
                    blocked.updatedAt = now
                    try? store.saveTransportJob(blocked)
                    store.appendEvent(category: "storage", name: WLREEventName.recoveryInconsistencyDetected, assetID: entry.assetID, number: Double(needed), text: "storageBlocked:available=\(available.map(String.init) ?? "unknown")")
                }
                machine.apply(.storageBlocked)
                storageBlockedNow = true
                await requestStorageReportIfNeeded(now: now)
                continue
            case .capacityUnknown:
                // Unknown capacity is never treated as zero. Allow one probe
                // transfer while a fresh watch reading is requested.
                if outstandingFiles > 0 {
                    continue
                }
                await requestStorageReportIfNeeded(now: now)
            case .allow:
                break
            }

            let reservation = WLREStorageReservation(
                reservationID: UUID(),
                accountID: accountID,
                deviceID: deviceID,
                operationID: job.operationID,
                assetID: entry.assetID,
                assetVersion: entry.assetVersion,
                reservedBytes: bytes,
                state: "active",
                createdAt: now,
                expiresAt: now.addingTimeInterval(WLREConstants.reservationLifetime)
            )
            do {
                try store.createReservation(reservation)
            } catch {
                continue
            }
            let result = await submit(job: job, now: now)
            if result == .submitted {
                outstandingFiles += 1
                outstandingBytes = WLREStorageMath.addingClamped(outstandingBytes, bytes)
                entry.transportState = .submitted
                entry.nextRetryDate = nil
                entry.lastErrorDomain = nil
                entry.lastErrorCode = nil
                entry.updatedAt = now
                try? store.saveLedger(entry)
            }
        }
        if storageBlockedNow && completion.storageBlockedCount == 0 {
            // Completion report is recalculated in evaluateCompletion; nothing
            // else to do here.
        }
    }

    @discardableResult
    private func submit(job: WLRETransportJob, now: Date) async -> WLRETransportSubmissionResult {
        var updated = job
        do {
            let envelope = WLRETransportEnvelope(
                operationID: job.operationID,
                replicationSessionID: replicationSessionID,
                accountID: accountID,
                targetDeviceID: deviceID,
                manifestID: job.manifestID,
                assetID: job.assetID,
                assetVersion: job.assetVersion,
                payloadKind: job.kind,
                expectedByteCount: job.expectedByteCount,
                sha256: job.sha256,
                createdAt: now,
                pageIndex: job.pageIndex,
                pageCount: nil,
                payload: job.payloadData
            )
            if let path = job.sourceFilePath {
                let url = URL(fileURLWithPath: path)
                guard FileManager.default.fileExists(atPath: path) else {
                    throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: [NSLocalizedDescriptionKey: "The source file no longer exists."])
                }
                let fileExtension = url.pathExtension.isEmpty ? "bin" : url.pathExtension
                try await transport.sendFile(at: url, envelope: envelope, fileExtension: fileExtension)
                metrics.filesSubmitted += 1
                metrics.bytesSubmitted = WLREStorageMath.addingClamped(metrics.bytesSubmitted, job.expectedByteCount ?? 0)
            } else {
                try await transport.sendUserInfo(envelope)
                if job.kind == .libraryManifest {
                    // Replaceable aggregate summary: the latest manifest root is
                    // also mirrored as application context. Best effort only.
                    try? await transport.sendApplicationContext(envelope)
                }
            }
            updated.state = .submitted
            updated.submittedAt = now
            updated.updatedAt = now
            updated.attemptCount += 1
            updated.nextRetryDate = nil
            updated.lastErrorDomain = nil
            updated.lastErrorCode = nil
            try? store.saveTransportJob(updated)
            store.recordTransportAttempt(operationID: job.operationID, outcome: "submitted", at: now)
            store.appendEvent(
                category: "transport",
                name: WLREEventName.transportFileSubmitted,
                correlationID: job.manifestID?.uuidString,
                assetID: job.assetID,
                operationID: job.operationID.uuidString,
                number: job.expectedByteCount.map(Double.init)
            )
            if job.kind == .libraryManifestPage { metrics.pagesSent += 1 }
            return .submitted
        } catch {
            let (category, code) = WLREFailureClassifier.classify(error)
            updated.state = .failed
            updated.attemptCount += 1
            updated.submittedAt = nil
            updated.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: updated.attemptCount, now: now, randomUnit: .random(in: 0...1))
            updated.lastErrorDomain = "WLRE"
            updated.lastErrorCode = code
            updated.updatedAt = now
            try? store.saveTransportJob(updated)
            store.recordTransportAttempt(operationID: job.operationID, outcome: "failed", errorCode: code, at: now)
            store.releaseReservations(operationID: job.operationID)
            store.appendEvent(category: "transport", name: WLREEventName.transportFileFailed, assetID: job.assetID, operationID: job.operationID.uuidString, text: code)
            if job.kind == .libraryAudioAsset, let assetID = job.assetID,
               var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
               !entry.isAvailableOfflineOnWatch {
                entry.transportState = .failed
                entry.attemptCount += 1
                entry.lastErrorDomain = "WLRE"
                entry.lastErrorCode = code
                entry.nextRetryDate = updated.nextRetryDate
                entry.updatedAt = now
                try? store.saveLedger(entry)
                window.recordFailure()
            }
            metrics.recordFailure()
            return .failed(category, code)
        }
    }

    // MARK: - Completion

    private static func demoteMissingInventoryEntries(
        ledger: [WLREAssetLedgerEntry],
        inventory: [WLREInventoryEntry],
        digestMatches: Bool,
        now: Date
    ) -> [WLREAssetLedgerEntry] {
        guard digestMatches else { return ledger }
        let keys = Set(inventory.map { "\($0.assetID)|\($0.assetVersion)" })
        return ledger.map { entry in
            guard entry.isAvailableOfflineOnWatch, !keys.contains("\(entry.assetID)|\(entry.assetVersion)") else { return entry }
            var updated = entry
            updated.transportState = .none
            updated.verificationState = .none
            updated.installationState = .none
            updated.receivedByteCount = nil
            updated.verifiedSHA256 = nil
            updated.verifiedAt = nil
            updated.lastErrorDomain = "WLRE"
            updated.lastErrorCode = "missingFromWatchInventory"
            updated.nextRetryDate = nil
            updated.updatedAt = now
            return updated
        }
    }

    private func evaluateCompletion(root: WLREManifestRoot, discoveryComplete: Bool, now: Date) {
        let revision = root.libraryRevision
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        let inventory = store.inventoryEntries(accountID: accountID, deviceID: deviceID)
        let meta = store.inventoryMeta(accountID: accountID, deviceID: deviceID)
        let inventoryDigest = WLREReconciliationEngine.inventoryDigest(inventory)
        let manifestCompleted = store.manifestCompletedAt(manifestID: root.manifestID) != nil
        let digestMatches = manifestCompleted
            && meta?.digest == inventoryDigest
            && meta?.manifestID == root.manifestID
            && meta?.libraryRevision == revision
        var repaired = WLREReconciliationEngine.applyInventoryToLedger(ledger: ledger, inventory: inventory, inventoryDigestMatches: digestMatches, now: now)
        repaired = Self.demoteMissingInventoryEntries(ledger: repaired, inventory: inventory, digestMatches: digestMatches, now: now)
        let offlineConsistent = digestMatches
            && repaired.filter { $0.desiredRevision == revision && $0.isAvailableOfflineOnWatch }.count == inventory.count
        let blocked = repaired.filter {
            $0.desiredRevision == revision && $0.eligibility.isEligible && !$0.isAvailableOfflineOnWatch && $0.lastErrorCode == "storageBlocked"
        }.count
        let report = WLREReconciliationEngine.completionReport(
            manifestID: root.manifestID,
            libraryRevision: revision,
            discoveryComplete: discoveryComplete,
            manifestValidated: true,
            allPagesReceived: manifestCompleted,
            relationshipsCommitted: manifestCompleted,
            ledger: repaired,
            inventory: inventory,
            inventoryDigestMatches: digestMatches,
            offlineIndexConsistent: offlineConsistent,
            storageBlockedCount: blocked
        )
        completion = report
        if report.barrierPassed {
            if store.value(forKey: Keys.lastSuccessfulManifest) != root.manifestID.uuidString {
                store.setValue(root.manifestID.uuidString, forKey: Keys.lastSuccessfulManifest)
                store.setValue(String(now.timeIntervalSince1970), forKey: Keys.lastSuccessfulAt)
                store.appendEvent(
                    category: "completion",
                    name: WLREEventName.libraryCompletionConfirmed,
                    correlationID: root.manifestID.uuidString,
                    number: Double(report.verifiedCount)
                )
            }
            _ = machine.apply(.completionConfirmed)
        }
    }

    // MARK: - Controls

    private func enqueueControlJob(_ action: WLREControlMessage.Action, manifestID: UUID?, now: Date) {
        guard let payload = try? WLRECodec.encode(WLREControlMessage(action: action, manifestID: manifestID, issuedAt: now)) else { return }
        let job = WLRETransportJob(
            replicationSessionID: replicationSessionID,
            accountID: accountID,
            targetDeviceID: deviceID,
            manifestID: manifestID,
            kind: .libraryControl,
            payloadData: payload,
            expectedByteCount: Int64(payload.count)
        )
        try? store.saveTransportJob(job)
        store.appendEvent(category: "control", name: WLREEventName.transportJobPersisted, operationID: job.operationID.uuidString, text: action.rawValue)
    }

    /// Sends a control action and attempts an immediate pump.
    func requestControl(_ action: WLREControlMessage.Action, sessionActivated: Bool) async {
        let now = Date()
        let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID)
        enqueueControlJob(action, manifestID: root?.manifestID, now: now)
        if sessionActivated, let root {
            await pumpTransport(root: root, now: now)
        }
    }

    /// Pause: stop submitting, cancel queued system file transfers, keep every
    /// verified download and the whole desired state.
    func cancelOutstandingForPause() async {
        let now = Date()
        let jobs = store.fetchTransportJobs(accountID: accountID, deviceID: deviceID)
        let submitIDs = Set(jobs.filter { $0.kind == .libraryAudioAsset && $0.state == .submitted }.map(\.operationID))
        await transport.cancelFileTransfers(operationIDs: submitIDs)
        for var job in jobs where job.state == .submitted && job.kind != .libraryControl {
            job.state = .queued
            job.submittedAt = nil
            job.updatedAt = now
            try? store.saveTransportJob(job)
            store.releaseReservations(operationID: job.operationID)
            if job.kind == .libraryAudioAsset, let assetID = job.assetID,
               var entry = store.fetchLedger(accountID: accountID, deviceID: deviceID, assetID: assetID),
               !entry.isAvailableOfflineOnWatch {
                entry.transportState = .queued
                entry.updatedAt = now
                try? store.saveLedger(entry)
            }
        }
        machine.apply(.paused)
        persistSession()
        store.appendEvent(category: "control", name: WLREEventName.controlApplied, text: "pause")
    }

    /// Remove Downloaded Music: durable control to the watch, ledger reset and
    /// suppression of automatic re-download until the library changes or the
    /// user chooses Download Now. The preference itself is not changed.
    func beginRemoveDownloadedMusic(sessionActivated: Bool) async {
        let now = Date()
        let revision = store.intValue(forKey: Keys.revision) ?? 0
        let root = store.latestManifestRoot(accountID: accountID, deviceID: deviceID)
        enqueueControlJob(.removeDownloadedMusic, manifestID: root?.manifestID, now: now)
        if sessionActivated, let root {
            await pumpTransport(root: root, now: now)
        }
        store.setInt(revision, forKey: Keys.suppressedRevision)
        // The watch's confirmation resets the ledger; also make the intent
        // durable locally so a lost confirmation is reconciled by inventory.
        store.appendEvent(category: "control", name: WLREEventName.controlApplied, text: "removeDownloadedMusic")
    }

    func clearSuppressionForDownloadNow() {
        store.setValue(nil, forKey: Keys.suppressedRevision)
    }

    #if DEBUG
    /// Debug-only diagnostics action: pretend the watch capacity reading is
    /// unknown. The engine must not treat unknown capacity as zero bytes.
    func debugSimulateUnknownStorage() {
        let report = WLREStorageReport(state: .unknown, measuredAt: Date())
        watchStorage = report
        if let text = try? WLRECodec.encodeString(report) {
            store.setValue(text, forKey: Keys.watchStorageReport)
        }
    }
    #endif

    /// Retry Failed Downloads: clears backoff timers on every eligible asset
    /// that is not yet offline. Attempt counters stay for diagnostics.
    func clearRetryBackoff() async {
        let revision = store.intValue(forKey: Keys.revision) ?? 0
        let ledger = store.fetchLedger(accountID: accountID, deviceID: deviceID)
        let now = Date()
        for var entry in ledger where entry.desiredRevision == revision && entry.eligibility.isEligible && entry.nextRetryDate != nil {
            entry.nextRetryDate = nil
            entry.updatedAt = now
            try? store.saveLedger(entry)
        }
        for var job in store.fetchTransportJobs(accountID: accountID, deviceID: deviceID) where job.kind == .libraryAudioAsset && job.state == .failed && job.nextRetryDate != nil {
            job.nextRetryDate = nil
            job.state = .queued
            job.updatedAt = now
            try? store.saveTransportJob(job)
        }
        store.appendEvent(category: "control", name: WLREEventName.controlApplied, text: "retryFailed")
    }

    // MARK: - Throttled requests

    private func requestStorageReportIfNeeded(now: Date) async {
        let last = store.value(forKey: Keys.lastStorageRequestAt).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
        if let last, now.timeIntervalSince(last) < 120 { return }
        store.setValue(String(now.timeIntervalSince1970), forKey: Keys.lastStorageRequestAt)
        enqueueControlJob(.reportStorage, manifestID: nil, now: now)
    }

    private func requestInventoryRefreshIfNeeded(now: Date, force: Bool) async {
        let last = store.value(forKey: Keys.lastInventoryRequestAt).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
        if !force, let last, now.timeIntervalSince(last) < 120 { return }
        store.setValue(String(now.timeIntervalSince1970), forKey: Keys.lastInventoryRequestAt)
        enqueueControlJob(.refreshInventory, manifestID: nil, now: now)
    }
}

enum WLREErrorCode {
    static let unsupportedFormat = 20
}

enum WLREFilesFormat {
    static let supported: Set<String> = ["m4a", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf", "mp4"]

    static func normalized(_ raw: String) -> String {
        let cleaned = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if cleaned == "aif" || cleaned == "aiff" { return "aiff" }
        if cleaned == "m4a" || cleaned == "mp4" || cleaned == "aac" { return cleaned }
        return cleaned.isEmpty ? "m4a" : cleaned
    }

    static func isSupported(_ value: String) -> Bool {
        let normalized = normalized(value)
        return supported.contains(normalized) || supported.contains(value.lowercased())
    }
}
