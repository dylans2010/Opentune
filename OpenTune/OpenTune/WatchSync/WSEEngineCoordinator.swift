import Combine
import Foundation
import Observation
import OpenTuneCore
import OSLog
import UIKit

/// In-flight paged bootstrap. One page is sent at a time and the next page
/// waits for the watch's acknowledgement, so stream requests always have a
/// clear, small path through the transport.
private struct WSEActivePagedSync {
    let syncID: String
    let snapshot: WSESongLibrarySnapshot
    let pages: [[WSESongRecord]]
    var nextPageIndex: Int
    var awaitingPageIndex: Int?
    var lastSentAt: Date
    let createdAt: Date
}

/// The iPhone-side WatchSyncEngine coordinator. One authoritative snapshot
/// with revisions, a persistent change journal, a persistent transfer queue,
/// six-digit pairing, compressed snapshot bootstrap, incremental deltas,
/// bidirectional mutations, recovery and diagnostics.
@MainActor
@Observable
final class WSEEngineCoordinator {
    static let shared = WSEEngineCoordinator()

    // MARK: Published state

    let pairing: WSEPairingManager
    private(set) var state: WSEPersistedState
    private(set) var authoritativeSnapshot: WSESongLibrarySnapshot?
    private(set) var lastError: String?
    private(set) var healthReport = WSEHealthReport()
    private(set) var faults = WSEFaultInjection()
    private(set) var lastBackgroundAt: Date?
    /// Latest playback state reported by the paired watch while it plays locally.
    private(set) var watchPlaybackSnapshot: LCWPlaybackSnapshot?

    @ObservationIgnored let session = WSESessionManager.shared
    @ObservationIgnored let execution = WSEExecutionCoordinator.shared
    @ObservationIgnored let artwork = WSEArtworkManager.shared
    @ObservationIgnored let precomputed = WSEPrecomputedSnapshotManager.shared
    @ObservationIgnored let store: WSEEngineStore
    @ObservationIgnored private let storeWriter: WSEStoreWriter
    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.sync")
    @ObservationIgnored private var library: Library?
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var accountID: String?
    @ObservationIgnored private var accountScope: String
    @ObservationIgnored private var knownDeviceIDs: Set<String> = []
    @ObservationIgnored private var replayGuard = WSEReplayGuard()
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var retryTasks: [String: Task<Void, Never>] = [:]
    /// Automatic recovery timer. Sync never stops on its own; only an explicit
    /// watch unlink ends it.
    @ObservationIgnored private var reconcileRetryTask: Task<Void, Never>?
    @ObservationIgnored private var inFlightChecksums: Set<String> = []
    @ObservationIgnored private var suppressingLibraryChanges = false
    /// A short window after applying watch mutations where the library's
    /// change notifications must not schedule a full authoritative rebuild.
    @ObservationIgnored private var suppressLibraryChangeSchedulingUntil = Date.distantPast
    @ObservationIgnored private var pagedDeferredLibraryChange = false
    @ObservationIgnored private var performance = WSEPerformanceMonitor()
    @ObservationIgnored private var fileObserver: NSObjectProtocol?
    @ObservationIgnored private var sessionObserver: NSObjectProtocol?
    @ObservationIgnored private var lastAutomaticChallengeAt: Date?
    @ObservationIgnored private var activeSnapshotID: String?
    /// True from `startBootstrap` until `finishPreparingSnapshot` resolves —
    /// covers the build window before queue tasks exist.
    @ObservationIgnored private var bootstrapInFlight = false
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private weak var player: Player?
    @ObservationIgnored private var playbackCancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var playbackRevision: Int64 = 0
    @ObservationIgnored private var queueRevision: Int64 = 0
    @ObservationIgnored private var lastPlaybackSignature = ""
    @ObservationIgnored private var lastQueueSignature = ""
    @ObservationIgnored private var fullLibraryRequested: Set<String> = []
    /// Paged bootstrap for large libraries (play first, sync later).
    @ObservationIgnored private var activePagedSync: WSEActivePagedSync?
    @ObservationIgnored private var pagedPageRetryTask: Task<Void, Never>?
    /// While this date is in the future, library pages wait so a live stream
    /// request is answered first.
    @ObservationIgnored private var streamPriorityUntil = Date.distantPast

    /// True while Independent Playback is set to Download to Watch: every
    /// library song is downloaded to the iPhone when needed and copied to the
    /// watch, continuing in the background while the watch sleeps.
    private var downloadsFullLibrary: Bool {
        state.preferences.playbackMode == .independent
            && (state.preferences.automatic.downloadFullLibrary ?? false)
    }

    private init() {
        let store = WSEEngineStore()
        store.prepare()
        self.store = store
        self.storeWriter = WSEStoreWriter(store: store)
        let loaded = store.load(WSEPersistedState.self, from: store.stateURL) ?? WSEPersistedState()
        self.state = loaded
        let fallbackScope = WSESecurity.sha256Hex("wse-local|\(WSEKeychain.installationID)")
        self.accountScope = loaded.syncStatus.state.isPairedState ? fallbackScope : fallbackScope
        self.pairing = WSEPairingManager(store: store, accountScope: fallbackScope)
        self.authoritativeSnapshot = store.load(WSESongLibrarySnapshot.self, from: store.libraryURL)
        self.pairing.onPaired = { [weak self] credential, approval, grantID, device in
            self?.completePairing(credential: credential, approval: approval, grantID: grantID, localDevice: device)
        }
    }

    // MARK: Derived

    var isPaired: Bool { pairing.isPaired }
    var syncState: WSESyncState { state.syncStatus.state }
    var watchState: WSEDeviceState? { state.watchState }
    var pairedWatch: WSEDeviceIdentity? { pairing.pairedWatch }
    var libraryRevision: Int64 { authoritativeSnapshot?.revision ?? state.syncStatus.libraryRevision }
    var watchRevision: Int64 { state.watchState?.watchRevision ?? state.syncStatus.watchRevision }
    var importedSongCount: Int { state.watchState?.importedSongCount ?? 0 }
    var importedPlaylistCount: Int { state.watchState?.importedPlaylistCount ?? 0 }
    var pendingChangeCount: Int { state.journal.latestRevision > (state.watchState?.watchRevision ?? 0) ? Int(max(0, state.journal.latestRevision - (state.watchState?.watchRevision ?? 0))) : 0 }
    var transferProgress: WSETransferProgress { state.queue.progress() }
    var transferFraction: Double? { transferProgress.fraction }
    var lastSyncAt: Date? { state.syncStatus.lastSyncAt }
    var songCount: Int { authoritativeSnapshot?.songs.count ?? 0 }
    var playlistCount: Int { authoritativeSnapshot?.playlists.count ?? 0 }
    var artworkCacheBytes: Int64 { artwork.totalBytes }
    var downloadedAudioTasks: [WSETransferTask] {
        state.queue.tasks.filter { $0.kind == .audio }.sorted { $0.createdAt > $1.createdAt }
    }
    var detailMessage: String {
        if let lastError { return lastError }
        if let error = state.syncStatus.lastError { return error }
        if let error = pairing.errorMessage { return error }
        return state.syncStatus.state.title
    }

    // MARK: Startup

    /// Starts the engine. Cheap: session activation, persisted state restore
    /// and re-issuing queued transfers. All heavy work runs on demand.
    func start(library: Library) {
        if self.library !== library {
            self.library = library
            subscribeLibraryChanges(library)
        }
        guard !started else {
            reconcileOutstandingOnLaunch()
            return
        }
        started = true
        store.prepare()
        session.configureIncomingDirectory(store.inboxURL)
        session.setHandlers(
            wse: { [weak self] envelope in self?.handleWSE(envelope) },
            lcw: { [weak self] envelope in self?.handleLegacyLCW(envelope) },
            incomingFile: { [weak self] url in self?.handleIncomingFile(url) }
        )
        session.activateIfNeeded()
        execution.start()
        execution.onCheckpointBeforeBackground = { [weak self] in self?.persist() }
        execution.onBackgroundTransition = { [weak self] in self?.handleBackgroundTransition() }
        execution.onInactiveTransition = { [weak self] in self?.persist() }
        execution.onForegroundOpportunity = { [weak self] in self?.handleForegroundOpportunity() }
        fileObserver = NotificationCenter.default.addObserver(forName: .wseFileTransferFailed, object: nil, queue: .main) { [weak self] note in
            let transferID = note.userInfo?["transferID"] as? String ?? ""
            let message = note.userInfo?["error"] as? String ?? "Transfer failed."
            Task { @MainActor in self?.handleTransferFailure(transferID: transferID, message: message) }
        }
        pairing.migrateLegacyIfNeeded(accountID: accountID)
        refreshKnownDevices()
        updateCountsIfNeeded()
        reconcileOutstandingOnLaunch()
        if pairing.isPaired {
            sendHello()
            // Keep a compressed snapshot warm so a major snapshot never waits
            // on encode + compress. Large libraries use paging instead.
            if let snapshot = authoritativeSnapshot, !pagedSyncRequired(snapshot) {
                precomputed.prepare(snapshot: snapshot, accountScope: accountScope)
            }
            if state.queue.pendingCount > 0 || authoritativeSnapshot != nil {
                pumpQueue()
            }
        }
        sessionObserver = NotificationCenter.default.addObserver(forName: .wseSessionStateChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.syncToAvailableWatches() }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            self?.syncToAvailableWatches()
        }
    }

    /// Automatic Watch Sync: runs on app start, on foreground and when a
    /// paired watch becomes reachable. Syncs every available paired watch
    /// without a code. When no relationship exists yet, sends an internal
    /// challenge and lets the watch confirm it automatically.
    func syncToAvailableWatches() {
        guard state.preferences.automatic.automaticEnabled else { return }
        if pairing.isPaired {
            clearError()
            _ = syncAuthoritativeFromLibrary(send: true)
            sendHello()
            reconcileFromWatch()
            enqueueOfflineAudioIfNeeded()
            pumpQueue()
            refreshHealthReport()
            WSESyncScheduler.shared.scheduleNextIfNeeded()
            log("sync", "availableWatch")
            return
        }
        guard session.activation == .active, session.isWatchPaired else { return }
        let code: String
        if pairing.isAwaitingResponse, let active = pairing.confirmationCode {
            code = active
        } else {
            code = generatePairingCode()
        }
        sendAutomaticPairingChallenge(code: code)
    }

    private func sendAutomaticPairingChallenge(code: String) {
        guard !pairing.isPaired, let expires = pairing.codeExpiresAt else { return }
        if let last = lastAutomaticChallengeAt, Date().timeIntervalSince(last) < 1.5 { return }
        let local = WSELocalDevice.identity(role: .iPhone)
        let body = WSEPairingChallenge(
            sessionID: "auto-\(UUID().uuidString)",
            confirmationCode: code,
            responderDeviceID: local.installationID,
            expiresAt: expires,
            device: local,
            capabilities: WSELocalDevice.capabilities()
        )
        guard let envelope = try? WSEEnvelope(
            type: .pairingChallenge,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: nil,
            expiresAt: expires,
            requiresAcknowledgement: true,
            body: body
        ) else { return }
        do {
            try session.sendUserInfo(envelope)
            lastAutomaticChallengeAt = Date()
            log("pairing", "automaticChallengeSent")
        } catch {
            logger.debug("automatic pairing challenge queued: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Called by the Listenify Connect screen with the signed-in account.
    func setAccountID(_ id: String?) {
        accountID = id
        let bridge = LCWAccountBridge.shared
        let scope = bridge.accountScope(accountID: id)
            ?? WSESecurity.sha256Hex("wse-local|\(WSEKeychain.installationID)")
        // Once paired, every sync payload must keep the scope the watch
        // approved at pairing time. If the signed-in account changes later,
        // rebuilding snapshots or stamping envelopes with the new scope makes
        // the watch reject them (accountMismatch) and sync can never recover.
        // The pairing manager still tracks the live scope for future pairings.
        accountScope = pairing.credential?.accountScope ?? scope
        pairing.setAccountScope(scope)
        pairing.migrateLegacyIfNeeded(accountID: id)
        refreshKnownDevices()
        WLRECoordinator.shared.accountDidChange()
    }

    private func refreshKnownDevices() {
        knownDeviceIDs = [WSEKeychain.installationID]
        if let peer = pairing.credential?.peerDeviceID { knownDeviceIDs.insert(peer) }
    }

    private func updateCountsIfNeeded() {
        if authoritativeSnapshot == nil, let library {
            let seed = WSELibraryBridge.snapshot(from: library, revision: 0)
            state.syncStatus.libraryRevision = max(state.syncStatus.libraryRevision, seed.revision)
        }
    }

    private func subscribeLibraryChanges(_ library: Library) {
        cancellables.removeAll()
        library.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self,
                          Date() >= self.suppressLibraryChangeSchedulingUntil,
                          !self.suppressingLibraryChanges else { return }
                    self.scheduleLibraryChangeCheck()
                }
            }
            .store(in: &cancellables)
    }

    private func scheduleLibraryChangeCheck() {
        guard pairing.isPaired,
              Date() >= suppressLibraryChangeSchedulingUntil,
              !suppressingLibraryChanges else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.handleLibraryChanged() }
        }
    }

    // MARK: Persistence

    private func persist() {
        // Encoding the sync state (large change journal and transfer queue) can
        // take seconds. Never do it on the main actor: scene-update and exit
        // watchdogs killed the app at launch. The writer coalesces bursts and
        // saves the latest state on a background serial queue.
        storeWriter.submitState(state)
    }

    private func updateState(_ event: WSESyncEvent, fallback: WSESyncState? = nil) {
        if state.syncStatus.apply(event) {
            state.syncStatus.updatedAt = Date()
        } else if let fallback {
            state.syncStatus.state = fallback
            state.syncStatus.updatedAt = Date()
        }
        log("state", state.syncStatus.state.rawValue)
        persist()
    }

    private func log(_ category: String, _ name: String, number: Double? = nil, text: String? = nil) {
        state.eventLog.log(category, name, number: number, text: text)
    }

    private func fail(_ error: Error, stage: String) {
        let message = error.localizedDescription
        lastError = message
        state.syncStatus.lastError = message
        log("error", stage, text: String(message.prefix(40)))
        logger.error("\(stage, privacy: .public): \(message, privacy: .public)")
    }

    private func clearError() {
        lastError = nil
        state.syncStatus.lastError = nil
    }

    // MARK: App lifecycle / execution

    private func handleBackgroundTransition() {
        lastBackgroundAt = Date()
        persist()
        execution.releaseAllForegroundSync()
        log("lifecycle", "background")
        if downloadsFullLibrary {
            enqueueOfflineAudioIfNeeded()
            pumpQueue()
        }
    }

    private func handleForegroundOpportunity() {
        log("lifecycle", "foreground")
        guard pairing.isPaired else { return }
        reconcileOutstandingOnLaunch()
        enqueueOfflineAudioIfNeeded()
        if state.queue.pendingCount > 0 {
            pumpQueue()
        }
        scheduleRetriesForPendingTasks()
        refreshHealthReport()
    }

    private func reconcileOutstandingOnLaunch() {
        let outstanding = session.outstandingTransferIDs
        for task in state.queue.tasks where task.state == .transferring && !outstanding.contains(task.transferID) {
            // The system no longer holds the transfer and no receipt arrived.
            // Mark pending again so it is retried with backoff rather than lost.
            state.queue.update(transferID: task.transferID) { item in
                item.state = .pending
                item.attempts += 1
                item.failure = "Transfer interrupted"
                item.nextAttemptAt = Date().addingTimeInterval(2)
            }
        }
        for task in state.queue.tasks where outstanding.contains(task.transferID) && (task.state == .pending || task.state == .queued) {
            state.queue.update(transferID: task.transferID) { $0.state = .transferring }
        }
        // WCSession keeps every queued file until the peer takes it, in strict
        // FIFO order. Transfers left over from earlier runs — thousands of
        // stale audio files were observed on a real device — sit in front of
        // new work and can starve a ~100 KB snapshot indefinitely. Drop any
        // outstanding transfer our persisted queue no longer owns.
        let liveIDs = Set(state.queue.tasks
            .filter { $0.state == .pending || $0.state == .queued || $0.state == .transferring || $0.state == .awaitingAck }
            .map(\.transferID))
        let stale = session.cancelFileTransfers { transferID, _ in
            guard let transferID else { return true }
            return !liveIDs.contains(transferID)
        }
        deliberatelyCancelledTransferIDs.formUnion(stale)
        if !stale.isEmpty {
            log("transfer", "prunedStaleFileTransfers", number: Double(stale.count))
        }
        prioritizeSnapshotTransfers()
        persist()
    }

    // MARK: Pairing

    @discardableResult
    func generatePairingCode() -> String {
        clearError()
        updateState(.beginPairing, fallback: .awaitingPairing)
        // Start snapshot preparation before the user finishes typing the code
        // so the bootstrap path only has to materialize segments.
        if authoritativeSnapshot == nil {
            _ = syncAuthoritativeFromLibrary(send: false)
        }
        if let snapshot = authoritativeSnapshot, !pagedSyncRequired(snapshot) {
            precomputed.prepare(snapshot: snapshot, accountScope: accountScope)
        }
        let code = pairing.generateCode()
        refreshHealthReport()
        return code
    }

    func cancelPairing() {
        pairing.cancelSetup()
        if !pairing.isPaired {
            state.syncStatus.state = .unpaired
            state.syncStatus.updatedAt = Date()
            persist()
        }
        refreshHealthReport()
    }

    private func completePairing(credential: WSEPairingCredential, approval: WSEPairingApproval, grantID: String, localDevice: WSEDeviceIdentity) {
        refreshKnownDevices()
        let peerID = credential.peerDeviceID
        do {
            let approvalEnvelope = try WSEEnvelope(
                type: .pairingApproved,
                originDeviceID: localDevice.installationID,
                destinationDeviceID: peerID,
                accountScope: approval.accountScope,
                requiresAcknowledgement: true,
                body: approval
            )
            try session.sendUserInfo(approvalEnvelope)
        } catch {
            fail(error, stage: "send pairing approval")
        }
        sendAuthorizationGrant(watchInstallationID: peerID, grantID: grantID)
        sendSettings()
        clearError()
        updateState(.pairingApproved, fallback: .paired)
        state.syncStatus.lastError = nil
        persist()
        syncAuthoritativeFromLibrary(send: false)
        if let snapshot = authoritativeSnapshot, !pagedSyncRequired(snapshot) {
            precomputed.prepare(snapshot: snapshot, accountScope: accountScope)
        }
        startBootstrap(reason: "pairing")
        WSESyncScheduler.shared.scheduleNextIfNeeded()
        // Automatic Download Library (WLRE) starts as soon as pairing is authorized.
        WLRECoordinator.shared.pairingDidComplete()
    }

    /// Sends the legacy LCW authorization grant the watch authorization manager
    /// expects (short-lived, account-scoped, hashed account reference).
    private func sendAuthorizationGrant(watchInstallationID: String, grantID: String) {
        let bridge = LCWAccountBridge.shared
        let issuedAt = Date()
        let grant: LCWAuthorizationGrant
        if let minted = try? bridge.makeGrant(accountID: accountID, watchInstallationID: watchInstallationID) {
            grant = LCWAuthorizationGrant(
                id: minted.id,
                watchInstallationID: minted.watchInstallationID,
                accountScope: minted.accountScope,
                scopes: minted.scopes,
                issuedAt: minted.issuedAt,
                expiresAt: minted.expiresAt
            )
        } else {
            grant = LCWAuthorizationGrant(
                id: grantID,
                watchInstallationID: watchInstallationID,
                accountScope: accountScope,
                scopes: ["watch.library.read", "watch.playback.control", "watch.lyrics.read", "watch.transfer.receive"],
                issuedAt: issuedAt,
                expiresAt: issuedAt.addingTimeInterval(60 * 60 * 24 * 365 * 100)
            )
        }
        guard let envelope = try? LCWEnvelope(
            type: .authorizationGrant,
            originInstallationID: WSEKeychain.installationID,
            destinationInstallationID: watchInstallationID,
            accountScope: grant.accountScope,
            requiresAcknowledgement: true,
            body: grant
        ) else { return }
        if let dictionary = try? LCWCodec.dictionary(for: envelope) {
            try? session.sendRawUserInfo(dictionary)
        }
    }

    func unpair() {
        let previous = pairing.revoke()
        if let previous {
            let removal = WSEDeviceRemovalBody(installationID: previous.peerDeviceID, removeLocalData: true, revokedGrantID: previous.grantID)
            if let envelope = try? WSEEnvelope(
                type: .deviceRemoval,
                originDeviceID: WSEKeychain.installationID,
                destinationDeviceID: previous.peerDeviceID,
                accountScope: previous.accountScope,
                requiresAcknowledgement: true,
                body: removal
            ) {
                try? session.sendUserInfo(envelope)
            }
            if let legacy = try? LCWEnvelope(
                type: .deviceRemoval,
                originInstallationID: WSEKeychain.installationID,
                destinationInstallationID: previous.peerDeviceID,
                accountScope: previous.accountScope,
                requiresAcknowledgement: true,
                body: LCWDeviceRemovalBody(installationID: previous.peerDeviceID, removeLocalData: true, revokedGrantID: previous.grantID)
            ), let dictionary = try? LCWCodec.dictionary(for: legacy) {
                try? session.sendRawUserInfo(dictionary)
            }
            if let revocation = try? LCWEnvelope(
                type: .deviceRevocation,
                originInstallationID: WSEKeychain.installationID,
                destinationInstallationID: previous.peerDeviceID,
                accountScope: previous.accountScope,
                requiresAcknowledgement: true,
                body: LCWDeviceRemovalBody(installationID: previous.peerDeviceID, removeLocalData: true, revokedGrantID: previous.grantID)
            ), let dictionary = try? LCWCodec.dictionary(for: revocation) {
                try? session.sendRawUserInfo(dictionary)
            }
        }
        for task in state.queue.tasks where task.state != .complete {
            state.queue.cancel(transferID: task.transferID)
        }
        state.queue.removeCompleted(olderThan: Date().addingTimeInterval(60))
        state.watchState = nil
        state.journal = WSEChangeJournal()
        state.syncStatus = WSESyncStatusRecord(state: .unpaired)
        state.preferences = LCWSyncPreferences()
        reconcileRetryTask?.cancel()
        reconcileRetryTask = nil
        activeSnapshotID = nil
        bootstrapInFlight = false
        pagedPageRetryTask?.cancel()
        pagedPageRetryTask = nil
        activePagedSync = nil
        execution.releaseAllForegroundSync()
        clearError()
        persist()
        refreshHealthReport()
        WSESyncScheduler.shared.cancel()
        WLRECoordinator.shared.accountDidChange()
        log("pairing", "revoked")
    }

    // MARK: Library snapshot (authoritative)

    /// Rebuilds the authoritative snapshot from the real library. If content
    /// changed it bumps the revision, appends changes to the journal and sends
    /// a delta to the watch.
    @discardableResult
    private func syncAuthoritativeFromLibrary(send: Bool = true) -> WSESongLibrarySnapshot? {
        guard let library else { return authoritativeSnapshot }
        let placeholderRevision = max(authoritativeSnapshot?.revision ?? 0, state.journal.latestRevision)
        let fresh = WSELibraryBridge.snapshot(from: library, revision: placeholderRevision)
        guard var current = authoritativeSnapshot else {
            var seeded = fresh
            let baseRevision = max(1, state.journal.latestRevision)
            seeded.revision = baseRevision
            authoritativeSnapshot = seeded
            state.syncStatus.libraryRevision = baseRevision
            storeWriter.submitLibrary(seeded)
            persist()
            return seeded
        }
        var comparableCurrent = current
        comparableCurrent.revision = fresh.revision
        comparableCurrent.generatedAt = fresh.generatedAt
        if comparableCurrent == fresh {
            return current
        }
        let baseRevision = max(current.revision, state.journal.latestRevision)
        let nextRevision = baseRevision + 1
        let changes = WSEDeltaEngine.diff(
            from: current,
            to: fresh,
            sourceDeviceID: WSEKeychain.installationID,
            accountScope: accountScope,
            baseRevision: baseRevision,
            logicalClock: state.logicalClock
        )
        guard !changes.isEmpty else {
            current.generatedAt = fresh.generatedAt
            authoritativeSnapshot = current
            return current
        }
        state.logicalClock += 1
        var revisioned: [WSEChangeRecord] = []
        for var change in changes {
            change.revision = nextRevision
            change.logicalClock = state.logicalClock
            revisioned.append(change)
        }
        var updated = fresh
        updated.revision = nextRevision
        current = updated
        authoritativeSnapshot = current
        state.journal.append(contentsOf: revisioned)
        state.syncStatus.libraryRevision = nextRevision
        storeWriter.submitLibrary(current)
        persist()
        log("library", "diff", number: Double(revisioned.count))
        if send, pairing.isPaired {
            sendDelta(WSELibraryDelta(baseRevision: baseRevision, targetRevision: nextRevision, changes: revisioned))
            if state.syncStatus.state == .synchronized || state.syncStatus.state == .paired {
                updateState(.changesApplied, fallback: .synchronized)
            }
        }
        return current
    }

    private func handleLibraryChanged() {
        guard pairing.isPaired, !suppressingLibraryChanges, authoritativeSnapshot != nil else { return }
        if activePagedSync != nil {
            // Play first, sync later: a full authoritative rebuild is expensive
            // on a large library, so do it after the pages finish.
            pagedDeferredLibraryChange = true
            return
        }
        let previousRevision = state.syncStatus.libraryRevision
        guard let snapshot = syncAuthoritativeFromLibrary(send: true) else { return }
        if state.preferences.automatic.downloadNewEligibleMusic || downloadsFullLibrary {
            enqueueOfflineAudioIfNeeded()
        }
        if snapshot.revision > previousRevision {
            // A delta is now in flight (or queued behind paged bootstrap);
            // the watch confirms via deltaAck/stateReport.
            if activePagedSync == nil, state.syncStatus.state == .synchronized || state.syncStatus.state == .paired {
                updateState(.changesApplied, fallback: .synchronized)
            }
            // Revision changed: rebuild the precomputed payload in the
            // background so the next bootstrap is already prepared.
            if !pagedSyncRequired(snapshot) {
                precomputed.prepare(snapshot: snapshot, accountScope: accountScope)
            }
        }
        refreshHealthReport()
    }

    // MARK: Bootstrap

    func rebuildWatchLibrary() {
        guard pairing.isPaired, library != nil else { return }
        _ = syncAuthoritativeFromLibrary(send: false)
        if let snapshot = authoritativeSnapshot, !pagedSyncRequired(snapshot) {
            precomputed.prepare(snapshot: snapshot, accountScope: accountScope)
        }
        startBootstrap(reason: "rebuild")
    }

    private func startBootstrap(reason: String) {
        guard let credential = pairing.credential, let snapshot = authoritativeSnapshot ?? syncAuthoritativeFromLibrary(send: false) else { return }
        if pagedSyncRequired(snapshot) {
            startPagedBootstrap(snapshot: snapshot, credential: credential, reason: reason)
            return
        }
        let snapshotID = UUID().uuidString
        activeSnapshotID = snapshotID
        bootstrapInFlight = true
        updateState(.bootstrapStarted, fallback: .preparingSnapshot)
        log("bootstrap", "started")
        execution.retainForegroundSync(id: "bootstrap-\(snapshotID)")
        let store = self.store
        let precomputedManager = precomputed
        let sourceDevice = WSEKeychain.installationID
        let destinationDevice = credential.peerDeviceID
        let scope = accountScope
        let started = Date()
        let capabilities = WSELocalDevice.capabilities()
        let capabilityTags = [
            "protocol:\(capabilities.protocolVersion)",
            "schema:\(capabilities.schemaVersion)",
            "compression:\(WSECompressionAlgorithm.lzfse.rawValue)",
        ]

        Task.detached(priority: .userInitiated) { [weak self] in
            var prepared: Result<WSEPreparedSnapshot, Error>
            var usedPrecomputed = false
            // Fast path: a payload prepared before pairing only needs segment
            // bookkeeping — no JSON encode, no compression.
            if let bundle = precomputedManager.materializeBundle(
                snapshot: snapshot,
                accountScope: scope,
                sourceDeviceID: sourceDevice,
                destinationDeviceID: destinationDevice,
                snapshotID: snapshotID,
                capabilityTags: capabilityTags
            ) {
                usedPrecomputed = true
                do {
                    let directory = store.snapshotDirectory(snapshotID: snapshotID)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    var files: [URL] = []
                    for segment in bundle.segments {
                        let url = store.segmentURL(snapshotID: snapshotID, index: segment.index)
                        try segment.data.write(to: url, options: .atomic)
                        files.append(url)
                    }
                    prepared = .success(WSEPreparedSnapshot(
                        prototype: bundle.manifest,
                        segments: bundle.segments.map(\.manifest),
                        files: files,
                        compressedBytes: Int64(bundle.compressedData.count)
                    ))
                } catch {
                    prepared = .failure(error)
                }
            } else {
                do {
                    let bundle = try WSESnapshotBuilder.build(
                        snapshot: snapshot,
                        accountScope: scope,
                        sourceDeviceID: sourceDevice,
                        destinationDeviceID: destinationDevice,
                        compression: .lzfse,
                        segmentBytes: WSEConstants.snapshotSegmentBytes,
                        snapshotID: snapshotID,
                        capabilities: capabilityTags
                    )
                    let directory = store.snapshotDirectory(snapshotID: snapshotID)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    var files: [URL] = []
                    for segment in bundle.segments {
                        let url = store.segmentURL(snapshotID: snapshotID, index: segment.index)
                        try segment.data.write(to: url, options: .atomic)
                        files.append(url)
                    }
                    prepared = .success(WSEPreparedSnapshot(
                        prototype: bundle.manifest,
                        segments: bundle.segments.map(\.manifest),
                        files: files,
                        compressedBytes: Int64(bundle.compressedData.count)
                    ))
                } catch {
                    prepared = .failure(error)
                }
            }
            let elapsed = Date().timeIntervalSince(started)
            await MainActor.run {
                self?.finishPreparingSnapshot(prepared, snapshotID: snapshotID, elapsed: elapsed, reason: reason, usedPrecomputed: usedPrecomputed)
            }
        }
    }

    private func finishPreparingSnapshot(_ result: Result<WSEPreparedSnapshot, Error>, snapshotID: String, elapsed: TimeInterval, reason: String, usedPrecomputed: Bool = false) {
        guard activeSnapshotID == snapshotID else {
            store.removeSnapshotFiles(snapshotID: snapshotID)
            execution.releaseForegroundSync(id: "bootstrap-\(snapshotID)")
            return
        }
        bootstrapInFlight = false
        guard let credential = pairing.credential else {
            store.removeSnapshotFiles(snapshotID: snapshotID)
            execution.releaseForegroundSync(id: "bootstrap-\(snapshotID)")
            return
        }
        switch result {
        case .failure(let error):
            fail(error, stage: "snapshot build")
            updateState(.failure, fallback: .failed)
            execution.releaseForegroundSync(id: "bootstrap-\(snapshotID)")
            refreshHealthReport()
        case .success(let prepared):
            performance.record(stage: usedPrecomputed ? "snapshotMaterialize" : "snapshotBuild", start: Date().addingTimeInterval(-elapsed), bytes: prepared.compressedBytes)
            updateState(.snapshotPrepared, fallback: .compressingSnapshot)
            updateState(.snapshotCompressed, fallback: .queuedForTransfer)
            state.snapshotCompressedBytes = prepared.compressedBytes
            state.syncStatus.lastSnapshotID = snapshotID
            state.syncStatus.libraryRevision = authoritativeSnapshot?.revision ?? prepared.prototype.baseRevision
            if state.journal.latestRevision == 0 {
                state.journal.reset(revision: prepared.prototype.baseRevision)
            }
            // Cancel old snapshot work and forget its files.
            for task in state.queue.tasks where (task.kind == .snapshot || task.kind == .snapshotSegment) && task.snapshotID != snapshotID {
                if task.state != .complete && task.state != .cancelled {
                    state.queue.cancel(transferID: task.transferID)
                }
                if let oldID = task.snapshotID { store.removeSnapshotFiles(snapshotID: oldID) }
            }
            // Enqueue snapshot tasks (deduplicated by queue).
            let baseRevision = prepared.prototype.baseRevision
            for (index, manifest) in prepared.segments.enumerated() {
                guard index < prepared.files.count else { continue }
                let data = (try? WSECodec.encode(manifest)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let kind: WSETransferKind = prepared.segments.count == 1 ? .snapshot : .snapshotSegment
                let task = WSETransferTask(
                    transactionID: snapshotID,
                    snapshotID: snapshotID,
                    kind: kind,
                    destinationDeviceID: credential.peerDeviceID,
                    baseRevision: baseRevision,
                    targetRevision: baseRevision,
                    ackState: .pending,
                    sizeBytes: manifest.segmentLength,
                    checksum: manifest.segmentChecksum,
                    itemID: "\(index)",
                    metadata: ["manifest": data]
                )
                var stored = task
                stored.sourceFilePath = prepared.files[index].path
                state.queue.enqueue(stored)
            }
            persist()
            if faults.corruptNextSnapshot {
                faults.corruptNextSnapshot = false
                log("debug", "corruptNextSnapshot")
            }
            // Tell the watch what is coming, then queue the files.
            if let manifestEnvelope = try? WSEEnvelope(
                type: .snapshotManifest,
                originDeviceID: WSEKeychain.installationID,
                destinationDeviceID: credential.peerDeviceID,
                accountScope: credential.accountScope,
                requiresAcknowledgement: true,
                body: prepared.prototype
            ) {
                sendDurable(manifestEnvelope)
            }
            updateState(.transferStarted, fallback: .transferringSnapshot)
            pumpQueue()
            if state.queue.awaitingAcknowledgmentCount > 0 || state.queue.tasks.contains(where: { $0.snapshotID == snapshotID && ($0.state == .transferring || $0.state == .queued) }) {
                updateState(.transferCompleted, fallback: .awaitingAcknowledgment)
            }
            log("bootstrap", "queued", number: Double(prepared.segments.count))
            refreshHealthReport()
        }
    }

    private func handleSnapshotReceipt(_ receipt: WSETransferReceipt, snapshotID: String?) {
        guard let snapshotID = receipt.snapshotID ?? snapshotID else { return }
        let tasks = state.queue.tasks.filter { $0.snapshotID == snapshotID && $0.kind != .audio }
        if receipt.state == .complete {
            if faults.dropNextAcknowledgment {
                faults.dropNextAcknowledgment = false
                log("debug", "droppedAck", text: "snapshot")
                return
            }
            let importedRevision = receipt.importedRevision ?? authoritativeSnapshot?.revision ?? state.syncStatus.libraryRevision
            for task in tasks {
                state.queue.acknowledge(transferID: task.transferID, receipt: WSETransferReceipt(
                    transferID: task.transferID,
                    snapshotID: snapshotID,
                    kind: task.kind,
                    state: .complete,
                    bytes: receipt.bytes,
                    checksum: receipt.checksum,
                    importedRevision: importedRevision,
                    importedSongCount: receipt.importedSongCount,
                    importedPlaylistCount: receipt.importedPlaylistCount
                ))
            }
            state.syncStatus.lastSnapshotID = snapshotID
            state.syncStatus.lastSyncAt = Date()
            state.syncStatus.lastError = nil
            state.watchState = WSEDeviceState(
                installationID: pairing.credential?.peerDeviceID ?? state.watchState?.installationID ?? "",
                libraryRevision: authoritativeSnapshot?.revision ?? importedRevision,
                watchRevision: importedRevision,
                syncState: .synchronized,
                pendingMutationCount: state.watchState?.pendingMutationCount ?? 0,
                importedSongCount: receipt.importedSongCount ?? state.watchState?.importedSongCount ?? 0,
                importedPlaylistCount: receipt.importedPlaylistCount ?? state.watchState?.importedPlaylistCount ?? 0,
                availableStorageBytes: state.watchState?.availableStorageBytes ?? 0,
                lastSyncAt: Date()
            )
            state.syncStatus.watchRevision = importedRevision
            state.snapshotFailureStreak = 0
            // The journal keeps anything produced after this snapshot.
            trimJournal(keepingAfter: importedRevision)
            store.removeSnapshotFiles(snapshotID: snapshotID)
            clearError()
            updateState(.acknowledged, fallback: .applyingPendingChanges)
            log("bootstrap", "acknowledged", number: Double(importedRevision))
            enqueueOfflineAudioIfNeeded()
            let delta = pendingDelta(since: importedRevision)
            if let delta {
                sendDelta(delta)
                updateState(.changesApplied, fallback: .applyingPendingChanges)
            } else {
                updateState(.changesApplied, fallback: .synchronized)
                execution.releaseForegroundSync(id: "bootstrap-\(snapshotID)")
            }
            persist()
            pumpQueue()
            refreshHealthReport()
        } else {
            let reason = receipt.error ?? "The Apple Watch could not import the library."
            fail(WSEError.transferFailed(reason), stage: "snapshot import")
            state.snapshotFailureStreak += 1
            for task in tasks {
                state.queue.markFailed(transferID: task.transferID, reason: reason)
                scheduleRetry(for: task.transferID)
            }
            updateState(.failure, fallback: .failed)
            execution.releaseForegroundSync(id: "bootstrap-\(snapshotID)")
            persist()
            refreshHealthReport()
        }
    }

    private func trimJournal(keepingAfter revision: Int64) {
        if state.journal.latestRevision <= revision {
            state.journal.reset(revision: revision)
            return
        }
        state.journal.records = state.journal.records.filter { $0.revision > revision }
        state.journal.latestRevision = max(state.journal.latestRevision, state.journal.records.last?.revision ?? revision)
        state.journal.oldestRevision = revision + (state.journal.records.isEmpty ? 0 : 1)
    }

    // MARK: Incremental sync

    // MARK: Paged bootstrap (play first, sync later)

    /// Libraries larger than one page use small acknowledged pages instead of
    /// one large snapshot, so the watch can play after page 0 arrives.
    private func pagedSyncRequired(_ snapshot: WSESongLibrarySnapshot) -> Bool {
        snapshot.songs.count > WSEPagedSync.pageSize
    }

    private func prioritizedSongIDs(for snapshot: WSESongLibrarySnapshot) -> [String] {
        var ids: [String] = []
        ids.append(contentsOf: snapshot.recentlyPlayed.map(\.songID))
        ids.append(contentsOf: snapshot.favoriteSongIDs)
        ids.append(contentsOf: snapshot.songs.filter { $0.isLocal || $0.isAvailableOffline }.map(\.id))
        return ids
    }

    private func cancelActiveSnapshotWorkForPaging() {
        if let old = activeSnapshotID {
            execution.releaseForegroundSync(id: "bootstrap-\(old)")
        }
        for task in state.queue.tasks where task.kind == .snapshot || task.kind == .snapshotSegment {
            if task.state != .complete && task.state != .cancelled {
                state.queue.cancel(transferID: task.transferID)
            }
            if let oldID = task.snapshotID { store.removeSnapshotFiles(snapshotID: oldID) }
        }
        activeSnapshotID = nil
        bootstrapInFlight = false
    }

    private func startPagedBootstrap(snapshot: WSESongLibrarySnapshot, credential: WSEPairingCredential, reason: String) {
        cancelActiveSnapshotWorkForPaging()
        if let existing = activePagedSync {
            execution.releaseForegroundSync(id: "paged-\(existing.syncID)")
        }
        pagedPageRetryTask?.cancel()
        pagedPageRetryTask = nil
        let pages = WSEPagedSync.pages(
            for: snapshot,
            preferredSongIDs: prioritizedSongIDs(for: snapshot)
        )
        guard !pages.isEmpty else { return }
        let syncID = UUID().uuidString
        let paging = WSEActivePagedSync(
            syncID: syncID,
            snapshot: snapshot,
            pages: pages,
            nextPageIndex: 0,
            awaitingPageIndex: nil,
            lastSentAt: .distantPast,
            createdAt: Date()
        )
        activePagedSync = paging
        state.syncStatus.lastSnapshotID = syncID
        updateState(.bootstrapStarted, fallback: .preparingSnapshot)
        updateState(.snapshotPrepared, fallback: .preparingSnapshot)
        execution.retainForegroundSync(id: "paged-\(syncID)")
        log("bootstrap", "pagedStart", number: Double(pages.count), text: "\(snapshot.songs.count) songs \(reason)")
        persist()
        sendNextLibraryPage()
        refreshHealthReport()
    }

    private func sendNextLibraryPage() {
        guard let credential = pairing.credential, var paging = activePagedSync else { return }
        guard paging.awaitingPageIndex == nil else { return }
        let index = paging.nextPageIndex
        guard index < paging.pages.count else {
            finishPagedBootstrap(paging)
            return
        }
        // Stream requests have priority: hold the next page briefly.
        if Date() < streamPriorityUntil {
            schedulePagedPageRetry(after: 0.08)
            return
        }
        let isFirst = index == 0
        let page = WSELibraryPage(
            syncID: paging.syncID,
            revision: paging.snapshot.revision,
            pageIndex: index,
            pageCount: paging.pages.count,
            pageSize: WSEPagedSync.pageSize,
            totalSongCount: paging.snapshot.songs.count,
            songs: paging.pages[index],
            metadata: isFirst ? WSEPagedSync.metadataSnapshot(from: paging.snapshot) : nil
        )
        guard let envelope = try? WSEEnvelope(
            type: .libraryPage,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            requiresAcknowledgement: true,
            correlationID: paging.syncID,
            body: page
        ) else {
            fail(WSEError.transferFailed("The library page could not be encoded."), stage: "library page")
            return
        }
        paging.awaitingPageIndex = index
        paging.lastSentAt = Date()
        activePagedSync = paging
        sendDurable(envelope)
        if isFirst {
            updateState(.transferStarted, fallback: .transferringSnapshot)
        }
        log("bootstrap", "pagedPageSent", number: Double(index), text: "\(page.pageCount) pages songs=\(page.songs.count)")
        schedulePagedPageRetry(after: 1.2)
    }

    private func resendCurrentLibraryPage() {
        guard var paging = activePagedSync, let awaiting = paging.awaitingPageIndex else { return }
        paging.awaitingPageIndex = nil
        paging.nextPageIndex = awaiting
        activePagedSync = paging
        sendNextLibraryPage()
    }

    private func schedulePagedPageRetry(after delay: Double) {
        guard pagedPageRetryTask == nil, activePagedSync != nil else { return }
        pagedPageRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.pagedPageRetryTask = nil
                guard let paging = self.activePagedSync else { return }
                if paging.awaitingPageIndex != nil {
                    if Date().timeIntervalSince(paging.lastSentAt) >= 1.2 {
                        self.resendCurrentLibraryPage()
                    } else {
                        self.schedulePagedPageRetry(after: 0.2)
                    }
                } else {
                    self.sendNextLibraryPage()
                }
            }
        }
    }

    private func handleLibraryPageAck(_ ack: WSELibraryPageAck) {
        guard let credential = pairing.credential, var paging = activePagedSync, paging.syncID == ack.syncID else {
            log("bootstrap", "pagedAckIgnored", text: ack.syncID)
            return
        }
        if let error = ack.error, !error.isEmpty {
            log("bootstrap", "pagedAckError", text: String(error.prefix(60)))
            activePagedSync = nil
            pagedPageRetryTask?.cancel()
            pagedPageRetryTask = nil
            execution.releaseForegroundSync(id: "paged-\(paging.syncID)")
            startPagedBootstrap(snapshot: paging.snapshot, credential: credential, reason: "ack-error")
            return
        }
        guard paging.awaitingPageIndex == ack.pageIndex else {
            return
        }
        paging.awaitingPageIndex = nil
        if ack.complete {
            finishPagedBootstrap(paging)
        } else {
            paging.nextPageIndex = ack.pageIndex + 1
            activePagedSync = paging
            sendNextLibraryPage()
        }
    }

    private func finishPagedBootstrap(_ paging: WSEActivePagedSync) {
        activePagedSync = nil
        pagedPageRetryTask?.cancel()
        pagedPageRetryTask = nil
        let snapshot = paging.snapshot
        let importedRevision = snapshot.revision
        let watchID = pairing.credential?.peerDeviceID ?? state.watchState?.installationID ?? ""
        state.syncStatus.lastSnapshotID = paging.syncID
        state.syncStatus.lastSyncAt = Date()
        state.syncStatus.lastError = nil
        state.watchState = WSEDeviceState(
            installationID: watchID,
            libraryRevision: authoritativeSnapshot?.revision ?? importedRevision,
            watchRevision: importedRevision,
            syncState: .synchronized,
            pendingMutationCount: state.watchState?.pendingMutationCount ?? 0,
            importedSongCount: snapshot.songs.count,
            importedPlaylistCount: snapshot.playlists.count,
            availableStorageBytes: state.watchState?.availableStorageBytes ?? 0,
            lastSyncAt: Date()
        )
        state.syncStatus.watchRevision = importedRevision
        state.syncStatus.libraryRevision = authoritativeSnapshot?.revision ?? importedRevision
        state.snapshotFailureStreak = 0
        trimJournal(keepingAfter: importedRevision)
        clearError()
        updateState(.acknowledged, fallback: .applyingPendingChanges)
        log("bootstrap", "pagedComplete", number: Double(snapshot.songs.count), text: paging.syncID)
        execution.releaseForegroundSync(id: "paged-\(paging.syncID)")
        enqueueOfflineAudioIfNeeded()
        let delta = pendingDelta(since: importedRevision)
        if let delta {
            sendDelta(delta)
            updateState(.changesApplied, fallback: .applyingPendingChanges)
        } else {
            updateState(.changesApplied, fallback: .synchronized)
        }
        persist()
        pumpQueue()
        refreshHealthReport()
        if pagedDeferredLibraryChange {
            pagedDeferredLibraryChange = false
            scheduleLibraryChangeCheck()
        }
    }

    private func pendingDelta(since revision: Int64) -> WSELibraryDelta? {
        guard let snapshot = authoritativeSnapshot else { return nil }
        guard let changes = state.journal.changes(since: revision), !changes.isEmpty else { return nil }
        let target = max(snapshot.revision, changes.compactMap { $0.revision }.max() ?? snapshot.revision)
        return WSELibraryDelta(baseRevision: revision, targetRevision: target, changes: changes)
    }

    private func sendDelta(_ delta: WSELibraryDelta) {
        guard let credential = pairing.credential else { return }
        // Deltas wait until the paged bootstrap finishes; the journal keeps
        // them and finishPagedBootstrap sends them right after the last page.
        if activePagedSync != nil {
            persist()
            return
        }
        var outgoing = delta
        if faults.outdatedNextRevision {
            faults.outdatedNextRevision = false
            outgoing.baseRevision = max(0, delta.baseRevision - 1)
            log("debug", "outdatedRevision")
        }
        guard let envelope = try? WSEEnvelope(
            type: .deltaBatch,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            requiresAcknowledgement: true,
            body: outgoing
        ) else { return }
        sendDurable(envelope)
        log("sync", "deltaSent", number: Double(outgoing.changes.count))
    }

    /// True while snapshot work is queued, transferring or awaiting the
    /// watch's import acknowledgement. A second bootstrap started now would
    /// cancel the in-flight one and restart the watch's assembly from zero.
    private func snapshotTransferInFlight() -> Bool {
        if bootstrapInFlight || activePagedSync != nil { return true }
        let kinds: Set<WSETransferKind> = [.snapshot, .snapshotSegment]
        return state.queue.tasks.contains { task in
            kinds.contains(task.kind)
                && (task.state == .pending || task.state == .queued || task.state == .transferring || task.state == .awaitingAck)
        }
    }

    /// Consecutive failed snapshot imports before automatic re-bootstrap
    /// stops. Matches the watch-side retry budget; Sync Now resets it.
    private static let maximumSnapshotFailureStreak = 3

    /// True when snapshot work built from the current library revision is
    /// already queued, transferring or awaiting acknowledgement. A fresh
    /// `full` snapshot request should reuse it rather than restart the
    /// watch's assembly with a new snapshotID.
    private func inFlightSnapshotMatchesCurrentLibrary() -> Bool {
        if bootstrapInFlight { return true }
        guard let current = authoritativeSnapshot?.revision else { return false }
        let kinds: Set<WSETransferKind> = [.snapshot, .snapshotSegment]
        return state.queue.tasks.contains { task in
            kinds.contains(task.kind)
                && task.baseRevision == current
                && (task.state == .pending || task.state == .queued || task.state == .transferring || task.state == .awaitingAck)
        }
    }

    /// Re-sends the manifest envelope for the in-flight snapshot so a watch
    /// that missed the original announcement can start assembling.
    private func resendInFlightSnapshotManifest() {
        guard let credential = pairing.credential else { return }
        let kinds: Set<WSETransferKind> = [.snapshot, .snapshotSegment]
        let active = state.queue.tasks.filter { task in
            kinds.contains(task.kind)
                && (task.state == .pending || task.state == .queued || task.state == .transferring || task.state == .awaitingAck)
        }
        guard let task = active.first(where: { $0.itemID == "0" }) ?? active.sorted(by: { ($0.itemID ?? "") < ($1.itemID ?? "") }).first,
              let manifestString = task.metadata["manifest"],
              let manifestData = manifestString.data(using: .utf8),
              let manifest = try? WSECodec.decode(WSESnapshotManifest.self, from: manifestData),
              let snapshotID = task.snapshotID,
              state.syncStatus.lastSnapshotID == snapshotID || active.allSatisfy({ $0.snapshotID == snapshotID }) else { return }
        guard let envelope = try? WSEEnvelope(
            type: .snapshotManifest,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            requiresAcknowledgement: true,
            body: manifest
        ) else { return }
        sendDurable(envelope)
        log("sync", "snapshotManifestResent")
    }

    /// Reconciles the watch's reported revision with the authoritative state.
    private func reconcileFromWatch() {
        guard pairing.isPaired, let snapshot = authoritativeSnapshot else { return }
        if let paging = activePagedSync {
            if paging.awaitingPageIndex != nil {
                if Date().timeIntervalSince(paging.lastSentAt) >= 1.2 {
                    resendCurrentLibraryPage()
                }
            } else {
                sendNextLibraryPage()
            }
            return
        }
        guard let watch = state.watchState else {
            sendHello()
            return
        }
        // A snapshot file that has shown no sign of life for a while is stuck
        // in the transport (dropped, or wedged behind other transfers). Queue
        // it again with backoff instead of waiting forever; the bounded
        // failure budget still applies if every attempt dies.
        let staleCutoff = Date().addingTimeInterval(-60)
        let snapshotKinds: Set<WSETransferKind> = [.snapshot, .snapshotSegment]
        for task in state.queue.tasks where snapshotKinds.contains(task.kind) && task.state == .transferring && task.updatedAt < staleCutoff {
            // Drop the wedged WCSession transfer so the retry queues a fresh one.
            let dropped = session.cancelFileTransfers { transferID, _ in transferID == task.transferID }
            deliberatelyCancelledTransferIDs.formUnion(dropped)
            let willRetry = state.queue.markFailed(transferID: task.transferID, reason: "Snapshot transfer timed out.")
            if !willRetry { state.snapshotFailureStreak += 1 }
            scheduleRetry(for: task.transferID)
        }
        let watchRevision = watch.watchRevision
        if watchRevision == snapshot.revision {
            if state.syncStatus.state != .synchronized {
                updateState(.changesApplied, fallback: .synchronized)
            }
            state.snapshotFailureStreak = 0
            state.syncStatus.lastSyncAt = state.syncStatus.lastSyncAt ?? Date()
            persist()
            return
        }
        if watchRevision < snapshot.revision, let changes = state.journal.changes(since: watchRevision), !changes.isEmpty {
            let target = max(snapshot.revision, changes.compactMap { $0.revision }.max() ?? snapshot.revision)
            sendDelta(WSELibraryDelta(baseRevision: watchRevision, targetRevision: target, changes: changes))
            updateState(.changesApplied, fallback: .applyingPendingChanges)
        } else if snapshotTransferInFlight() {
            // A snapshot is already on its way; starting another would only
            // reset the watch's progress. Wait for it to resolve. Skip the
            // state write when already awaiting — every updateState persists
            // the full state file, and the watch reports state often.
            if state.syncStatus.state != .awaitingAcknowledgment {
                updateState(.transferCompleted, fallback: .awaitingAcknowledgment)
            }
        } else if state.snapshotFailureStreak >= Self.maximumSnapshotFailureStreak {
            // Retrying forever is intentional: sync stops only when the user
            // unlinks the watch. Back off between full re-sends instead of
            // giving up with a terminal error.
            if state.syncStatus.state != .awaitingAcknowledgment {
                updateState(.transferCompleted, fallback: .awaitingAcknowledgment)
            }
            scheduleAutomaticReconcile()
        } else {
            // Journal cannot serve this range (or the watch is ahead): a
            // replacement snapshot fixes it without re-pairing.
            log("sync", "replacementSnapshot", text: String(watchRevision))
            startBootstrap(reason: "reconcile")
        }
    }

    /// Schedules another replacement snapshot after a failure. The task keeps
    /// the paired watch alive until it converges; only `unpair()` stops it.
    private func scheduleAutomaticReconcile() {
        guard pairing.isPaired, reconcileRetryTask == nil else { return }
        let attempt = max(1, state.snapshotFailureStreak)
        let delay = min(60, 5 * Double(min(attempt, 12)))
        reconcileRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.reconcileRetryTask = nil
                guard self.pairing.isPaired else { return }
                if self.authoritativeSnapshot == nil {
                    _ = self.syncAuthoritativeFromLibrary(send: false)
                }
                self.log("sync", "automaticReconcile", number: Double(attempt))
                self.startBootstrap(reason: "auto-reconcile")
            }
        }
    }

    /// "Sync Now": reconciles pending changes instead of resending everything.
    func syncNow() {
        guard pairing.isPaired else { return }
        clearError()
        // Explicit user retry resets the bounded failure budget.
        state.snapshotFailureStreak = 0
        for task in state.queue.tasks where task.state == .failed {
            state.queue.retry(transferID: task.transferID)
        }
        persist()
        sendHello()
        if let paging = activePagedSync {
            if paging.awaitingPageIndex != nil, Date().timeIntervalSince(paging.lastSentAt) >= 1.2 {
                resendCurrentLibraryPage()
            } else {
                sendNextLibraryPage()
            }
            pumpQueue()
            refreshHealthReport()
            WSESyncScheduler.shared.scheduleNextIfNeeded()
            return
        }
        if authoritativeSnapshot == nil {
            _ = syncAuthoritativeFromLibrary(send: false)
        }
        if let snapshot = authoritativeSnapshot {
            if let watchRevision = state.watchState?.watchRevision {
                if watchRevision == snapshot.revision {
                    updateState(.changesApplied, fallback: .synchronized)
                } else {
                    reconcileFromWatch()
                }
            } else {
                // Ask the watch for its state; it answers with stateReport.
                updateState(.connectionRestored, fallback: .applyingPendingChanges)
            }
        } else {
            rebuildWatchLibrary()
        }
        pumpQueue()
        refreshHealthReport()
        WSESyncScheduler.shared.scheduleNextIfNeeded()
    }

    // MARK: Queue and transfers

    private func sendDurable(_ envelope: WSEEnvelope) {
        do {
            try session.sendUserInfo(envelope)
        } catch {
            fail(error, stage: "send \(envelope.type.rawValue)")
        }
    }

    private func sendHello() {
        guard let credential = pairing.credential else { return }
        let body = WSEHelloBody(device: WSELocalDevice.identity(role: .iPhone), capabilities: WSELocalDevice.capabilities())
        guard let envelope = try? WSEEnvelope(
            type: .hello,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            body: body
        ) else { return }
        if session.canInteract {
            Task {
                do {
                    try await session.sendInteractive(envelope, timeout: 5)
                } catch {
                    self.sendDurable(envelope)
                }
            }
        } else {
            sendDurable(envelope)
        }
    }

    private func sendSettings() {
        guard let credential = pairing.credential else { return }
        let update = LCWSettingsUpdate(preferences: state.preferences, playbackMode: state.preferences.playbackMode, updatedAt: Date())
        guard let envelope = try? WSEEnvelope(
            type: .settingsUpdate,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            requiresAcknowledgement: true,
            body: update
        ) else { return }
        sendDurable(envelope)
    }

    /// Transfer ids cancelled on purpose (stale pruning, snapshot priority,
    /// stuck-transfer timeout). `didFinish fileTransfer` still reports them
    /// as failed; those callbacks must not count as real transfer failures.
    private var deliberatelyCancelledTransferIDs = Set<String>()

    /// WCSession delivers files in strict FIFO order. When snapshot work is
    /// outstanding, bulk audio/artwork/lyrics transfers queued ahead of it
    /// can hold a ~100 KB snapshot hostage for hours — cancel them and let
    /// their tasks re-queue once the snapshot lands.
    private func prioritizeSnapshotTransfers() {
        let snapshotActive = state.queue.tasks.contains {
            ($0.kind == .snapshot || $0.kind == .snapshotSegment) &&
            ($0.state == .pending || $0.state == .queued || $0.state == .transferring || $0.state == .awaitingAck)
        }
        guard snapshotActive else { return }
        let cancelled = session.cancelFileTransfers { _, kind in
            guard let kind else { return false }
            return kind != WSETransferKind.snapshot.rawValue && kind != WSETransferKind.snapshotSegment.rawValue
        }
        deliberatelyCancelledTransferIDs.formUnion(cancelled)
        for transferID in cancelled {
            state.queue.update(transferID: transferID) { task in
                if task.state == .transferring {
                    task.state = .pending
                    task.nextAttemptAt = nil
                }
            }
        }
    }

    /// Sends ready tasks in priority order. Snapshots always go first; audio
    /// and artwork wait while a snapshot is pending and respect power/thermal.
    private func pumpQueue() {
        guard pairing.isPaired, let credential = pairing.credential else { return }
        guard session.activation == .active else { return }
        let snapshotKinds: Set<WSETransferKind> = [.snapshot, .snapshotSegment]
        let snapshotWaiting = state.queue.tasks.contains { snapshotKinds.contains($0.kind) && ($0.state == .pending || $0.state == .queued || $0.state == .transferring || $0.state == .awaitingAck) }
        let ready = state.queue.readyTasks()
        // WCSession delivers files in strict FIFO order; keep bulk transfers
        // from queueing ahead of an outgoing snapshot.
        if ready.contains(where: { $0.kind == .snapshot || $0.kind == .snapshotSegment }) {
            prioritizeSnapshotTransfers()
        }
        let fullLibrary = downloadsFullLibrary
        var audioInFlight = state.queue.tasks.filter { $0.kind == .audio && ($0.state == .transferring || $0.state == .awaitingAck) }.count
        var artworkInFlight = state.queue.tasks.filter { $0.kind == .artwork && ($0.state == .transferring || $0.state == .awaitingAck) }.count

        for task in ready {
            if task.metadata["computing"] == "1" { continue }
            switch task.kind {
            case .snapshot, .snapshotSegment:
                sendSnapshotTask(task, credential: credential)
            case .audio:
                guard !snapshotWaiting else { continue }
                // Download to Watch must finish even in the background and
                // while the watch sleeps, so it queues every file with
                // WatchConnectivity at once and lets the system deliver them.
                if !fullLibrary {
                    guard execution.allowsAudioTransfersNow else { continue }
                    guard audioInFlight < 2 else { continue }
                }
                guard let path = task.sourceFilePath else {
                    markTaskFailed(task, reason: "Audio file is missing.")
                    continue
                }
                guard FileManager.default.fileExists(atPath: path) else {
                    markTaskFailed(task, reason: "Audio file is missing.")
                    continue
                }
                if let checksum = task.metadata["checksum"], !checksum.isEmpty {
                    sendAudioTask(task, url: URL(fileURLWithPath: path), checksum: checksum, credential: credential)
                    audioInFlight += 1
                } else {
                    computeChecksumThenSend(task: task, url: URL(fileURLWithPath: path))
                }
            case .artwork, .lyrics:
                guard !snapshotWaiting, execution.allowsArtworkTransfersNow else { continue }
                guard artworkInFlight < 3 else { continue }
                guard let path = task.sourceFilePath, FileManager.default.fileExists(atPath: path) else {
                    markTaskFailed(task, reason: "Artwork file is missing.")
                    continue
                }
                let metadata: [String: Any] = [
                    WSEConstants.fileKindKey: task.kind.rawValue,
                    WSEConstants.transferIDKey: task.transferID,
                    "wse.itemID": task.itemID ?? "",
                    "wse.size": task.sizeBytes,
                ]
                state.queue.markTransferring(transferID: task.transferID)
                _ = session.transferFile(at: URL(fileURLWithPath: path), metadata: metadata)
                artworkInFlight += 1
            }
        }
        persist()
    }

    /// True when this snapshot task may travel as one inline `sendMessageData`
    /// blob: single segment, small enough, watch reachable, peer negotiated.
    private func canSendSnapshotInline(_ task: WSETransferTask, size: Int64) -> Bool {
        guard task.kind == .snapshot,
              size > 0, size <= WSEConstants.inlineSnapshotThresholdBytes,
              session.canInteract,
              pairing.credential?.negotiated.supportsInlineSnapshots == true else { return false }
        return true
    }

    private func sendSnapshotTask(_ task: WSETransferTask, credential: WSEPairingCredential) {
        guard let path = task.sourceFilePath, FileManager.default.fileExists(atPath: path) else {
            markTaskFailed(task, reason: "Snapshot file is missing.")
            return
        }
        let manifestString = task.metadata["manifest"] ?? ""
        let manifestData = Data(manifestString.utf8)
        var sourceURL = URL(fileURLWithPath: path)
        if faults.corruptNextSnapshot {
            // Debug-only fault injection: send a damaged copy with the original
            // manifest so the watch rejects it and the queue retries.
            faults.corruptNextSnapshot = false
            if var data = try? Data(contentsOf: sourceURL), !data.isEmpty {
                data[data.startIndex] ^= 0xFF
                let corruptURL = store.snapshotDirectory(snapshotID: task.snapshotID ?? "debug").appendingPathComponent("corrupt-\(task.itemID ?? UUID().uuidString).bin")
                try? data.write(to: corruptURL, options: .atomic)
                sourceURL = corruptURL
            }
        }
        let fileSize = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        if canSendSnapshotInline(task, size: fileSize) {
            state.queue.markTransferring(transferID: task.transferID)
            persist()
            Task { [weak self] in
                guard let self else { return }
                do {
                    let compressed = try Data(contentsOf: sourceURL)
                    guard let manifest = try? WSECodec.decode(WSESnapshotManifest.self, from: manifestData) else {
                        throw WSEError.snapshotMalformed
                    }
                    let blob = try WSEInlineSnapshot.pack(manifest: manifest, compressedData: compressed)
                    try await session.sendMessageDataInteractive(blob, timeout: 20)
                    self.log("transfer", "snapshotInlineSent", number: Double(fileSize))
                } catch {
                    // Immediate transport refused or timed out: fall back to
                    // the durable file queue with the same transfer id.
                    self.log("transfer", "snapshotInlineFallback", text: String(error.localizedDescription.prefix(40)))
                    self.sendSnapshotFile(task, sourceURL: sourceURL, manifestData: manifestData)
                }
                self.persist()
                self.refreshHealthReport()
            }
            return
        }
        sendSnapshotFile(task, sourceURL: sourceURL, manifestData: manifestData)
    }

    private func sendSnapshotFile(_ task: WSETransferTask, sourceURL: URL, manifestData: Data) {
        let metadata: [String: Any] = [
            WSEConstants.fileKindKey: task.kind.rawValue,
            WSEConstants.transferIDKey: task.transferID,
            WSEConstants.snapshotIDKey: task.snapshotID ?? "",
            WSEConstants.segmentIndexKey: Int(task.itemID ?? "0") ?? 0,
            WSEConstants.segmentCountKey: Int(task.metadata["segmentCount"] ?? "") ?? countOfSegments(snapshotID: task.snapshotID),
            "wse.checksum": task.checksum ?? "",
            "wse.manifest": manifestData,
        ]
        state.queue.markTransferring(transferID: task.transferID)
        let queued = session.transferFile(at: sourceURL, metadata: metadata)
        if queued {
            log("transfer", "snapshotFileQueued")
        }
    }

    private func countOfSegments(snapshotID: String?) -> Int {
        guard let snapshotID else { return 1 }
        return max(1, state.queue.tasks.filter { $0.snapshotID == snapshotID && ($0.kind == .snapshot || $0.kind == .snapshotSegment) }.count)
    }

    private func computeChecksumThenSend(task: WSETransferTask, url: URL) {
        guard inFlightChecksums.insert(task.transferID).inserted else { return }
        state.queue.update(transferID: task.transferID) { $0.metadata["computing"] = "1" }
        Task.detached(priority: .utility) { [weak self] in
            let checksum = try? WSESecurity.sha256Hex(ofFileAt: url)
            await MainActor.run {
                self?.inFlightChecksums.remove(task.transferID)
                guard let self else { return }
                guard let checksum else {
                    self.state.queue.update(transferID: task.transferID) { $0.metadata.removeValue(forKey: "computing") }
                    self.markTaskFailed(task, reason: "Could not read the audio file.")
                    return
                }
                self.state.queue.update(transferID: task.transferID) { item in
                    item.metadata.removeValue(forKey: "computing")
                    item.metadata["checksum"] = checksum
                }
                self.persist()
                self.pumpQueue()
            }
        }
    }

    private func sendAudioTask(_ task: WSETransferTask, url: URL, checksum: String, credential: WSEPairingCredential) {
        let itemID = task.itemID ?? ""
        let title = task.metadata["title"]
        let artist = task.metadata["artist"]
        if let offer = try? WSEEnvelope(
            type: .fileOffer,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            requiresAcknowledgement: true,
            body: WSEFileOffer(transferID: task.transferID, kind: .audio, itemID: itemID, byteSize: task.sizeBytes, checksum: checksum, title: title, artist: artist)
        ) {
            sendDurable(offer)
        }
        let metadata: [String: Any] = [
            WSEConstants.fileKindKey: WSETransferKind.audio.rawValue,
            WSEConstants.transferIDKey: task.transferID,
            "wse.itemID": itemID,
            "wse.checksum": checksum,
            "wse.size": task.sizeBytes,
            // WatchConnectivity hands the receiver a temporary URL whose
            // extension is not guaranteed. Send the real name so the watch
            // stores the audio with a playable extension.
            "wse.fileName": url.lastPathComponent,
            "wse.fileExtension": url.pathExtension.lowercased(),
        ]
        state.queue.markTransferring(transferID: task.transferID)
        _ = session.transferFile(at: url, metadata: metadata)
        log("transfer", "audioQueued")
    }

    private func markTaskFailed(_ task: WSETransferTask, reason: String) {
        let retry = state.queue.markFailed(transferID: task.transferID, reason: reason)
        let snapshotKinds: Set<WSETransferKind> = [.snapshot, .snapshotSegment]
        if !retry, snapshotKinds.contains(task.kind) {
            // Terminal transport failure counts toward the bounded bootstrap
            // budget so reconciliation cannot loop forever.
            state.snapshotFailureStreak += 1
        }
        if !retry, task.kind == .audio {
            // Audio keeps retrying forever (with a pause between long retry
            // cycles) until it succeeds or the watch is unlinked.
            state.queue.retry(transferID: task.transferID)
            state.queue.update(transferID: task.transferID) { item in
                item.nextAttemptAt = Date().addingTimeInterval(30)
                item.failure = reason
            }
            persist()
            scheduleRetry(for: task.transferID)
            return
        }
        persist()
        if retry { scheduleRetry(for: task.transferID) }
    }

    private func handleTransferFailure(transferID: String, message: String) {
        if deliberatelyCancelledTransferIDs.remove(transferID) != nil { return }
        guard let task = state.queue.task(transferID: transferID) else { return }
        if task.state == .complete || task.state == .cancelled { return }
        if task.kind == .snapshot || task.kind == .snapshotSegment {
            fail(WSEError.transferFailed(message), stage: "file transfer")
            updateState(.failure, fallback: .failed)
        }
        markTaskFailed(task, reason: message)
    }

    private func scheduleRetry(for transferID: String) {
        retryTasks[transferID]?.cancel()
        guard let task = state.queue.task(transferID: transferID), let next = task.nextAttemptAt else { return }
        let delay = max(0.5, next.timeIntervalSinceNow)
        retryTasks[transferID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.retryTasks.removeValue(forKey: transferID)
                self?.pumpQueue()
            }
        }
    }

    private func scheduleRetriesForPendingTasks() {
        for task in state.queue.tasks where task.state == .pending && task.nextAttemptAt != nil {
            scheduleRetry(for: task.transferID)
        }
    }

    private func handleReceipt(_ receipt: WSETransferReceipt) {
        if receipt.kind == .snapshot || receipt.kind == .snapshotSegment {
            handleSnapshotReceipt(receipt, snapshotID: receipt.snapshotID)
            return
        }
        guard let task = state.queue.task(transferID: receipt.transferID) else { return }
        if receipt.state == .complete {
            state.queue.acknowledge(transferID: task.transferID, receipt: receipt)
            clearError()
            state.syncStatus.lastSyncAt = Date()
            log("transfer", "receipt", number: Double(receipt.bytes))
            persist()
            pumpQueue()
        } else {
            let reason = receipt.error ?? "The Apple Watch could not save this item."
            markTaskFailed(task, reason: reason)
        }
        refreshHealthReport()
    }

    // MARK: Offline audio

    private func enqueueOfflineAudioIfNeeded() {
        guard let library, let credential = pairing.credential else { return }
        // Automatic Download Library (WLRE) owns audio replication for this
        // pairing. Legacy audio queueing stays disabled so the same files are
        // never submitted twice by two engines. Metadata sync is unchanged.
        if WLRECoordinator.shared.ownsAudioReplication { return }
        let fullLibrary = downloadsFullLibrary
        guard state.preferences.automatic.downloadNewEligibleMusic || fullLibrary else {
            // Streaming from iPhone: keep audio off the watch.
            if !state.preferences.syncedTrackIDs.isEmpty {
                state.preferences.syncedTrackIDs = []
                persist()
                sendSettings()
            }
            return
        }
        if fullLibrary {
            downloadMissingLibraryAudio(on: library)
        }
        let files = WSELibraryBridge.offlineAudio(in: library)
        let revision = authoritativeSnapshot?.revision ?? 0
        var enqueued = false
        for item in files {
            let matching = state.queue.tasks.filter { $0.kind == .audio && $0.itemID == item.song.videoId }
            if matching.contains(where: { $0.state != .failed && $0.state != .cancelled }) { continue }
            if let dead = matching.last(where: { $0.state == .failed || $0.state == .cancelled }) {
                // Never give up on an audio file: revive the failed task with
                // the current source path and send it again. Sync only stops
                // when the watch is unlinked.
                state.queue.retry(transferID: dead.transferID)
                state.queue.update(transferID: dead.transferID) { task in
                    task.sourceFilePath = item.url.path
                    task.sizeBytes = item.bytes
                    task.targetRevision = revision
                    task.metadata["title"] = item.song.title
                    task.metadata["artist"] = item.song.artist
                    task.nextAttemptAt = nil
                }
                enqueued = true
                continue
            }
            var task = WSETransferTask(
                transactionID: "audio|\(item.song.videoId)|\(revision)",
                kind: .audio,
                destinationDeviceID: credential.peerDeviceID,
                baseRevision: revision,
                targetRevision: revision,
                ackState: .pending,
                sizeBytes: item.bytes,
                itemID: item.song.videoId,
                metadata: ["title": item.song.title, "artist": item.song.artist]
            )
            task.sourceFilePath = item.url.path
            state.queue.enqueue(task)
            enqueued = true
        }
        let previousIDs = state.preferences.syncedTrackIDs
        let nextIDs = files.map(\.song.videoId)
        state.preferences.syncedTrackIDs = nextIDs
        persist()
        // Tell the watch which audio it should accept before files arrive.
        if enqueued || previousIDs != nextIDs {
            sendSettings()
        }
        if enqueued { pumpQueue() }
    }

    /// Download to Watch: pulls every missing library song onto this iPhone
    /// with the background download session, so it can be copied to the watch.
    private func downloadMissingLibraryAudio(on library: Library) {
        let observer = DownloadProgressObserver.shared
        var missing: [Song] = []
        for song in WSELibraryBridge.allSongs(in: library) {
            guard !song.isLocalTrack, !song.videoId.isEmpty else { continue }
            if library.offline(song.videoId) != nil { continue }
            if fullLibraryRequested.contains(song.videoId) { continue }
            if observer.isQueuedOrActive(song.videoId) { continue }
            fullLibraryRequested.insert(song.videoId)
            missing.append(song)
        }
        guard !missing.isEmpty else { return }
        library.downloadAll(missing, batchTitle: "Apple Watch")
        log("audio", "fullLibraryQueued", number: Double(missing.count))
    }

    func removeAudioDownload(itemID: String) {
        guard pairing.isPaired else { return }
        let tasks = state.queue.tasks.filter { $0.kind == .audio && $0.itemID == itemID }
        for task in tasks {
            state.queue.cancel(transferID: task.transferID)
            retryTasks[task.transferID]?.cancel()
        }
        state.preferences.syncedTrackIDs.removeAll { $0 == itemID }
        persist()
        sendSettings()
        log("audio", "removed")
    }

    func clearArtworkCache() {
        artwork.clear()
        log("artwork", "cacheCleared")
    }

    /// Changes a Manage Watch preference and makes it take effect immediately:
    /// the watch receives the new settings and audio is queued or pruned.
    func updatePreferences(_ mutate: (inout LCWSyncPreferences) -> Void) {
        let wasFullLibrary = downloadsFullLibrary
        mutate(&state.preferences)
        let isFullLibrary = downloadsFullLibrary
        if wasFullLibrary != isFullLibrary {
            fullLibraryRequested.removeAll()
        }
        persist()
        // Always push preferences so watch faces, styles and toggles apply at
        // once, even while the watch keeps audio downloaded.
        sendSettings()
        if state.preferences.automatic.downloadNewEligibleMusic || isFullLibrary {
            enqueueOfflineAudioIfNeeded()
        } else {
            cancelAudioTransfersForStreaming()
        }
        log("settings", "managementChanged")
        refreshHealthReport()
        WSESyncScheduler.shared.scheduleNextIfNeeded()
    }

    /// Removes every audio download from the watch and stops audio transfers.
    func removeAllAudioFromWatch() {
        guard pairing.isPaired else { return }
        if WLRECoordinator.shared.ownsAudioReplication {
            // Never conflate deleting music with disabling preferences. WLRE
            // removes only this watch's audio and keeps automatic-download
            // preferences intact.
            WLRECoordinator.shared.removeDownloadedMusic()
            return
        }
        for task in state.queue.tasks where task.kind == .audio && task.state != .cancelled {
            state.queue.cancel(transferID: task.transferID)
            retryTasks[task.transferID]?.cancel()
        }
        _ = session.cancelFileTransfers { _, kind in kind == WSETransferKind.audio.rawValue }
        fullLibraryRequested.removeAll()
        state.preferences.syncedTrackIDs = []
        state.preferences.automatic.downloadFullLibrary = false
        state.preferences.automatic.downloadNewEligibleMusic = false
        persist()
        sendSettings()
        log("audio", "removedAll")
        refreshHealthReport()
    }

    private func cancelAudioTransfersForStreaming() {
        // Completed tasks are reset too: when streaming is turned off later,
        // the same files must download again because the watch removed them.
        for task in state.queue.tasks where task.kind == .audio && task.state != .cancelled {
            state.queue.cancel(transferID: task.transferID)
            retryTasks[task.transferID]?.cancel()
        }
        _ = session.cancelFileTransfers { _, kind in kind == WSETransferKind.audio.rawValue }
        state.preferences.syncedTrackIDs = []
        persist()
        sendSettings()
        log("audio", "streamingFromIPhone")
    }

    /// Called by the 12-hour background refresh: reconcile library changes,
    /// resend pending deltas and resume waiting audio transfers.
    func scheduledBackgroundSync() {
        guard pairing.isPaired, state.preferences.automatic.automaticEnabled else { return }
        clearError()
        _ = syncAuthoritativeFromLibrary(send: true)
        sendHello()
        reconcileFromWatch()
        enqueueOfflineAudioIfNeeded()
        pumpQueue()
        refreshHealthReport()
        WSESyncScheduler.shared.scheduleNextIfNeeded()
        log("sync", "scheduled12h")
    }

    func refreshWatchStatus() {
        guard pairing.isPaired else { return }
        sendHello()
        refreshHealthReport()
    }

    // MARK: Incoming messages

    private func handleWSE(_ envelope: WSEEnvelope) {
        let localID = WSEKeychain.installationID
        guard replayGuard.accept(envelope.messageID) else { return }
        let context = WSEValidationContext(
            accountScope: envelope.type.isPairingHandshake ? nil : accountScope,
            knownDeviceIDs: envelope.type.isPairingHandshake ? [] : knownDeviceIDs,
            localDeviceID: localID
        )
        do {
            try envelope.validate(context)
        } catch {
            logger.error("rejected WSE envelope \(envelope.type.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            return
        }
        switch envelope.type {
        case .pairingRequest:
            handlePairingRequest(envelope)
        case .pairingResponse:
            handlePairingResponse(envelope)
        case .hello:
            handleHello(envelope)
        case .helloReply:
            if let body = try? envelope.decodePayload(WSEHelloBody.self) {
                knownDeviceIDs.insert(body.device.installationID)
                pairing.updatePeerDevice(body.device)
                pairing.updateNegotiatedCapabilities(remote: body.capabilities)
            }
        case .stateReport, .deltaAck:
            guard let report = try? envelope.decodePayload(WSEDeviceState.self) else { return }
            handleStateReport(report)
        case .snapshotAck:
            guard let receipt = try? envelope.decodePayload(WSETransferReceipt.self) else { return }
            handleSnapshotReceipt(receipt, snapshotID: envelope.correlationID)
        case .libraryPageAck:
            guard let ack = try? envelope.decodePayload(WSELibraryPageAck.self) else { return }
            handleLibraryPageAck(ack)
        case .libraryPage:
            break
        case .snapshotRequest:
            let request = (try? envelope.decodePayload(WSESnapshotRequestBody.self)) ?? WSESnapshotRequestBody(reason: "watch", full: false)
            if request.full {
                if inFlightSnapshotMatchesCurrentLibrary() {
                    // A snapshot built from the current library is already on
                    // its way. Minting a new snapshotID would reset the
                    // watch's assembly to zero — re-send the manifest and
                    // re-pump instead.
                    resendInFlightSnapshotManifest()
                    pumpQueue()
                } else {
                    rebuildWatchLibrary()
                }
            } else if authoritativeSnapshot != nil {
                if state.watchState != nil {
                    reconcileFromWatch()
                } else {
                    sendHello()
                }
            } else {
                rebuildWatchLibrary()
            }
        case .deltaBatch:
            // The watch is the replica; it should not send authoritative deltas.
            break
        case .mutationBatch:
            handleMutationBatch(envelope)
        case .mutationAck:
            break
        case .receipt:
            guard let receipt = try? envelope.decodePayload(WSETransferReceipt.self) else { return }
            handleReceipt(receipt)
        case .ping:
            if let pong = Optional(WSEEnvelope(
                type: .pong,
                originDeviceID: localID,
                destinationDeviceID: envelope.originDeviceID,
                accountScope: accountScope,
                correlationID: envelope.messageID
            )) {
                sendDurable(pong)
            }
        case .pairingRevoked:
            unpair()
        case .capabilityReport:
            break
        case .settingsUpdate:
            break
        default:
            break
        }
    }

    private func handlePairingRequest(_ envelope: WSEEnvelope) {
        guard state.preferences.automatic.automaticEnabled else {
            let rejection = pairing.rejectionEnvelope(
                to: envelope.originDeviceID,
                reason: "Automatic Watch Sync is off. Enter the code from your iPhone."
            )
            try? session.sendUserInfo(rejection)
            return
        }
        if pairing.isPaired {
            sendHello()
            return
        }
        let code: String
        if pairing.isAwaitingResponse, let active = pairing.confirmationCode {
            code = active
        } else {
            code = generatePairingCode()
        }
        sendAutomaticPairingChallenge(code: code)
    }

    private func handlePairingResponse(_ envelope: WSEEnvelope) {
        guard let confirmation = try? envelope.decodePayload(WSEPairingConfirmation.self) else { return }
        let result = pairing.handleConfirmation(confirmation)
        switch result {
        case .success:
            break
        case .failure(let error):
            logger.info("pairing rejected: \(error.localizedDescription, privacy: .public)")
            let rejection = pairing.rejectionEnvelope(to: envelope.originDeviceID, reason: error.localizedDescription)
            sendDurable(rejection)
            refreshHealthReport()
        }
    }

    private func handleHello(_ envelope: WSEEnvelope) {
        if let body = try? envelope.decodePayload(WSEHelloBody.self) {
            knownDeviceIDs.insert(body.device.installationID)
            pairing.updatePeerDevice(body.device)
            pairing.updateNegotiatedCapabilities(remote: body.capabilities)
            if let credential = pairing.credential, credential.peerDeviceID == body.device.installationID {
                sendHelloReply(to: body.device.installationID)
            }
        }
        if pairing.isPaired, state.watchState != nil {
            reconcileFromWatch()
        }
    }

    private func sendHelloReply(to deviceID: String) {
        let body = WSEHelloBody(device: WSELocalDevice.identity(role: .iPhone), capabilities: WSELocalDevice.capabilities())
        guard let envelope = try? WSEEnvelope(
            type: .helloReply,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: deviceID,
            accountScope: pairing.credential?.accountScope ?? accountScope,
            requiresAcknowledgement: true,
            body: body
        ) else { return }
        sendDurable(envelope)
    }

    private func handleStateReport(_ report: WSEDeviceState) {
        pairing.updateWatchState(report)
        state.watchState = report
        state.syncStatus.watchRevision = report.watchRevision
        state.syncStatus.libraryRevision = authoritativeSnapshot?.revision ?? state.syncStatus.libraryRevision
        if let lastSync = report.lastSyncAt, report.watchRevision >= libraryRevision {
            state.syncStatus.lastSyncAt = max(state.syncStatus.lastSyncAt ?? .distantPast, lastSync)
        }
        persist()
        if pairing.isPaired {
            reconcileFromWatch()
        }
        refreshHealthReport()
    }

    private func handleIncomingFile(_ url: URL) {
        // The iPhone does not receive library files from the watch today; keep
        // the app-controlled copy for a short while then remove it.
        Task {
            try? await Task.sleep(for: .seconds(30))
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Bidirectional mutations

    private func handleMutationBatch(_ envelope: WSEEnvelope) {
        guard let batch = try? envelope.decodePayload(WSEMutationBatch.self) else { return }
        guard let credential = pairing.credential, let library else { return }
        guard var snapshot = authoritativeSnapshot else {
            let ack = WSEMutationAck(batchID: batch.batchID, acceptedIDs: [], rejected: batch.mutations.map { WSEMutationRejection(mutationID: $0.mutationID, reason: "library not ready") }, authoritativeRevision: state.syncStatus.libraryRevision)
            sendMutationAck(ack, to: credential)
            return
        }
        let supported: Set<WSEChangeKind> = [
            .favoriteAdded, .favoriteRemoved, .playlistCreated, .playlistUpdated,
            .playlistDeleted, .playlistRenamed, .playlistReordered,
            .songAddedToPlaylist, .songRemovedFromPlaylist, .historyUpdated,
        ]
        var supportedMutations: [WSEChangeRecord] = []
        var rejected: [WSEMutationRejection] = []
        for mutation in batch.mutations {
            if supported.contains(mutation.kind) {
                supportedMutations.append(mutation)
            } else {
                rejected.append(WSEMutationRejection(mutationID: mutation.mutationID, reason: "change type not supported on this version"))
            }
        }
        var context = WSEMutationContext(
            accountScope: accountScope,
            authoritativeDeviceID: WSEKeychain.installationID,
            nextRevision: max(snapshot.revision, state.journal.latestRevision),
            logicalClock: state.logicalClock
        )
        var applied = state.appliedMutations
        var tombstones = state.tombstones
        let previousAppliedIDs = state.appliedMutations
        let outcome = WSEDeltaEngine.apply(
            mutations: WSEMutationBatch(batchID: batch.batchID, baseRevision: batch.baseRevision, mutations: supportedMutations),
            to: snapshot,
            context: &context,
            applied: &applied,
            tombstones: &tombstones
        )
        rejected.append(contentsOf: outcome.rejected)
        let newlyAccepted = outcome.accepted.filter { !previousAppliedIDs.contains($0.mutationID) }
        // Apply accepted user-visible changes to the real library. Only kinds
        // with a safe, existing Library API are accepted above.
        applyAcceptedMutations(newlyAccepted, to: library)
        snapshot = outcome.snapshot
        var delta = outcome.delta
        if newlyAccepted.contains(where: { $0.kind == .historyUpdated }) {
            // The delta engine replaced recentlyPlayed with only the records
            // the watch submitted; rebuild the authoritative list from the
            // library and send the merged result back in the journal delta.
            snapshot.recentlyPlayed = WSELibraryBridge.historyRecords(
                in: library,
                songIDs: Set(snapshot.songs.map(\.id))
            )
            snapshot = snapshot.normalized()
            if var patched = delta {
                for index in patched.changes.indices where patched.changes[index].kind == .historyUpdated {
                    patched.changes[index].payload.history = snapshot.recentlyPlayed
                }
                delta = patched
            }
        }
        authoritativeSnapshot = snapshot
        state.appliedMutations = applied
        state.tombstones = tombstones
        state.logicalClock = context.logicalClock
        if let delta, !newlyAccepted.isEmpty {
            state.journal.append(contentsOf: delta.changes)
            state.syncStatus.libraryRevision = max(context.nextRevision, delta.targetRevision)
            updateState(.changesApplied, fallback: .applyingPendingChanges)
        } else {
            state.syncStatus.libraryRevision = max(snapshot.revision, state.journal.latestRevision)
        }
        storeWriter.submitLibrary(snapshot)
        persist()
        let ack = WSEMutationAck(
            batchID: batch.batchID,
            acceptedIDs: outcome.accepted.map(\.mutationID),
            rejected: rejected,
            authoritativeRevision: max(state.syncStatus.libraryRevision, state.syncStatus.libraryRevision),
            delta: nil
        )
        sendMutationAck(ack, to: credential)
        if faults.duplicateNextMutation {
            faults.duplicateNextMutation = false
            sendMutationAck(ack, to: credential)
            log("debug", "duplicateMutation")
        }
        // Reconcile the watch with authoritative state through the normal path.
        if state.watchState != nil {
            reconcileFromWatch()
        } else {
            sendHello()
        }
        refreshHealthReport()
    }

    private func sendMutationAck(_ ack: WSEMutationAck, to credential: WSEPairingCredential) {
        guard let envelope = try? WSEEnvelope(
            type: .mutationAck,
            originDeviceID: WSEKeychain.installationID,
            destinationDeviceID: credential.peerDeviceID,
            accountScope: credential.accountScope,
            requiresAcknowledgement: true,
            body: ack
        ) else { return }
        sendDurable(envelope)
    }

    private func applyAcceptedMutations(_ mutations: [WSEChangeRecord], to library: Library) {
        guard !mutations.isEmpty else { return }
        suppressingLibraryChanges = true
        suppressLibraryChangeSchedulingUntil = Date().addingTimeInterval(1.0)
        defer { suppressingLibraryChanges = false }
        for mutation in mutations {
            let payload = mutation.payload
            switch mutation.kind {
            case .favoriteAdded, .favoriteRemoved:
                let songID = payload.songID ?? mutation.entityID
                guard let song = WSELibraryBridge.findSong(id: songID, in: library) else { continue }
                let shouldLike = mutation.kind == .favoriteAdded
                if library.isLiked(song) != shouldLike {
                    library.toggleLike(song)
                }
            case .playlistCreated, .playlistUpdated:
                guard let record = payload.playlist else { continue }
                let songs = record.songIDs.compactMap { WSELibraryBridge.findSong(id: $0, in: library) }
                let created = record.createdAt ?? Date()
                let updated = record.updatedAt ?? created
                let playlist = LocalPlaylist(
                    id: mutation.entityID,
                    name: record.name,
                    songs: songs,
                    createdAt: created,
                    updatedAt: updated,
                    description: record.descriptionText
                )
                library.applyCloudPlaylist(playlist)
            case .playlistDeleted:
                library.applyCloudPlaylistDeletion(payload.playlistID ?? mutation.entityID)
            case .playlistRenamed:
                if let name = payload.name {
                    library.renamePlaylist(mutation.entityID, to: name)
                }
            case .songAddedToPlaylist:
                guard let playlistID = payload.playlistID, let songID = payload.songID,
                      let song = WSELibraryBridge.findSong(id: songID, in: library) else { continue }
                _ = library.add(song, to: playlistID)
            case .songRemovedFromPlaylist:
                guard let playlistID = payload.playlistID, let songID = payload.songID else { continue }
                library.remove(songID, from: playlistID)
            case .historyUpdated:
                for record in payload.history ?? [] {
                    guard let song = WSELibraryBridge.findSong(id: record.songID, in: library) else { continue }
                    library.recordPlay(song, at: record.playedAt)
                }
            case .playlistReordered:
                guard let playlistID = payload.playlistID ?? Optional(mutation.entityID),
                      let songIDs = payload.songIDs,
                      let playlist = library.playlist(playlistID) else { continue }
                let byID = Dictionary(uniqueKeysWithValues: playlist.songs.map { ($0.videoId, $0) })
                let ordered = songIDs.compactMap { byID[$0] }
                if ordered.count == playlist.songs.count {
                    library.reorder(playlistID, ordered)
                }
            default:
                break
            }
        }
    }

    // MARK: Legacy LCW channel (artwork, authorization compatibility)

    private func handleLegacyLCW(_ envelope: LCWEnvelope) {
        switch envelope.type {
        case .artworkRequest:
            guard let request = try? envelope.decodePayload(LWArtworkTransfer.self) else { return }
            guard state.preferences.automatic.syncArtwork else { return }
            guard execution.allowsArtworkTransfersNow else {
                // Retry later when power/thermal allow; nothing discarded.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    await MainActor.run { self?.handleLegacyLCW(envelope) }
                }
                return
            }
            Task { [weak self] in
                let data = await WSEArtworkManager.shared.thumbnail(for: request.artworkID, pixelSize: max(64, request.pixelSize))
                await MainActor.run {
                    guard let self, let data else { return }
                    let body = LWArtworkTransfer(artworkID: request.artworkID, data: data, pixelSize: request.pixelSize)
                    guard let reply = try? LCWEnvelope(
                        type: .artworkResponse,
                        originInstallationID: WSEKeychain.installationID,
                        destinationInstallationID: envelope.originInstallationID,
                        accountScope: self.accountScope,
                        body: body
                    ), let dictionary = try? LCWCodec.dictionary(for: reply) else { return }
                    try? self.session.sendRawUserInfo(dictionary)
                }
            }
        case .ping:
            if let pong = Optional(LCWEnvelope(
                type: .pong,
                originInstallationID: WSEKeychain.installationID,
                destinationInstallationID: envelope.originInstallationID,
                correlationID: envelope.messageID
            )), let dictionary = try? LCWCodec.dictionary(for: pong) {
                try? session.sendRawUserInfo(dictionary)
            }
        case .playbackRequest:
            sendPlaybackState(to: envelope.originInstallationID)
        case .playbackSnapshot:
            guard let snapshot = try? envelope.decodePayload(LCWPlaybackSnapshot.self),
                  snapshot.playbackMode == .independent || snapshot.sourceDeviceKind == "Apple Watch" else { return }
            watchPlaybackSnapshot = snapshot.track == nil ? nil : snapshot
        case .streamRequest:
            handleStreamRequest(envelope)
        case .playbackCommand:
            handlePlaybackCommand(envelope)
        case .queueCommand:
            if let body = try? envelope.decodePayload(LCWQueueCommandBody.self),
               case .refresh = body.command {
                sendQueueSnapshot(to: envelope.originInstallationID)
            }
        default:
            break
        }
    }

    /// Resolves a stream URL for the watch so it can stream library songs
    /// without downloading them first.
    // MARK: Playback transfer (iPhone ↔ Apple Watch)

    func transferPlaybackToWatch(song: Song, position: Double) {
        guard pairing.isPaired else { return }
        let track = LCWTrackSnapshot(
            id: song.videoId,
            title: song.title,
            artist: song.artist,
            album: song.albumName ?? "",
            duration: Double(song.durationMs) / 1000,
            artworkID: song.thumbnailUrl,
            providerID: "listenify",
            isExplicit: song.isExplicit == true,
            isLocal: song.isLocalTrack,
            isAvailableOffline: song.isLocalTrack || (library?.offline(song.videoId) != nil)
        )
        sendPlaybackTransfer(LCWPlaybackTransfer(track: track, position: position, direction: .toWatch))
    }

    func transferPlaybackToPhone() {
        guard pairing.isPaired,
              let snapshot = watchPlaybackSnapshot,
              let track = snapshot.track else { return }
        sendPlaybackTransfer(LCWPlaybackTransfer(
            track: track,
            position: snapshot.interpolatedPosition(),
            direction: .toPhone
        ))
    }

    private func sendPlaybackTransfer(_ body: LCWPlaybackTransfer) {
        guard let envelope = try? LCWEnvelope(
            type: .playbackTransfer,
            originInstallationID: WSEKeychain.installationID,
            destinationInstallationID: pairing.credential?.peerDeviceID,
            accountScope: accountScope,
            body: body
        ), let dictionary = try? LCWCodec.dictionary(for: envelope) else { return }
        try? session.sendRawUserInfo(dictionary)
    }

    /// Local downloaded audio the paired Watch can stream from this iPhone.
    func localWatchAudioURL(for songID: String) -> URL? {
        library?.offline(songID)?.url
    }

    private func handleStreamRequest(_ envelope: LCWEnvelope) {
        guard let request = try? envelope.decodePayload(LCWStreamRequest.self),
              !request.songID.isEmpty else { return }
        let requestID = request.requestID
        let songID = request.songID
        let destination = envelope.originInstallationID
        NSLog("WSE_DEBUG phoneStreamRequest got song=%@ paging=%d", songID, activePagedSync == nil ? 0 : 1)
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Stream requests jump ahead of paged library sync work for a
            // short grace window, then paging resumes in the gap.
            self.streamPriorityUntil = Date().addingTimeInterval(0.2)
            var body: LCWStreamResponse
            let candidateURLs = self.localWatchAudioURL(for: songID) == nil ? [] : WatchAudioServer.shared.streamURLs(forSong: songID)
            if let first = candidateURLs.first {
                NSLog("WSE_DEBUG phoneStreamLocal song=%@ url=%@", songID, first.absoluteString)
                body = LCWStreamResponse(
                    requestID: requestID,
                    songID: songID,
                    url: first.absoluteString
                )
                if candidateURLs.count > 1 {
                    body.headers["X-Watch-Stream-URLs"] = candidateURLs.dropFirst().map(\.absoluteString).joined(separator: "\n")
                }
            } else {
                // Resolve off the main actor so playback and UI stay responsive.
                do {
                    let stream = try await Innertube.shared.stream(songID, preferDirectFile: true)
                    body = LCWStreamResponse(
                        requestID: requestID,
                        songID: songID,
                        url: stream.url.absoluteString,
                        headers: stream.headers
                    )
                } catch {
                    body = LCWStreamResponse(
                        requestID: requestID,
                        songID: songID,
                        error: "The song could not be streamed."
                    )
                }
            }
            guard let reply = try? LCWEnvelope(
                type: .streamResponse,
                originInstallationID: WSEKeychain.installationID,
                destinationInstallationID: destination,
                accountScope: self.accountScope,
                body: body
            ), let dictionary = try? LCWCodec.dictionary(for: reply) else { return }
            if !self.session.sendRawInteractive(dictionary) {
                try? self.session.sendRawUserInfo(dictionary)
            }
            // The Watch is taking over playback; do not play on this iPhone too.
            // Pause only after the reply is on its way, so audio resolution
            // and the reply are never delayed by player teardown.
            if let player = self.player, player.isPlaying { player.pause() }
        }
    }

    // MARK: Companion playback bridge (legacy LCW channel)

    /// Called when the app registers its Player. Subscribes once to playback
    /// and library state so the watch receives fresh authoritative snapshots.
    func attachPlayback(player: Player, library: Library) {
        if self.player !== player {
            self.player = player
        }
        self.library = library
        WatchAudioServer.shared.start { songID in
            await MainActor.run {
                guard let url = WSEEngineCoordinator.shared.localWatchAudioURL(for: songID) else { return nil }
                return WatchAudioSource(url: url)
            }
        }
        guard playbackCancellables.isEmpty else { return }
        player.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.pushPlaybackIfChanged() }
            }
            .store(in: &playbackCancellables)
        DJSession.shared.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.pushPlaybackIfChanged() }
            }
            .store(in: &playbackCancellables)
    }

    private func handlePlaybackCommand(_ envelope: LCWEnvelope) {
        guard let body = try? envelope.decodePayload(LCWPlaybackCommandEnvelopeBody.self) else { return }
        do {
            try body.validate(now: Date())
        } catch {
            return
        }
        guard let player else { return }
        switch body.command {
        case .play:
            if let current = player.current, !player.isPlaying { _ = current; player.toggle() }
        case .pause:
            if player.isPlaying { player.toggle() }
        case .toggle:
            if player.current != nil { player.toggle() }
        case .next:
            if player.current != nil { player.next() }
        case .previous:
            if player.current != nil { player.previous() }
        case .seek(let seconds):
            if player.current != nil { player.seek(to: max(0, seconds)) }
        case .setShuffle(let enabled):
            if player.shuffled != enabled { player.toggleShuffle() }
        case .setRepeat(let mode):
            player.repeatMode = {
                switch mode {
                case .off: return .off
                case .one: return .one
                case .all: return .all
                }
            }()
        case .playSong(let id):
            if player.current?.videoId == id {
                if !player.isPlaying { player.toggle() }
            } else if let song = findSong(id) {
                player.play([song], source: .named("Apple Watch", icon: "applewatch"))
            }
        case .playPlaylist(let id):
            _ = AppPlaybackBridge.shared.playPlaylist(id: id)
        case .playAlbum(let id):
            let songs = library?.allLibrarySongs.filter { $0.albumId == id } ?? []
            if !songs.isEmpty { player.play(songs, source: .named("Apple Watch", icon: "applewatch")) }
        case .playArtist(let id):
            let songs = library?.allLibrarySongs.filter { $0.artistId == id } ?? []
            if !songs.isEmpty { player.play(songs, source: .named("Apple Watch", icon: "applewatch")) }
        case .setLiked(let liked):
            if let current = player.current, let library, library.isLiked(current) != liked {
                library.toggleLike(current)
            }
        case .setDJ(let enabled):
            if enabled {
                if !DJSession.shared.isActive { DJSession.shared.start() }
            } else if DJSession.shared.isActive {
                DJSession.shared.stop()
            }
        case .setSmartShuffle(let enabled):
            if enabled {
                if player.shuffleMode != .intelligent { player.selectShuffleMode(.intelligent, enable: true) }
            } else if player.shuffleMode == .intelligent {
                player.selectShuffleMode(.standard, enable: false)
            }
        case .setVolume(let volume):
            player.setOutputVolume(Float(volume))
        case .enableRadioStation:
            break
        }
        sendPlaybackState(to: envelope.originInstallationID)
    }

    private func findSong(_ id: String) -> Song? {
        if let song = library?.allLibrarySongs.first(where: { $0.videoId == id }) { return song }
        if let song = library?.liked.first(where: { $0.videoId == id }) { return song }
        for playlist in library?.playlists ?? [] {
            if let song = playlist.songs.first(where: { $0.videoId == id }) { return song }
        }
        return player?.queue.first(where: { $0.videoId == id })
    }

    private func trackSnapshot(for song: Song) -> LCWTrackSnapshot {
        LCWTrackSnapshot(
            id: song.videoId,
            title: song.title,
            artist: song.artist,
            album: song.albumName ?? "",
            duration: Double(song.durationMs) / 1000,
            artworkID: song.thumbnailUrl,
            providerID: "listenify",
            isExplicit: song.isExplicit == true,
            isLocal: song.isLocalTrack,
            isAvailableOffline: song.isLocalTrack || (library?.offline(song.videoId) != nil)
        )
    }

    private func makePlaybackSnapshot() -> LCWPlaybackSnapshot? {
        guard let player else { return nil }
        playbackRevision = max(playbackRevision + 1, state.syncStatus.libraryRevision > 0 ? 1 : 1)
        let repeatMode: LCWRepeatMode = {
            switch player.repeatMode {
            case .off: return .off
            case .one: return .one
            case .all: return .all
            }
        }()
        let current = player.current
        let liked = current.map { library?.isLiked($0) ?? false } ?? false
        return LCWPlaybackSnapshot(
            track: current.map { trackSnapshot(for: $0) },
            isPlaying: player.isPlaying,
            position: player.position,
            rate: 1,
            timestamp: Date(),
            shuffleEnabled: player.shuffled,
            repeatMode: repeatMode,
            playbackRevision: playbackRevision,
            queueRevision: queueRevision,
            sourceDeviceName: UIDevice.current.name,
            sourceDeviceKind: "iPhone",
            playbackMode: .companion,
            isLiked: liked,
            volume: Double(player.outputVolume),
            djEnabled: DJSession.shared.isActive,
            smartShuffleEnabled: player.shuffleMode == .intelligent
        )
    }

    private func makeQueueSnapshot() -> LCWQueueSnapshot? {
        guard let player else { return nil }
        queueRevision += 1
        let upcoming = Array(player.queue.dropFirst(player.index + 1).prefix(50)).map { trackSnapshot(for: $0) }
        let history = Array(player.queueHistory.suffix(20)).map { trackSnapshot(for: $0) }
        return LCWQueueSnapshot(
            revision: queueRevision,
            currentTrackID: player.current?.videoId,
            upcoming: upcoming,
            history: history,
            shuffleEnabled: player.shuffled,
            djSelections: []
        )
    }

    private func sendPlaybackState(to destinationID: String?) {
        sendPlaybackSnapshot(to: destinationID)
        sendQueueSnapshot(to: destinationID)
    }

    private func sendPlaybackSnapshot(to destinationID: String?) {
        guard pairing.isPaired, let snapshot = makePlaybackSnapshot() else { return }
        guard let envelope = try? LCWEnvelope(
            type: .playbackSnapshot,
            originInstallationID: WSEKeychain.installationID,
            destinationInstallationID: destinationID ?? pairing.credential?.peerDeviceID,
            accountScope: accountScope,
            body: snapshot
        ), let dictionary = try? LCWCodec.dictionary(for: envelope) else { return }
        if !session.sendRawInteractive(dictionary) {
            try? session.sendRawUserInfo(dictionary)
        }
        let signature = "\(snapshot.track?.id ?? "-")|\(snapshot.isPlaying)|\(snapshot.shuffleEnabled)|\(snapshot.repeatMode.rawValue)|\(snapshot.djEnabled)|\(snapshot.smartShuffleEnabled)|\(snapshot.isLiked)"
        lastPlaybackSignature = signature
    }

    private func sendQueueSnapshot(to destinationID: String?) {
        guard pairing.isPaired, let queue = makeQueueSnapshot() else { return }
        guard let envelope = try? LCWEnvelope(
            type: .queueSnapshot,
            originInstallationID: WSEKeychain.installationID,
            destinationInstallationID: destinationID ?? pairing.credential?.peerDeviceID,
            accountScope: accountScope,
            body: queue
        ), let dictionary = try? LCWCodec.dictionary(for: envelope) else { return }
        if !session.sendRawInteractive(dictionary) {
            try? session.sendRawUserInfo(dictionary)
        }
        let signature = ([queue.currentTrackID ?? "-"] + queue.upcoming.map(\.id) + ["|"] + queue.history.map(\.id)).joined(separator: ",")
        lastQueueSignature = signature
    }

    private func pushPlaybackIfChanged() {
        guard pairing.isPaired, let player else { return }
        let snapshot = makePlaybackSnapshot()
        let signature = snapshot.map { "\($0.track?.id ?? "-")|\($0.isPlaying)|\($0.shuffleEnabled)|\($0.repeatMode.rawValue)|\($0.djEnabled)|\($0.smartShuffleEnabled)|\($0.isLiked)" } ?? ""
        if signature != lastPlaybackSignature {
            sendPlaybackSnapshot(to: nil)
            let queueSignature = ([player.current?.videoId ?? "-"] + player.queue.dropFirst(player.index + 1).prefix(50).map(\.videoId) + ["|"] + player.queueHistory.suffix(20).map(\.videoId)).joined(separator: ",")
            if queueSignature != lastQueueSignature {
                sendQueueSnapshot(to: nil)
            }
        }
    }

    // MARK: Diagnostics

    func refreshHealthReport() {
        let activation: WSESessionActivation = session.activation
        healthReport = WSEHealthReport(
            generatedAt: Date(),
            sessionActivationState: activation.rawValue,
            isReachable: session.isReachable,
            isPaired: pairing.isPaired,
            syncState: state.syncStatus.state,
            libraryRevision: libraryRevision,
            watchRevision: watchRevision,
            pendingTransfers: state.queue.pendingCount,
            outstandingAcknowledgment: state.queue.awaitingAcknowledgmentCount,
            snapshotBytes: state.snapshotCompressedBytes,
            importedSongCount: importedSongCount,
            importedPlaylistCount: importedPlaylistCount,
            retryCount: state.queue.tasks.reduce(0) { $0 + $1.attempts },
            lastError: lastError ?? state.syncStatus.lastError ?? pairing.errorMessage,
            recentEvents: state.eventLog.records.suffix(40).map { $0 },
            timings: performance.samples
        )
    }

    func sanitizedDiagnosticsExport() -> String {
        refreshHealthReport()
        let report = healthReport
        var lines: [String] = []
        lines.append("WatchSyncEngine diagnostics (sanitized)")
        lines.append("generated: \(ISO8601DateFormatter().string(from: report.generatedAt))")
        lines.append("session: \(report.sessionActivationState)")
        lines.append("reachable: \(report.isReachable)")
        lines.append("paired: \(report.isPaired)")
        lines.append("syncState: \(report.syncState.rawValue)")
        lines.append("libraryRevision: \(report.libraryRevision)")
        lines.append("watchRevision: \(report.watchRevision)")
        lines.append("pendingTransfers: \(report.pendingTransfers)")
        lines.append("outstandingAck: \(report.outstandingAcknowledgment)")
        lines.append("snapshotBytes: \(report.snapshotBytes)")
        lines.append("importedSongs: \(report.importedSongCount)")
        lines.append("importedPlaylists: \(report.importedPlaylistCount)")
        lines.append("retries: \(report.retryCount)")
        lines.append("lastError: \(report.lastError ?? "none")")
        lines.append("--- recent events ---")
        for event in report.redactedEventLog {
            lines.append("\(ISO8601DateFormatter().string(from: event.timestamp)) \(event.category)/\(event.name)\(event.numberValue.map { String($0) }.map { " \($0)" } ?? "")\(event.textValue.map { " [\($0)]" } ?? "")")
        }
        lines.append("--- timings ---")
        for timing in report.timings {
            lines.append("\(timing.stage): \(String(format: "%.3f", timing.durationSeconds))s bytes=\(timing.bytes)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: DEBUG fault controls

    func debugForceBootstrap() { rebuildWatchLibrary() }
    func debugForceIncremental() { syncNow() }
    func debugSimulateCorruptedSnapshot() {
        faults.corruptNextSnapshot = true
        startBootstrap(reason: "debug-corrupt")
    }
    func debugSimulateMissingAcknowledgment() { faults.dropNextAcknowledgment = true }
    func debugSimulateInterruptedImport() {
        for task in state.queue.tasks where task.kind == .snapshot || task.kind == .snapshotSegment {
            if task.state == .transferring || task.state == .awaitingAck {
                state.queue.update(transferID: task.transferID) { item in
                    item.state = .pending
                    item.failure = "Simulated interruption"
                }
            }
        }
        persist()
        pumpQueue()
    }
    func debugSimulateDuplicateMutation() { faults.duplicateNextMutation = true }
    func debugSimulateOutdatedRevision() { faults.outdatedNextRevision = true }
}

/// Serial background writer for the sync state and authoritative library.
/// Only the newest pending value of each kind is written, so bursts of state
/// changes cannot queue up seconds of JSON encoding.
private final class WSEStoreWriter: @unchecked Sendable {
    private let store: WSEEngineStore
    private let queue = DispatchQueue(label: "com.opentune.ios.watchsync.persistence", qos: .utility)
    private let lock = NSLock()
    private var pendingState: WSEPersistedState?
    private var pendingLibrary: WSESongLibrarySnapshot?
    private var scheduled = false

    init(store: WSEEngineStore) {
        self.store = store
    }

    func submitState(_ state: WSEPersistedState) {
        lock.lock()
        pendingState = state
        let start = markScheduledLocked()
        lock.unlock()
        if start { schedule() }
    }

    func submitLibrary(_ snapshot: WSESongLibrarySnapshot) {
        lock.lock()
        pendingLibrary = snapshot
        let start = markScheduledLocked()
        lock.unlock()
        if start { schedule() }
    }

    private func markScheduledLocked() -> Bool {
        guard !scheduled else { return false }
        scheduled = true
        return true
    }

    private func schedule() {
        queue.async { [weak self] in self?.drain() }
    }

    private func drain() {
        while true {
            lock.lock()
            let state = pendingState
            let library = pendingLibrary
            pendingState = nil
            pendingLibrary = nil
            if state == nil && library == nil {
                scheduled = false
                lock.unlock()
                return
            }
            lock.unlock()
            if let state {
                store.save(state, to: store.stateURL)
            }
            if let library {
                store.save(library, to: store.libraryURL)
            }
        }
    }
}

private struct WSEPreparedSnapshot: Sendable {
    var prototype: WSESnapshotManifest
    var segments: [WSESnapshotManifest]
    var files: [URL]
    var compressedBytes: Int64
}
