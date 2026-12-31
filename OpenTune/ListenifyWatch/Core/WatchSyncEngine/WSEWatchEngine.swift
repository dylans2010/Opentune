import Combine
import Foundation
import os

enum WSEWatchPairingPhase: String, Sendable {
    case unpaired
    case enteringCode
    case verifying
    case paired
}

/// The watch-side WatchSyncEngine. It owns the persisted WSE state, the local
/// authoritative replica, pairing answers, transactional snapshot import,
/// deltas, local mutations, offline audio receipts and diagnostics. All
/// published state is on the main actor; heavy file work runs detached in
/// `WSEWatchProcessing`.
@MainActor
final class WSEWatchEngine {
    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "wse.engine")

    let store: WSEWatchStore
    let session: WSEWatchSessionManager
    let artwork: LWArtworkCache

    private(set) var state: WSEWatchState
    private(set) var librarySnapshot: WSESongLibrarySnapshot?
    private(set) var isBusy = false
    private(set) var isStarted = false

    var onChange: (() -> Void)?
    var onLibraryChanged: ((WSESongLibrarySnapshot?) -> Void)?
    var onAudioChanged: (() -> Void)?
    var onPlaybackUnavailable: ((Bool) -> Void)?

    private var replayGuard = WSEReplayGuard()
    private var pendingProcessing = 0
    private var processingTask: Task<Void, Never>?
    private var assemblyInFlight: String?
    private var assemblyRetryUsed = false
    /// Automatic recovery timer. Sync never gives up while paired.
    private var autoRetryTask: Task<Void, Never>?
    private var autoRetryAttempt = 0
    private var lastAutomaticPairingRequestAt: Date?
    // Paged library sync (play first, sync later).
    private var pageApplyInFlight = false
    private var lastLibraryPageAt: Date?
    private var lastLibraryPublishAt = Date.distantPast
    private var deferredLibraryPublishTask: Task<Void, Never>?

    init(store: WSEWatchStore = WSEWatchStore(), session: WSEWatchSessionManager = .shared, artwork: LWArtworkCache = .shared) {
        self.store = store
        self.session = session
        self.artwork = artwork
        self.state = store.load(WSEWatchState.self, from: store.stateURL) ?? WSEWatchState()
        self.librarySnapshot = store.load(WSESongLibrarySnapshot.self, from: store.libraryURL)
    }

    // MARK: - Derived

    var watchID: String { WSEWatchIdentity.installationID() }
    var isPaired: Bool { state.credential != nil }
    var peerDeviceID: String? {
        guard let id = state.credential?.peerDeviceID, !id.isEmpty else { return nil }
        return id
    }
    var accountScope: String {
        if let scope = state.accountScope, !scope.isEmpty { return scope }
        if let scope = state.credential?.accountScope, !scope.isEmpty { return scope }
        return WSESecurity.sha256Hex("wse-watch-local|\(watchID)")
    }
    var syncState: WSESyncState { state.syncStatus.state }
    var localRevision: Int64 { librarySnapshot?.revision ?? state.localRevision }
    var importedSongCount: Int { librarySnapshot?.songs.count ?? 0 }
    var importedPlaylistCount: Int { librarySnapshot?.playlists.count ?? 0 }
    var pendingMutationCount: Int { state.pendingMutations.count }
    var pendingAudioOfferCount: Int { state.pendingAudioOffers.count }

    var knownDeviceIDs: Set<String> {
        var ids: Set<String> = [watchID]
        if let peer = peerDeviceID { ids.insert(peer) }
        return ids
    }

    var needsInitialLibrary: Bool { librarySnapshot == nil }
    /// True while the library is still arriving in small background pages.
    var isPagedSyncIncomplete: Bool { state.pagedSyncIncomplete }

    /// The user-visible setup/sync phase. Derived from persisted state only;
    /// nothing here is fabricated.
    var phaseTitle: String {
        if !isPaired { return state.pairingError == nil ? "Waiting for iPhone" : "Needs Attention" }
        if state.syncStatus.state == .failed { return "Needs Attention" }
        if state.pagedSyncIncomplete {
            return "Syncing library in background"
        }
        if let progress = state.snapshotProgress {
            if progress.isComplete { return "Importing playlists and songs" }
            if progress.receivedCount == 0 {
                return session.isReachable ? "Preparing your library" : "Waiting for iPhone"
            }
            return "Transferring your music library"
        }
        if librarySnapshot == nil {
            return session.isReachable ? "Connected to iPhone" : "Waiting for iPhone"
        }
        switch state.syncStatus.state {
        case .applyingPendingChanges, .recovering:
            return "Applying recent changes"
        case .transferringSnapshot, .validatingSnapshot, .importingSnapshot, .awaitingAcknowledgment,
             .preparingSnapshot, .compressingSnapshot, .queuedForTransfer:
            return "Finishing setup"
        case .synchronized:
            return "Ready to listen"
        case .waitingForConnectivity, .waitingForExecution:
            return "Ready to listen"
        default:
            return "Connected to iPhone"
        }
    }

    var phaseDetail: String {
        if !isPaired {
            return state.pairingError ?? "Open Listenify on your iPhone, choose Listenify Connect and tap Pair Apple Watch."
        }
        if let error = state.lastError, state.syncStatus.state == .failed {
            return error
        }
        if let progress = state.snapshotProgress {
            if progress.isComplete { return "Your progress has been saved. Finishing library import." }
            if progress.receivedCount == 0 {
                return session.isReachable ? "Waiting for transfer." : "Sync will continue when available."
            }
            let received = ByteCountFormatter.string(fromByteCount: progress.receivedBytes, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: max(progress.prototype.compressedSize, progress.receivedBytes), countStyle: .file)
            return "\(received) of \(total) · part \(progress.receivedCount) of \(progress.segmentCount)"
        }
        if librarySnapshot == nil {
            return session.isReachable ? "Waiting for transfer." : "Sync will continue when available."
        }
        switch state.syncStatus.state {
        case .applyingPendingChanges, .recovering:
            return "Applying recent changes from your iPhone."
        case .failed:
            return state.lastError ?? "The last sync step did not finish."
        default:
            return "Your progress has been saved."
        }
    }

    /// Real measurable progress, or nil when progress cannot be measured.
    var progressFraction: Double? {
        if let progress = state.snapshotProgress {
            if progress.prototype.compressedSize > 0 {
                return min(1, max(0, Double(progress.receivedBytes) / Double(progress.prototype.compressedSize)))
            }
            return min(1, max(0, Double(progress.receivedCount) / Double(max(1, progress.segmentCount))))
        }
        if isPaired, librarySnapshot != nil, state.syncStatus.state == .synchronized { return 1 }
        return nil
    }

    var shouldShowSyncScreen: Bool {
        guard isPaired else { return false }
        if state.hasDismissedSyncScreen { return false }
        if librarySnapshot == nil { return true }
        if state.snapshotProgress != nil { return true }
        if state.syncStatus.state.isWorking { return true }
        return false
    }

    var isReachable: Bool { session.isReachable }

    // MARK: - Lifecycle

    /// Loads persisted data, migrates a legacy pairing when provable, resumes
    /// interrupted imports and announces the current state. Cheap and
    /// idempotent; heavy work runs off the main thread.
    func start() {
        store.prepare()
        session.configure(incomingDirectory: store.incomingURL)
        guard !isStarted else { return }
        isStarted = true
        migrateLegacyIfNeeded()
        if librarySnapshot != nil {
            state.syncStatus.watchRevision = librarySnapshot?.revision ?? state.localRevision
        }
        resumePendingWork()
        publish(persist: true)
    }

    private func resumePendingWork() {
        // Files the delegate moved to disk before the app was suspended are
        // processed again; processing is idempotent per transfer.
        let pending = session.pendingIncomingRecords()
        for record in pending where !isFileAlreadyProcessed(record) {
            enqueueFile(record)
        }
        if let progress = state.snapshotProgress, progress.isComplete, assemblyInFlight != progress.snapshotID {
            runAssembly(progress)
        }
        if isPaired {
            sendHello()
            if state.migratedFromLegacy {
                sendStateReport()
            }
            flushPendingMutationsIfNeeded()
        } else {
            sendAutomaticPairingRequest()
        }
    }

    /// Asks the iPhone to start automatic pairing. The iPhone accepts only
    /// when Automatic Watch Sync is on and answers with an internal challenge
    /// that this watch confirms without showing a code screen.
    private func sendAutomaticPairingRequest(force: Bool = false) {
        guard !isPaired else { return }
        if !force, let last = lastAutomaticPairingRequestAt, Date().timeIntervalSince(last) < 5 { return }
        lastAutomaticPairingRequestAt = Date()
        let identity = WSEWatchIdentity.deviceIdentity()
        let body = WSEPairingRequest(
            sessionID: UUID().uuidString,
            nonce: UUID().uuidString,
            initiatorDeviceID: watchID,
            accountScope: nil,
            expiresAt: Date().addingTimeInterval(WSEConstants.pairingCodeLifetime),
            device: identity,
            capabilities: WSEWatchIdentity.capabilities()
        )
        guard let envelope = try? WSEEnvelope(
            type: .pairingRequest,
            originDeviceID: watchID,
            destinationDeviceID: nil,
            expiresAt: body.expiresAt,
            requiresAcknowledgement: true,
            body: body
        ) else { return }
        _ = session.sendDurable(envelope)
        log("pairing", "automaticRequest")
    }

    private func isFileAlreadyProcessed(_ record: WSEIncomingFileRecord) -> Bool {
        if let progress = state.snapshotProgress,
           let index = record.segmentIndex,
           progress.received[index]?.transferID == record.transferID {
            return true
        }
        if record.kind == WSETransferKind.audio.rawValue,
           let transferID = record.transferID {
            return state.audioDownloads.contains { $0.transferID == transferID }
        }
        return false
    }

    func handleConnection(_ facts: WSEWatchConnectionFacts) {
        let reachable = facts.activation == .activated && facts.isReachable
        onPlaybackUnavailable?(!reachable && isPaired)
        if reachable, isPaired {
            sendHello()
            sendStateReport()
            flushPendingMutationsIfNeeded()
            let records = session.pendingIncomingRecords()
            for record in records where !isFileAlreadyProcessed(record) {
                enqueueFile(record)
            }
            if let progress = state.snapshotProgress, progress.isComplete, assemblyInFlight != progress.snapshotID {
                runAssembly(progress)
            }
            if librarySnapshot == nil || state.syncStatus.state == .failed || pagedSyncStalled() {
                scheduleAutoRetry(delay: 2)
            }
        } else if reachable {
            sendAutomaticPairingRequest()
        }
        publish(persist: false)
    }

    func handleAppForeground() {
        migrateLegacyIfNeeded()
        resumePendingWork()
        if isPaired {
            sendStateReport()
            if librarySnapshot == nil || state.syncStatus.state == .failed || state.snapshotProgress != nil || pagedSyncStalled() {
                scheduleAutoRetry(delay: 2)
            }
        } else {
            sendAutomaticPairingRequest()
        }
    }

    /// Called by the watchOS background refresh task to keep syncing even when
    /// the app is not on screen.
    func handleBackgroundRefresh() {
        guard isPaired else {
            sendAutomaticPairingRequest(force: true)
            return
        }
        resumePendingWork()
        sendHello()
        sendStateReport()
        if librarySnapshot == nil || state.syncStatus.state == .failed || state.snapshotProgress != nil || pagedSyncStalled() {
            sendSnapshotRequest(reason: "background-refresh", full: true)
            scheduleAutoRetry()
        }
    }

    /// The person can leave the sync screen; the operation keeps running.
    func dismissSyncScreen() {
        state.hasDismissedSyncScreen = true
        publish(persist: true)
    }

    // MARK: - Persistence helpers

    private func publish(persist: Bool = true) {
        if persist {
            store.save(state, to: store.stateURL)
        }
        onChange?()
    }

    private func log(_ category: String, _ name: String, number: Double? = nil, text: String? = nil) {
        state.eventLog.log(category, name, number: number, text: text)
    }

    private func recordTiming(_ stage: String, start: Date, bytes: Int64 = 0) {
        let sample = WSETimingSample(stage: stage, durationSeconds: max(0, Date().timeIntervalSince(start)), bytes: bytes)
        state.timings.append(sample)
        if state.timings.count > 60 {
            state.timings.removeFirst(state.timings.count - 60)
        }
    }

    private func setSyncState(_ newState: WSESyncState) {
        state.syncStatus.state = newState
        state.syncStatus.updatedAt = Date()
    }

    private func fail(_ message: String, state newState: WSESyncState? = nil) {
        // Identical consecutive failures are deduplicated: the UI shows the
        // error once instead of re-alerting on every retry cycle.
        if state.lastError == message, state.syncStatus.state == .failed {
            if let newState { setSyncState(newState) }
            scheduleAutoRetry()
            return
        }
        state.lastError = message
        state.syncStatus.lastError = message
        if let newState { setSyncState(newState) }
        log("error", "failure", text: String(message.prefix(40)))
        scheduleAutoRetry()
    }

    /// Keeps trying to converge with the paired iPhone. There is no attempt
    /// limit and no time limit; only unpairing stops the loop.
    private func scheduleAutoRetry(delay: TimeInterval? = nil) {
        guard isPaired, autoRetryTask == nil else { return }
        let seconds = delay ?? min(30, 2 * pow(2, Double(min(autoRetryAttempt, 4))))
        autoRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.autoRetryTask = nil
                guard self.isPaired else { return }
                self.performAutomaticRecovery()
            }
        }
    }

    private func performAutomaticRecovery() {
        guard isPaired else { return }
        autoRetryAttempt += 1
        sendHello()
        sendStateReport()
        flushPendingMutationsIfNeeded()
        let needsSnapshot = librarySnapshot == nil
            || state.syncStatus.state == .failed
            || state.snapshotProgress != nil
            || pagedSyncStalled()
        if needsSnapshot {
            sendSnapshotRequest(reason: "auto-retry", full: true)
        }
        log("sync", "autoRetry", number: Double(autoRetryAttempt))
        if needsSnapshot {
            scheduleAutoRetry()
        }
    }

    // MARK: - Pairing

    /// The watch types the six-digit code shown on the iPhone.
    func submitPairingCode(_ digits: String) {
        let cleaned = digits.filter(\.isNumber)
        guard cleaned.count == 6 else {
            state.pairingError = "Type the six-digit code from your iPhone."
            publish()
            return
        }
        guard !isPaired else { return }
        state.pairingError = nil
        state.lastError = nil
        setSyncState(.verifyingPairing)
        log("pairing", "codeSubmitted")
        publish()
        let confirmation = WSEPairingConfirmation(
            sessionID: "",
            code: cleaned,
            deviceID: watchID,
            accepted: true,
            device: WSEWatchIdentity.deviceIdentity(),
            capabilities: WSEWatchIdentity.capabilities()
        )
        guard let envelope = try? WSEEnvelope(
            type: .pairingResponse,
            originDeviceID: watchID,
            requiresAcknowledgement: true,
            body: confirmation
        ) else {
            state.pairingError = "The code could not be sent."
            setSyncState(.awaitingPairing)
            publish()
            return
        }
        if !session.sendDurable(envelope) {
            // The session queues it as soon as it activates; the code stays
            // retryable from the same screen.
            log("pairing", "codeQueued")
            publish()
        }
        publish(persist: false)
    }

    func cancelVerification() {
        guard !isPaired else { return }
        state.pairingError = nil
        if state.syncStatus.state == .verifyingPairing {
            setSyncState(.unpaired)
        }
        publish()
    }

    private func handlePairingApproved(_ envelope: WSEEnvelope) {
        guard let approval = try? envelope.decodePayload(WSEPairingApproval.self) else {
            state.pairingError = "The pairing answer could not be read."
            setSyncState(.unpaired)
            publish()
            return
        }
        guard let secret = Data(base64Encoded: approval.secretBase64), secret.count >= 16 else {
            state.pairingError = "The pairing key was not valid. Start again."
            setSyncState(.unpaired)
            publish()
            return
        }
        guard WSEWatchKeychain.set(secret, account: WSEConstants.keychainPairingSecret) else {
            state.pairingError = "The pairing key could not be stored."
            setSyncState(.unpaired)
            publish()
            return
        }
        let negotiated = approval.negotiated ?? WSECapabilities()
        let credential = WSEPairingCredential(
            peerDeviceID: approval.responderDeviceID,
            peerDevice: approval.device,
            accountScope: approval.accountScope,
            pairedAt: Date(),
            negotiated: negotiated,
            grantID: approval.grantID
        )
        state.credential = credential
        state.peerDevice = approval.device
        state.accountScope = approval.accountScope
        state.negotiated = negotiated
        state.pairingError = nil
        state.lastError = nil
        state.retryCount = 0
        state.hasDismissedSyncScreen = librarySnapshot == nil ? false : state.hasDismissedSyncScreen
        state.migratedFromLegacy = false
        state.syncStatus = WSESyncStatusRecord(
            state: .paired,
            libraryRevision: localRevision,
            watchRevision: localRevision,
            lastSyncAt: state.lastSyncAt,
            lastSnapshotID: state.importedSnapshotID
        )
        log("pairing", "approved")
        publish()
        sendHello()
        scheduleAutoRetry(delay: 2)
        // The iPhone starts the initial bootstrap as soon as pairing succeeds.
        // A snapshot request is sent only when no transfer shows up after a
        // failure; requestSync covers that path.
    }

    private func handlePairingRejected(_ envelope: WSEEnvelope) {
        guard !isPaired else { return }
        state.pairingError = envelope.rejectReason ?? "The code did not match. Check both screens."
        setSyncState(.awaitingPairing)
        log("pairing", "rejected")
        publish()
    }

    func unpairFromWatch() {
        guard isPaired else {
            state.pairingError = nil
            state.syncStatus = WSESyncStatusRecord(state: .unpaired)
            publish()
            return
        }
        if let credential = state.credential {
            let removal = WSEDeviceRemovalBody(installationID: credential.peerDeviceID, removeLocalData: true, revokedGrantID: credential.grantID)
            if let envelope = try? WSEEnvelope(
                type: .deviceRemoval,
                originDeviceID: watchID,
                destinationDeviceID: peerDeviceID,
                accountScope: credential.accountScope,
                requiresAcknowledgement: true,
                body: removal
            ) {
                _ = session.sendDurable(envelope)
            }
        }
        wipePairing(reason: "This Apple Watch was unpaired from Listenify.")
    }

    func handleRemoteRemoval() {
        wipePairing(reason: "This Apple Watch was removed from Listenify.")
    }

    private func wipePairing(reason: String) {
        WSEWatchKeychain.remove(account: WSEConstants.keychainPairingSecret)
        WSEWatchKeychain.remove(account: WSEConstants.keychainAuthorization)
        WSEWatchKeychain.remove(account: LCWIdentity.keychainAuthorizationAccount, service: LCWIdentity.keychainService)
        UserDefaults.standard.removeObject(forKey: LCWIdentity.accountScopeDefaultsKey)
        UserDefaults.standard.removeObject(forKey: LCWIdentity.pairingStateDefaultsKey)
        cleanupSnapshotFiles()
        store.removeAllAudio()
        artwork.purge()
        state.credential = nil
        state.peerDevice = nil
        state.negotiated = nil
        state.accountScope = nil
        state.migratedFromLegacy = false
        state.pendingMutations = []
        state.audioDownloads = []
        state.pendingAudioOffers = []
        state.snapshotProgress = nil
        state.importedSnapshotID = nil
        state.lastSnapshotAck = nil
        state.lastSnapshotTransferID = nil
        state.preferences = LCWSyncPreferences()
        cancelAutoRetry()
        state.syncStatus = WSESyncStatusRecord(state: .unpaired)
        state.pairingError = reason
        state.lastError = nil
        librarySnapshot = nil
        try? FileManager.default.removeItem(at: store.libraryURL)
        onLibraryChanged?(nil)
        onAudioChanged?()
        log("pairing", "revoked")
        publish()
    }

    /// Legacy LCW pairing migration. The old pairing secret lives only on the
    /// watch; the iPhone has the previously registered installation and
    /// account scope. Migration trusts that existing registration under
    /// Apple's already-authenticated WCSession and immediately asks for a
    /// replacement snapshot, so no new code is needed for internal beta
    /// users. If the stored scope or iPhone identity is missing the old
    /// credentials cannot be validated and a new code is required.
    private func migrateLegacyIfNeeded() {
        guard state.credential == nil, !state.migratedFromLegacy, !isPaired else { return }
        let defaults = UserDefaults.standard
        guard let rawState = defaults.string(forKey: LCWIdentity.pairingStateDefaultsKey),
              let legacyState = LCWPairingState(rawValue: rawState), legacyState.isPaired else { return }
        guard WSEWatchKeychain.legacyPairingSecret() != nil else {
            state.pairingError = "Your previous pairing key is missing. Enter a new code from your iPhone."
            return
        }
        guard let scope = defaults.string(forKey: LCWIdentity.accountScopeDefaultsKey), !scope.isEmpty else {
            state.pairingError = "Your previous pairing cannot be restored securely. Enter a new code from your iPhone."
            return
        }
        var peerID: String?
        var peerDevice: WSEDeviceIdentity?
        if let data = defaults.data(forKey: "lcw.watch.device"),
           let legacyDevice = try? LCWCodec.decode(LCWDeviceInfo.self, from: data),
           !legacyDevice.installationID.isEmpty {
            peerID = legacyDevice.installationID
            peerDevice = WSEDeviceIdentity(
                installationID: legacyDevice.installationID,
                deviceName: legacyDevice.deviceName,
                modelIdentifier: legacyDevice.modelIdentifier,
                systemVersion: legacyDevice.systemVersion,
                appVersion: legacyDevice.appVersion,
                buildNumber: legacyDevice.buildNumber,
                role: .iPhone,
                lastSyncAt: legacyDevice.lastSyncAt
            )
        }
        guard let peerID else {
            state.pairingError = "This Apple Watch needs a new pairing code. Generate one in Listenify Connect on your iPhone."
            publish()
            return
        }
        let legacy = WSEPairingMigration.LegacyWatchRecord(
            installationID: peerID,
            accountScope: scope,
            deviceName: peerDevice?.deviceName,
            modelIdentifier: peerDevice?.modelIdentifier,
            systemVersion: peerDevice?.systemVersion,
            appVersion: peerDevice?.appVersion,
            buildNumber: peerDevice?.buildNumber,
            lastSyncAt: state.lastSyncAt
        )
        guard let result = WSEPairingMigration.migrate(legacy: legacy, secretAvailable: true) else {
            state.pairingError = "Your previous pairing cannot be restored securely. Enter a new code from your iPhone."
            publish()
            return
        }
        // Copy the legacy secret under the WSE keychain account so the
        // relationship has one key location from now on.
        if let legacySecret = WSEWatchKeychain.legacyPairingSecret() {
            _ = WSEWatchKeychain.set(legacySecret, account: WSEConstants.keychainPairingSecret)
        }
        state.credential = result.credential
        state.peerDevice = peerDevice
        state.accountScope = scope
        state.negotiated = WSECapabilities()
        state.migratedFromLegacy = true
        state.pairingError = nil
        state.syncStatus.state = .paired
        state.syncStatus.watchRevision = localRevision
        log("pairing", "migratedLegacy")
        publish()
    }

    // MARK: - Outgoing WSE helpers

    private func baseEnvelope(type: WSEMessageType, requiresAcknowledgement: Bool = false) -> WSEEnvelope? {
        WSEEnvelope(
            type: type,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: requiresAcknowledgement
        )
    }

    func sendHello() {
        guard isPaired else { return }
        let body = WSEHelloBody(device: WSEWatchIdentity.deviceIdentity(), capabilities: WSEWatchIdentity.capabilities())
        guard let envelope = try? WSEEnvelope(
            type: .hello,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            body: body
        ) else { return }
        _ = session.sendDurable(envelope)
        log("sync", "hello")
    }

    private func sendHelloReply(to deviceID: String) {
        let body = WSEHelloBody(device: WSEWatchIdentity.deviceIdentity(), capabilities: WSEWatchIdentity.capabilities())
        guard let envelope = try? WSEEnvelope(
            type: .helloReply,
            originDeviceID: watchID,
            destinationDeviceID: deviceID,
            accountScope: accountScope,
            body: body
        ) else { return }
        _ = session.sendDurable(envelope)
    }

    func deviceState() -> WSEDeviceState {
        WSEDeviceState(
            installationID: watchID,
            libraryRevision: localRevision,
            watchRevision: localRevision,
            syncState: state.syncStatus.state,
            pendingMutationCount: state.pendingMutations.count,
            importedSongCount: importedSongCount,
            importedPlaylistCount: importedPlaylistCount,
            availableStorageBytes: LWCapabilitiesDetector.availableStorage(),
            lastSyncAt: state.lastSyncAt,
            lastError: state.lastError,
            reportedAt: Date()
        )
    }

    func sendStateReport() {
        guard isPaired else { return }
        let report = deviceState()
        guard let envelope = try? WSEEnvelope(
            type: .stateReport,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            body: report
        ) else { return }
        _ = session.sendDurable(envelope)
        log("sync", "stateReport", number: Double(report.watchRevision))
    }

    private func cancelAutoRetry() {
        autoRetryTask?.cancel()
        autoRetryTask = nil
        autoRetryAttempt = 0
    }

    private func sendSnapshotRequest(reason: String, full: Bool) {
        guard isPaired else { return }
        guard let envelope = try? WSEEnvelope(
            type: .snapshotRequest,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            body: WSESnapshotRequestBody(reason: reason, full: full)
        ) else { return }
        _ = session.sendDurable(envelope)
        log("sync", "snapshotRequest", text: full ? "full" : "delta")
    }

    /// The iPhone sent an inline snapshot blob that could not be decoded.
    /// Ask for a fresh snapshot through the durable path — bounded by the
    /// same retry budget as import failures so a deterministic codec bug
    /// cannot loop forever.
    func reportMalformedInlineSnapshot() {
        guard isPaired else { return }
        state.retryCount += 1
        sendSnapshotRequest(reason: "inline-malformed", full: true)
        scheduleAutoRetry()
        publish()
    }

    /// Manual "Sync Now": ask for reconciliation rather than a full resend.
    func requestSync() {
        guard isPaired else { return }
        if state.pagedSyncIncomplete {
            sendHello()
            sendStateReport()
            if pagedSyncStalled() {
                sendSnapshotRequest(reason: "manual-sync", full: true)
            }
            return
        }
        if let progress = state.snapshotProgress, progress.isComplete, assemblyInFlight != progress.snapshotID {
            runAssembly(progress)
        }
        sendHello()
        sendStateReport()
        flushPendingMutationsIfNeeded()
    }

    /// Explicit "Send New Snapshot": asks the iPhone for a replacement snapshot.
    func requestRebuild() {
        guard isPaired else { return }
        state.retryCount = 0
        state.lastError = nil
        state.pairingError = nil
        publish()
        sendSnapshotRequest(reason: "manual-rebuild", full: true)
    }

    // MARK: - Inbound WSE messages

    func handleWSE(_ envelope: WSEEnvelope) {
        guard replayGuard.accept(envelope.messageID) else { return }
        let context = WSEValidationContext(
            accountScope: envelope.type.isPairingHandshake ? nil : (isPaired ? accountScope : nil),
            knownDeviceIDs: envelope.type.isPairingHandshake ? [] : knownDeviceIDs,
            localDeviceID: watchID
        )
        do {
            try envelope.validate(context)
        } catch {
            Self.logger.error("rejected WSE envelope \(envelope.type.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            LWDiagnostics.shared.increment("wseRejected")
            return
        }
        if !isPaired, !envelope.type.isPairingHandshake {
            // Authorization/hello before pairing is completed locally is fine
            // only for hello/helloReply used by the iPhone; other work waits.
            switch envelope.type {
            case .hello, .helloReply, .deviceRemoval:
                break
            default:
                return
            }
        }
        switch envelope.type {
        case .pairingChallenge:
            if !isPaired, let challenge = try? envelope.decodePayload(WSEPairingChallenge.self) {
                log("pairing", "automaticChallengeReceived")
                submitPairingCode(challenge.confirmationCode)
            }
        case .pairingApproved:
            handlePairingApproved(envelope)
        case .pairingRejected:
            handlePairingRejected(envelope)
        case .pairingRevoked, .deviceRemoval:
            handleRemoteRemoval()
        case .hello:
            if let body = try? envelope.decodePayload(WSEHelloBody.self) {
                updatePeer(body)
                sendHelloReply(to: body.device.installationID)
            }
        case .helloReply, .capabilityReport:
            if let body = try? envelope.decodePayload(WSEHelloBody.self) {
                updatePeer(body)
            }
            if state.migratedFromLegacy {
                sendStateReport()
            }
        case .snapshotManifest:
            handleSnapshotManifest(envelope)
        case .libraryPage:
            if let page = try? envelope.decodePayload(WSELibraryPage.self) {
                handleLibraryPage(page)
            }
        case .libraryPageAck:
            break
        case .deltaBatch:
            if let delta = try? envelope.decodePayload(WSELibraryDelta.self) {
                handleDelta(delta)
            }
        case .mutationAck:
            if let ack = try? envelope.decodePayload(WSEMutationAck.self) {
                handleMutationAck(ack)
            }
        case .fileOffer:
            if let offer = try? envelope.decodePayload(WSEFileOffer.self) {
                handleFileOffer(offer)
            }
        case .settingsUpdate:
            if let update = try? envelope.decodePayload(LCWSettingsUpdate.self) {
                handleSettingsUpdate(update)
            }
        case .ping:
            if let pong = baseEnvelope(type: .pong) {
                _ = session.sendDurable(pong)
            }
        case .pong:
            break
        default:
            break
        }
        LWDiagnostics.shared.increment("wseInbound")
    }

    private func updatePeer(_ body: WSEHelloBody) {
        var changed = false
        if state.peerDevice != body.device {
            state.peerDevice = body.device
            changed = true
        }
        if let credential = state.credential, credential.peerDeviceID.isEmpty, !body.device.installationID.isEmpty {
            var copy = credential
            copy.peerDeviceID = body.device.installationID
            state.credential = copy
            changed = true
        }
        if state.negotiated != body.capabilities {
            state.negotiated = body.capabilities
            changed = true
        }
        if changed { publish() }
    }

    /// Changes the watch-local Server Stream preference.
    func updateServerStream(_ enabled: Bool) {
        guard (state.preferences.automatic.serverStream ?? true) != enabled else { return }
        state.preferences.automatic.serverStream = enabled
        publish()
    }

    /// Changes the selected Listenify watch face. The choice is stored in the
    /// watch preferences and shared with the widget extension through the
    /// App Group.
    func updateWatchFace(presetID: String, lookRaw: String) {
        guard state.preferences.automatic.watchFacePreset != presetID
            || state.preferences.automatic.watchFaceLook != lookRaw else { return }
        state.preferences.automatic.watchFacePreset = presetID
        state.preferences.automatic.watchFaceLook = lookRaw
        publish()
    }

    private func handleSettingsUpdate(_ update: LCWSettingsUpdate) {
        var preferences = update.preferences
        preferences.playbackMode = update.playbackMode
        state.preferences = preferences
        if update.preferences.automatic.downloadNewEligibleMusic {
            applyOfflineSelection(update.preferences.syncedTrackIDs)
        } else {
            // Streaming from iPhone: keep the watch storage empty.
            applyOfflineSelection([])
        }
        log("settings", "updated")
        publish()
        sendStateReport()
    }

    // MARK: - Snapshot import

    private func importPolicy() -> WSESnapshotImportPolicy {
        let measurement = LWCapabilitiesDetector.storageMeasurement(capacityOf: store.directory)
        return WSESnapshotImportPolicy(
            supportedProtocolVersion: WSEConstants.protocolVersion,
            supportedSchemaVersion: WSEConstants.schemaVersion,
            expectedAccountScope: accountScope,
            expectedSourceDeviceID: peerDeviceID,
            expectedDestinationDeviceID: watchID,
            availableBytes: measurement.availableBytes ?? 0,
            availableBytesReliable: measurement.isReliable,
            maximumUncompressedBytes: WSEConstants.maximumSnapshotBytes
        )
    }

    private func handleSnapshotManifest(_ envelope: WSEEnvelope) {
        guard let prototype = try? envelope.decodePayload(WSESnapshotManifest.self) else { return }
        if state.importedSnapshotID == prototype.snapshotID, librarySnapshot != nil, localRevision >= prototype.baseRevision {
            // Duplicate announcement of an imported snapshot: ignore.
            return
        }
        if let existing = state.snapshotProgress, existing.snapshotID != prototype.snapshotID {
            cleanupSnapshotFiles()
            state.snapshotProgress = nil
        }
        if state.snapshotProgress == nil {
            state.snapshotProgress = WSEWatchSnapshotProgress(
                snapshotID: prototype.snapshotID,
                prototype: prototype,
                received: [:],
                startedAt: Date(),
                updatedAt: Date()
            )
            state.hasDismissedSyncScreen = false
            setSyncState(.transferringSnapshot)
            log("bootstrap", "manifest", number: Double(prototype.segmentCount))
            publish()
        } else if var progress = state.snapshotProgress, progress.received.isEmpty {
            progress.prototype = prototype
            state.snapshotProgress = progress
            publish()
        }
    }

    // MARK: - Inline snapshot (sendMessageData fast path)

    /// Handles a self-contained snapshot blob delivered over
    /// `WCSession.sendMessageData`. Same validation and commit path as the
    /// segmented file flow; only the transport differs.
    func handleInlineSnapshot(manifest: WSESnapshotManifest, compressedData: Data) {
        guard isPaired else { return }
        if state.importedSnapshotID == manifest.snapshotID, librarySnapshot != nil, localRevision >= manifest.baseRevision {
            // Duplicate delivery: acknowledge again without re-importing.
            let receipt = WSETransferReceipt(
                transferID: "",
                snapshotID: manifest.snapshotID,
                kind: .snapshot,
                state: .complete,
                bytes: Int64(compressedData.count),
                checksum: manifest.checksum,
                importedRevision: localRevision,
                importedSongCount: importedSongCount,
                importedPlaylistCount: importedPlaylistCount
            )
            sendSnapshotAck(receipt)
            return
        }
        if let existing = state.snapshotProgress, existing.snapshotID != manifest.snapshotID {
            cleanupSnapshotFiles()
            state.snapshotProgress = nil
        }
        if state.snapshotProgress == nil {
            state.snapshotProgress = WSEWatchSnapshotProgress(
                snapshotID: manifest.snapshotID,
                prototype: manifest,
                received: [:],
                startedAt: Date(),
                updatedAt: Date()
            )
            state.hasDismissedSyncScreen = false
        }
        setSyncState(.validatingSnapshot)
        isBusy = true
        WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
        publish()

        let policy = importPolicy()
        let transactionDirectory = store.transactionDirectory
        let libraryURL = store.libraryURL
        let snapshotID = manifest.snapshotID
        let compressedBytes = Int64(compressedData.count)
        let started = Date()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<WSESongLibrarySnapshot, Error>
            do {
                let snapshot = try WSESnapshotImporter.decode(
                    compressedData: compressedData,
                    manifest: manifest,
                    policy: policy
                )
                _ = try WSEWatchProcessing.commitDecoded(
                    snapshot,
                    transactionID: snapshotID,
                    transactionDirectory: transactionDirectory,
                    libraryURL: libraryURL
                )
                result = .success(snapshot)
            } catch {
                result = .failure(error)
            }
            let elapsed = Date().timeIntervalSince(started)
            await MainActor.run {
                self?.finishInlineImport(result, manifest: manifest, elapsed: elapsed, compressedBytes: compressedBytes)
            }
        }
    }

    private func finishInlineImport(_ result: Result<WSESongLibrarySnapshot, Error>, manifest: WSESnapshotManifest, elapsed: TimeInterval, compressedBytes: Int64) {
        recordTiming("snapshotImport", start: Date().addingTimeInterval(-elapsed), bytes: compressedBytes)
        switch result {
        case .success(let snapshot):
            librarySnapshot = snapshot
            state.localRevision = snapshot.revision
            state.importedSnapshotID = manifest.snapshotID
            state.snapshotProgress = nil
            state.syncStatus.libraryRevision = snapshot.revision
            state.syncStatus.watchRevision = snapshot.revision
            state.syncStatus.lastSnapshotID = manifest.snapshotID
            state.syncStatus.lastSyncAt = Date()
            state.lastSyncAt = Date()
            state.syncStatus.lastError = nil
            state.lastError = nil
            state.retryCount = 0
            cancelAutoRetry()
            state.pairingError = nil
            state.hasDismissedSyncScreen = true
            state.syncStatus.state = .applyingPendingChanges
            state.syncStatus.updatedAt = Date()
            let receipt = WSETransferReceipt(
                transferID: "",
                snapshotID: manifest.snapshotID,
                kind: .snapshot,
                state: .complete,
                bytes: compressedBytes,
                checksum: manifest.checksum,
                importedRevision: snapshot.revision,
                importedSongCount: snapshot.songs.count,
                importedPlaylistCount: snapshot.playlists.count
            )
            state.lastSnapshotAck = receipt
            state.lastSnapshotTransferID = receipt.transferID
            log("bootstrap", "inlineImported", number: Double(snapshot.songs.count))
            persistAndCommitLibrary(snapshot)
            onLibraryChanged?(snapshot)
            sendSnapshotAck(receipt)
            setSyncState(.synchronized)
            sendStateReport()
            flushPendingMutationsIfNeeded()
            isBusy = pendingProcessing > 0
            WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
            publish()
        case .failure(let error):
            var message = error.localizedDescription
            if WSEWatchProcessing.isOutOfSpace(error) {
                let measurement = LWCapabilitiesDetector.storageMeasurement(capacityOf: store.directory)
                let freeText = measurement.availableBytes.map {
                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                } ?? "an unknown amount of"
                message = "Not enough storage for the library import (\(freeText) free)."
            }
            fail(message, state: .failed)
            let receipt = WSETransferReceipt(
                transferID: "",
                snapshotID: manifest.snapshotID,
                kind: .snapshot,
                state: .failed,
                bytes: compressedBytes,
                error: message
            )
            state.snapshotProgress = nil
            state.retryCount += 1
            persistOnly()
            sendSnapshotAck(receipt)
            sendStateReport()
            sendSnapshotRequest(reason: "inline-import-failed", full: true)
            scheduleAutoRetry()
            log("bootstrap", "inlineImportFailed", number: Double(state.retryCount))
            isBusy = pendingProcessing > 0
            WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
            publish()
        }
    }

    // MARK: - Incoming files

    func handleIncomingFile(_ record: WSEIncomingFileRecord) {
        enqueueFile(record)
    }

    private func enqueueFile(_ record: WSEIncomingFileRecord) {
        pendingProcessing += 1
        isBusy = true
        WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
        let kind = record.kind ?? (record.manifestData != nil ? WSETransferKind.snapshot.rawValue : nil)
        switch kind {
        case WSETransferKind.audio.rawValue:
            processAudio(record)
        case WSETransferKind.snapshot.rawValue, WSETransferKind.snapshotSegment.rawValue:
            processSnapshotSegment(record)
        default:
            if record.manifestData != nil {
                processSnapshotSegment(record)
            } else {
                finishProcessing(record)
            }
        }
    }

    private func finishProcessing(_ record: WSEIncomingFileRecord? = nil) {
        if let record { session.discardIncoming(record) }
        pendingProcessing = max(0, pendingProcessing - 1)
        isBusy = pendingProcessing > 0
        WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
    }

    private func processSnapshotSegment(_ record: WSEIncomingFileRecord) {
        guard let manifestData = record.manifestData,
              let manifest = try? WSECodec.decode(WSESnapshotManifest.self, from: manifestData) else {
            failSnapshotTransfer(record: record, snapshotID: record.snapshotID ?? UUID().uuidString, reason: "A library part could not be read.")
            return
        }
        if state.importedSnapshotID == manifest.snapshotID, librarySnapshot != nil, localRevision >= manifest.baseRevision {
            // Duplicate snapshot after a successful import: acknowledge again
            // without overwriting the library.
            let receipt = duplicateSnapshotReceipt(snapshotID: manifest.snapshotID, transferID: record.transferID ?? state.lastSnapshotTransferID ?? "")
            sendSnapshotAck(receipt)
            finishProcessing(record)
            return
        }
        let index = manifest.segmentIndex
        if let existing = state.snapshotProgress, existing.snapshotID != manifest.snapshotID {
            // A newer/replacement snapshot supersedes an unfinished one.
            cleanupSnapshotFiles()
            state.snapshotProgress = nil
        }
        let isNewSnapshot = state.snapshotProgress == nil
        var progress = state.snapshotProgress ?? WSEWatchSnapshotProgress(
            snapshotID: manifest.snapshotID,
            prototype: manifest,
            received: [:],
            startedAt: Date(),
            updatedAt: Date()
        )
        if !progress.received.isEmpty, let prototype = progress.received[0].flatMap({ try? WSECodec.decode(WSESnapshotManifest.self, from: $0.manifestData) }) {
            progress.prototype = prototype
        } else if progress.received.isEmpty {
            progress.prototype = manifest
        }
        if progress.received[index] != nil {
            // Duplicate part: idempotent.
            finishProcessing(record)
            return
        }
        guard let transferID = record.transferID, !transferID.isEmpty else {
            failSnapshotTransfer(record: record, snapshotID: manifest.snapshotID, reason: "A library part had no transfer id.")
            return
        }
        progress.received[index] = WSEWatchSegment(
            index: index,
            filePath: record.filePath,
            manifestData: manifestData,
            transferID: transferID,
            byteSize: record.sizeBytes ?? 0
        )
        progress.updatedAt = Date()
        state.snapshotProgress = progress
        if isNewSnapshot {
            state.hasDismissedSyncScreen = false
        }
        if progress.isComplete {
            setSyncState(.validatingSnapshot)
        } else if state.syncStatus.state != .transferringSnapshot && state.syncStatus.state != .validatingSnapshot {
            setSyncState(.transferringSnapshot)
        }
        log("bootstrap", "segment", number: Double(progress.receivedCount))
        publish()
        // Keep the sidecar until assembly succeeds so a crash can resume.
        pendingProcessing = max(0, pendingProcessing - 1)
        isBusy = pendingProcessing > 0
        WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
        if progress.isComplete, assemblyInFlight != progress.snapshotID {
            runAssembly(progress)
        }
    }

    private func runAssembly(_ progress: WSEWatchSnapshotProgress) {
        guard assemblyInFlight != progress.snapshotID else { return }
        assemblyInFlight = progress.snapshotID
        setSyncState(.importingSnapshot)
        publish()
        isBusy = true
        WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
        let policy = importPolicy()
        let measurement = LWCapabilitiesDetector.storageMeasurement(capacityOf: store.directory)
        log("storage", "importCheck", text: "available=\(measurement.availableBytes.map(String.init) ?? "unknown") reliable=\(measurement.isReliable) requiredUncompressed=\(progress.prototype.uncompressedSize) compressed=\(progress.prototype.compressedSize) segments=\(progress.receivedCount)/\(progress.segmentCount)")
        let transactionDirectory = store.transactionDirectory
        let libraryURL = store.libraryURL
        let corrupt = state.faultInjectCorruptNextSnapshot
        if corrupt {
            state.faultInjectCorruptNextSnapshot = false
            persistOnly()
        }
        let started = Date()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<WSEWatchImportOutcome, Error>
            do {
                let outcome = try WSEWatchProcessing.assembleAndCommit(
                    progress: progress,
                    policy: policy,
                    transactionDirectory: transactionDirectory,
                    libraryURL: libraryURL,
                    corruptFirstSegment: corrupt
                )
                result = .success(outcome)
            } catch {
                result = .failure(error)
            }
            let elapsed = Date().timeIntervalSince(started)
            await MainActor.run {
                self?.finishAssembly(result, progress: progress, elapsed: elapsed)
            }
        }
    }

    private func persistOnly() {
        store.save(state, to: store.stateURL)
    }

    private func finishAssembly(_ result: Result<WSEWatchImportOutcome, Error>, progress: WSEWatchSnapshotProgress, elapsed: TimeInterval) {
        assemblyInFlight = nil
        isBusy = pendingProcessing > 0
        recordTiming("snapshotImport", start: Date().addingTimeInterval(-elapsed), bytes: progress.prototype.compressedSize)
        switch result {
        case .success(let outcome):
            let snapshot = outcome.snapshot
            librarySnapshot = snapshot
            state.localRevision = snapshot.revision
            state.importedSnapshotID = progress.snapshotID
            state.snapshotProgress = nil
            state.syncStatus.libraryRevision = snapshot.revision
            state.syncStatus.watchRevision = snapshot.revision
            state.syncStatus.lastSnapshotID = progress.snapshotID
            state.syncStatus.lastSyncAt = Date()
            state.lastSyncAt = Date()
            state.syncStatus.lastError = nil
            state.lastError = nil
            state.retryCount = 0
            cancelAutoRetry()
            state.pairingError = nil
            state.hasDismissedSyncScreen = true
            state.syncStatus.state = .applyingPendingChanges
            state.syncStatus.updatedAt = Date()
            let receipt = WSETransferReceipt(
                transferID: progress.received[0]?.transferID ?? "",
                snapshotID: progress.snapshotID,
                kind: .snapshot,
                state: .complete,
                bytes: progress.prototype.compressedSize,
                checksum: progress.prototype.checksum,
                importedRevision: snapshot.revision,
                importedSongCount: snapshot.songs.count,
                importedPlaylistCount: snapshot.playlists.count
            )
            state.lastSnapshotAck = receipt
            state.lastSnapshotTransferID = receipt.transferID
            log("bootstrap", "imported", number: Double(snapshot.songs.count))
            cleanupSnapshotFiles(removingSnapshotID: progress.snapshotID)
            persistAndCommitLibrary(snapshot)
            onLibraryChanged?(snapshot)
            sendSnapshotAck(receipt)
            setSyncState(.synchronized)
            sendStateReport()
            flushPendingMutationsIfNeeded()
            publish()
            assemblyRetryUsed = false
            WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
        case .failure(let error):
            var message = error.localizedDescription
            if WSEWatchProcessing.isOutOfSpace(error) {
                let measurement = LWCapabilitiesDetector.storageMeasurement(capacityOf: store.directory)
                let freeText = measurement.availableBytes.map {
                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                } ?? "an unknown amount of"
                message = "Not enough storage for the library import (\(freeText) free)."
            }
            fail(message, state: .failed)
            let transferID = progress.received[0]?.transferID ?? state.lastSnapshotTransferID ?? ""
            let receipt = WSETransferReceipt(
                transferID: transferID,
                snapshotID: progress.snapshotID,
                kind: .snapshot,
                state: .failed,
                bytes: progress.received.values.reduce(Int64(0)) { $0 + $1.byteSize },
                error: message
            )
            cleanupSnapshotFiles()
            state.snapshotProgress = nil
            state.retryCount += 1
            persistOnly()
            sendSnapshotAck(receipt)
            sendStateReport()
            sendSnapshotRequest(reason: "import-failed", full: true)
            scheduleAutoRetry()
            log("bootstrap", "importFailed", number: Double(state.retryCount))
            publish()
            WSEWatchBackgroundCoordinator.shared.engineBusyStateChanged()
        }
    }

    private func persistAndCommitLibrary(_ snapshot: WSESongLibrarySnapshot) {
        store.save(snapshot, to: store.libraryURL)
        store.save(state, to: store.stateURL)
    }

    private func duplicateSnapshotReceipt(snapshotID: String, transferID: String) -> WSETransferReceipt {
        if var stored = state.lastSnapshotAck, stored.snapshotID == snapshotID {
            stored.transferID = transferID.isEmpty ? stored.transferID : transferID
            stored.receivedAt = Date()
            return stored
        }
        return WSETransferReceipt(
            transferID: transferID,
            snapshotID: snapshotID,
            kind: .snapshot,
            state: .complete,
            bytes: state.snapshotProgress?.prototype.compressedSize ?? 0,
            checksum: state.snapshotProgress?.prototype.checksum,
            importedRevision: localRevision,
            importedSongCount: importedSongCount,
            importedPlaylistCount: importedPlaylistCount
        )
    }

    private func sendSnapshotAck(_ receipt: WSETransferReceipt) {
        guard let envelope = try? WSEEnvelope(
            type: .snapshotAck,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            correlationID: receipt.transferID,
            body: receipt
        ) else { return }
        _ = session.sendDurable(envelope)
        log("bootstrap", receipt.state == .complete ? "ackComplete" : "ackFailed", number: Double(receipt.bytes))
    }

    private func failSnapshotTransfer(record: WSEIncomingFileRecord, snapshotID: String, reason: String) {
        fail(reason, state: .failed)
        let receipt = WSETransferReceipt(
            transferID: record.transferID ?? "",
            snapshotID: snapshotID,
            kind: .snapshot,
            state: .failed,
            bytes: record.sizeBytes ?? 0,
            error: reason
        )
        sendSnapshotAck(receipt)
        sendStateReport()
        finishProcessing(record)
        publish()
    }

    private func cleanupSnapshotFiles(removingSnapshotID: String? = nil) {
        let manager = FileManager.default
        if let progress = state.snapshotProgress {
            for segment in progress.received.values {
                try? manager.removeItem(atPath: segment.filePath)
                try? manager.removeItem(atPath: segment.filePath + ".meta.json")
            }
        }
        if removingSnapshotID != nil || state.snapshotProgress != nil {
            // Remove leftover incoming snapshot files and orphan sidecars, but
            // keep audio sidecars that may still be processed.
            if let contents = try? manager.contentsOfDirectory(at: store.incomingURL, includingPropertiesForKeys: nil) {
                var liveSidecars = Set<String>()
                for url in contents where !url.lastPathComponent.hasSuffix(".meta.json") {
                    let sidecar = url.path + ".meta.json"
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: sidecar)),
                       let record = try? WSECodec.decode(WSEIncomingFileRecord.self, from: data),
                       record.kind == WSETransferKind.audio.rawValue {
                        liveSidecars.insert(sidecar)
                        continue
                    }
                    try? manager.removeItem(at: url)
                    try? manager.removeItem(atPath: sidecar)
                }
                for url in contents where url.lastPathComponent.hasSuffix(".meta.json") && !liveSidecars.contains(url.path) {
                    try? manager.removeItem(at: url)
                }
            }
        }
        if let snapshotID = removingSnapshotID {
            try? manager.removeItem(at: store.snapshotsURL.appendingPathComponent(snapshotID))
        }
        WSETransactionManager(directory: store.transactionDirectory).cleanupOlderThan(Date().addingTimeInterval(-60))
    }

    // MARK: - Paged library bootstrap

    /// True when a paged sync has not delivered a page recently and needs a
    /// fresh request (for example after the app restarted mid-sync).
    private func pagedSyncStalled() -> Bool {
        guard state.pagedSyncIncomplete else { return false }
        if pageApplyInFlight { return false }
        guard let last = lastLibraryPageAt else { return true }
        return Date().timeIntervalSince(last) > 5.0
    }

    private func handleLibraryPage(_ page: WSELibraryPage) {
        guard isPaired else { return }
        guard page.pageCount > 0, page.pageIndex >= 0, page.pageIndex < page.pageCount else { return }
        if page.pageIndex == 0 && page.metadata == nil { return }
        // Duplicate retry of a page we already applied for this sync.
        if state.pagedSyncID == page.syncID, let last = state.pagedLastPageIndex, page.pageIndex <= last {
            sendLibraryPageAck(page: page, complete: last == page.pageCount - 1, error: nil, snapshot: librarySnapshot)
            return
        }
        if page.pageIndex > 0 {
            guard librarySnapshot != nil,
                  state.pagedSyncID == page.syncID,
                  state.pagedLastPageIndex == page.pageIndex - 1 else {
                sendStateReport()
                return
            }
        }
        guard !pageApplyInFlight else { return }
        pageApplyInFlight = true
        lastLibraryPageAt = Date()
        if page.pageIndex == 0 {
            cancelAutoRetry()
            state.snapshotProgress = nil
            state.pagedSyncID = page.syncID
            state.pagedLastPageIndex = nil
            state.pagedPageCount = page.pageCount
            state.pagedSyncIncomplete = true
            state.hasDismissedSyncScreen = true
            state.lastError = nil
            state.syncStatus.lastError = nil
            setSyncState(.transferringSnapshot)
            state.syncStatus.libraryRevision = page.revision
            state.syncStatus.watchRevision = page.revision
            log("bootstrap", "pagedStart", number: Double(page.pageCount), text: "\(page.totalSongCount) songs")
            publish()
        }
        let started = Date()
        let current = page.pageIndex == 0 ? nil : librarySnapshot
        let transactionDirectory = store.transactionDirectory
        let libraryURL = store.libraryURL
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<WSEWatchDeltaOutcome, Error>
            do {
                result = .success(try WSEWatchProcessing.applyLibraryPage(
                    page,
                    to: current,
                    transactionDirectory: transactionDirectory,
                    libraryURL: libraryURL
                ))
            } catch {
                result = .failure(error)
            }
            let elapsed = Date().timeIntervalSince(started)
            await MainActor.run {
                self?.finishLibraryPage(result, page: page, elapsed: elapsed)
            }
        }
    }

    private func finishLibraryPage(_ result: Result<WSEWatchDeltaOutcome, Error>, page: WSELibraryPage, elapsed: TimeInterval) {
        pageApplyInFlight = false
        lastLibraryPageAt = Date()
        recordTiming("libraryPage", start: Date().addingTimeInterval(-elapsed))
        switch result {
        case .success(let outcome):
            let snapshot = outcome.snapshot
            let complete = page.pageIndex >= page.pageCount - 1
            librarySnapshot = snapshot
            state.pagedSyncID = page.syncID
            state.pagedLastPageIndex = page.pageIndex
            state.pagedPageCount = page.pageCount
            state.localRevision = page.revision
            state.syncStatus.libraryRevision = page.revision
            state.syncStatus.watchRevision = page.revision
            state.hasDismissedSyncScreen = true
            state.lastError = nil
            state.syncStatus.lastError = nil
            state.retryCount = 0
            if complete {
                state.pagedSyncIncomplete = false
                state.importedSnapshotID = page.syncID
                state.syncStatus.state = .synchronized
                state.syncStatus.updatedAt = Date()
                state.syncStatus.lastSyncAt = Date()
                state.lastSyncAt = Date()
                state.syncStatus.lastSnapshotID = page.syncID
                cancelAutoRetry()
            } else {
                state.pagedSyncIncomplete = true
                state.syncStatus.state = .transferringSnapshot
                state.syncStatus.updatedAt = Date()
            }
            log("bootstrap", complete ? "pagedComplete" : "pagedPage", number: Double(page.pageIndex), text: "\(snapshot.songs.count)/\(page.totalSongCount)")
            persistAndCommitLibrary(snapshot)
            publishLibraryUpdate(snapshot, force: page.pageIndex == 0 || complete)
            sendLibraryPageAck(page: page, complete: complete, error: nil, snapshot: snapshot)
            if complete {
                sendStateReport()
                flushPendingMutationsIfNeeded()
            } else {
                schedulePagedWatchdog()
            }
            publish()
        case .failure(let error):
            log("bootstrap", "pagedFailed", text: String(error.localizedDescription.prefix(40)))
            state.lastError = error.localizedDescription
            setSyncState(.failed)
            persistOnly()
            onChange?()
            sendLibraryPageAck(page: page, complete: false, error: error.localizedDescription, snapshot: librarySnapshot)
            sendStateReport()
            scheduleAutoRetry()
            publish()
        }
    }

    private func sendLibraryPageAck(page: WSELibraryPage, complete: Bool, error: String?, snapshot: WSESongLibrarySnapshot?) {
        guard isPaired else { return }
        let ack = WSELibraryPageAck(
            syncID: page.syncID,
            revision: page.revision,
            pageIndex: page.pageIndex,
            receivedSongCount: snapshot?.songs.count ?? 0,
            complete: complete,
            error: error
        )
        guard let envelope = try? WSEEnvelope(
            type: .libraryPageAck,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            correlationID: page.syncID,
            body: ack
        ) else { return }
        _ = session.sendDurable(envelope)
    }

    /// A library page is already playable. Throttle the heavier UI/library
    /// refresh during fast paging, but always publish page 0 and the last page.
    private func publishLibraryUpdate(_ snapshot: WSESongLibrarySnapshot, force: Bool) {
        let interval: TimeInterval = 0.35
        if force || Date().timeIntervalSince(lastLibraryPublishAt) >= interval {
            deferredLibraryPublishTask?.cancel()
            deferredLibraryPublishTask = nil
            lastLibraryPublishAt = Date()
            onLibraryChanged?(snapshot)
            return
        }
        guard deferredLibraryPublishTask == nil else { return }
        deferredLibraryPublishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.deferredLibraryPublishTask = nil
                guard let snapshot = self.librarySnapshot else { return }
                self.lastLibraryPublishAt = Date()
                self.onLibraryChanged?(snapshot)
            }
        }
    }

    /// If the phone stops sending pages, ask for a fresh paged sync.
    private func schedulePagedWatchdog() {
        guard isPaired, state.pagedSyncIncomplete, autoRetryTask == nil else { return }
        autoRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.autoRetryTask = nil
                guard self.isPaired, self.state.pagedSyncIncomplete else { return }
                if self.pagedSyncStalled() {
                    self.performAutomaticRecovery()
                }
                if self.state.pagedSyncIncomplete {
                    self.schedulePagedWatchdog()
                }
            }
        }
    }

    // MARK: - Incremental deltas

    private func handleDelta(_ delta: WSELibraryDelta) {
        guard isPaired else { return }
        // Deltas are applied after the paged bootstrap completes.
        if state.pagedSyncIncomplete {
            sendStateReport()
            return
        }
        if delta.requiresSnapshot {
            sendStateReport()
            return
        }
        if delta.targetRevision <= localRevision {
            sendDeltaAck()
            return
        }
        guard delta.baseRevision == localRevision, let current = librarySnapshot else {
            // Revision mismatch: tell the iPhone where we are so it can resend
            // the right delta or a replacement snapshot.
            log("sync", "deltaGap")
            sendStateReport()
            return
        }
        setSyncState(.applyingPendingChanges)
        publish()
        let transactionDirectory = store.transactionDirectory
        let libraryURL = store.libraryURL
        let started = Date()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<WSEWatchDeltaOutcome, Error>
            do {
                result = .success(try WSEWatchProcessing.applyDelta(delta, to: current, transactionDirectory: transactionDirectory, libraryURL: libraryURL))
            } catch {
                result = .failure(error)
            }
            let elapsed = Date().timeIntervalSince(started)
            await MainActor.run {
                self?.finishDelta(result, delta: delta, elapsed: elapsed)
            }
        }
    }

    private func finishDelta(_ result: Result<WSEWatchDeltaOutcome, Error>, delta: WSELibraryDelta, elapsed: TimeInterval) {
        recordTiming("deltaApply", start: Date().addingTimeInterval(-elapsed))
        switch result {
        case .success(let outcome):
            librarySnapshot = outcome.snapshot
            state.localRevision = delta.targetRevision
            state.syncStatus.libraryRevision = delta.targetRevision
            state.syncStatus.watchRevision = delta.targetRevision
            state.syncStatus.state = .synchronized
            state.syncStatus.updatedAt = Date()
            state.syncStatus.lastSyncAt = Date()
            state.lastSyncAt = Date()
            state.syncStatus.lastError = nil
            state.lastError = nil
            cancelAutoRetry()
            for change in delta.changes {
                state.appliedMutations.record(change.mutationID)
                if change.kind == .playlistDeleted || change.kind == .songRemoved {
                    state.tombstones[change.entityID] = WSETombstone(
                        entityID: change.entityID,
                        entityType: change.entityType,
                        revision: change.revision,
                        mutationID: change.mutationID
                    )
                }
            }
            state.logicalClock = max(state.logicalClock, delta.changes.map(\.logicalClock).max() ?? 0)
            log("sync", "deltaApplied", number: Double(delta.changes.count))
            persistAndCommitLibrary(outcome.snapshot)
            onLibraryChanged?(outcome.snapshot)
            sendDeltaAck()
            flushPendingMutationsIfNeeded()
            publish()
        case .failure(let error):
            log("sync", "deltaFailed")
            state.lastError = error.localizedDescription
            setSyncState(.failed)
            persistOnly()
            onChange?()
            sendStateReport()
            if case WSEError.journalGap = error {
                sendSnapshotRequest(reason: "delta-gap", full: false)
            }
            scheduleAutoRetry()
        }
    }

    private func sendDeltaAck() {
        guard isPaired else { return }
        let report = deviceState()
        guard let envelope = try? WSEEnvelope(
            type: .deltaAck,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            body: report
        ) else { return }
        _ = session.sendDurable(envelope)
    }

    // MARK: - Local mutations (watch -> iPhone)

    /// Toggles a favourite in the local replica and queues a mutation for the
    /// iPhone. The Apple Watch is the replica; the iPhone assigns the
    /// authoritative revision and sends the resulting delta back.
    /// Applies a favourite choice from the player. No-op when the local
    /// replica already matches, so duplicate taps do not queue extra work.
    func setFavorite(songID: String, liked: Bool) {
        guard let snapshot = librarySnapshot else { return }
        if snapshot.favoriteSongIDs.contains(songID) != liked {
            toggleFavorite(songID: songID)
        }
    }

    func toggleFavorite(songID: String) {
        guard isPaired, var snapshot = librarySnapshot, WSEWatchProcessing.isSafeItemID(songID) else { return }
        let isFavorite = snapshot.favoriteSongIDs.contains(songID)
        let kind: WSEChangeKind = isFavorite ? .favoriteRemoved : .favoriteAdded
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: songID,
            entityType: .favorite,
            kind: kind,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(songID: songID)
        )
        // Optimistic local change; revision stays authoritative until ack.
        if isFavorite {
            snapshot.favoriteSongIDs.removeAll { $0 == songID }
        } else if !snapshot.favoriteSongIDs.contains(songID) {
            snapshot.favoriteSongIDs.append(songID)
        }
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.pendingMutations.append(mutation)
        log("mutation", kind.rawValue)
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    /// Records a track the watch played locally and queues a history mutation
    /// for the iPhone. Only the new record travels; the iPhone merges it into
    /// the authoritative history and returns the merged list in the delta.
    func recordPlay(songID: String) {
        guard isPaired, var snapshot = librarySnapshot, WSEWatchProcessing.isSafeItemID(songID),
              snapshot.songs.contains(where: { $0.id == songID }) else { return }
        let playedAt = Date()
        // Same ten-minute same-song window as LibraryStore.recordPlay.
        snapshot.recentlyPlayed.removeAll { $0.songID == songID && playedAt.timeIntervalSince($0.playedAt) < 600 }
        let record = WSEPlayHistoryRecord(songID: songID, playedAt: playedAt)
        snapshot.recentlyPlayed.insert(record, at: 0)
        if snapshot.recentlyPlayed.count > 100 {
            snapshot.recentlyPlayed.removeLast(snapshot.recentlyPlayed.count - 100)
        }
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: songID,
            entityType: .history,
            kind: .historyUpdated,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(history: [record])
        )
        state.pendingMutations.append(mutation)
        log("mutation", "historyUpdated")
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    // MARK: - Playlist mutations (watch -> iPhone)

    /// Creates a playlist on the watch. The watch stays usable offline: the
    /// playlist is applied to the local replica immediately and the mutation
    /// waits for the iPhone until the connection is back.
    func createPlaylist(id: String, name: String, songIDs: [String]) {
        guard isPaired, var snapshot = librarySnapshot, WSEWatchProcessing.isSafeItemID(id) else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = cleanName.isEmpty ? "New Playlist" : String(cleanName.prefix(80))
        let validIDs = songIDs.filter { songID in
            WSEWatchProcessing.isSafeItemID(songID) && snapshot.songs.contains(where: { $0.id == songID })
        }
        let now = Date()
        let record = WSEPlaylistRecord(
            id: id,
            name: resolvedName,
            songIDs: validIDs,
            createdAt: now,
            updatedAt: now
        )
        snapshot.playlists.removeAll { $0.id == id }
        snapshot.playlists.append(record)
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: id,
            entityType: .playlist,
            kind: .playlistCreated,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(playlist: record)
        )
        state.pendingMutations.append(mutation)
        log("mutation", "playlistCreated")
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    func renamePlaylist(id: String, name: String) {
        guard isPaired, var snapshot = librarySnapshot,
              let index = snapshot.playlists.firstIndex(where: { $0.id == id }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        snapshot.playlists[index].name = String(clean.prefix(80))
        snapshot.playlists[index].updatedAt = Date()
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: id,
            entityType: .playlist,
            kind: .playlistRenamed,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(playlistID: id, name: snapshot.playlists.first(where: { $0.id == id })?.name ?? clean)
        )
        state.pendingMutations.append(mutation)
        log("mutation", "playlistRenamed")
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    func deletePlaylist(id: String) {
        guard isPaired, var snapshot = librarySnapshot,
              snapshot.playlists.contains(where: { $0.id == id }) else { return }
        snapshot.playlists.removeAll { $0.id == id }
        for index in snapshot.folders.indices {
            snapshot.folders[index].playlistIDs.removeAll { $0 == id }
        }
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: id,
            entityType: .playlist,
            kind: .playlistDeleted,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(playlistID: id)
        )
        state.pendingMutations.append(mutation)
        log("mutation", "playlistDeleted")
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    func addSongToPlaylist(playlistID: String, songID: String) {
        guard isPaired, var snapshot = librarySnapshot,
              let index = snapshot.playlists.firstIndex(where: { $0.id == playlistID }),
              snapshot.songs.contains(where: { $0.id == songID }),
              !snapshot.playlists[index].songIDs.contains(songID) else { return }
        snapshot.playlists[index].songIDs.append(songID)
        snapshot.playlists[index].updatedAt = Date()
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: playlistID,
            entityType: .playlist,
            kind: .songAddedToPlaylist,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(songID: songID, playlistID: playlistID)
        )
        state.pendingMutations.append(mutation)
        log("mutation", "songAddedToPlaylist")
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    func removeSongFromPlaylist(playlistID: String, songID: String) {
        guard isPaired, var snapshot = librarySnapshot,
              let index = snapshot.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        snapshot.playlists[index].songIDs.removeAll { $0 == songID }
        snapshot.playlists[index].updatedAt = Date()
        snapshot = snapshot.normalized()
        librarySnapshot = snapshot
        state.logicalClock += 1
        let mutation = WSEChangeRecord(
            entityID: playlistID,
            entityType: .playlist,
            kind: .songRemovedFromPlaylist,
            sourceDeviceID: watchID,
            accountScope: accountScope,
            baseRevision: localRevision,
            logicalClock: state.logicalClock,
            payload: WSEChangePayload(songID: songID, playlistID: playlistID)
        )
        state.pendingMutations.append(mutation)
        log("mutation", "songRemovedFromPlaylist")
        store.save(snapshot, to: store.libraryURL)
        persistOnly()
        onLibraryChanged?(snapshot)
        onChange?()
        flushPendingMutationsIfNeeded()
    }

    private func flushPendingMutationsIfNeeded() {
        guard isPaired, !state.pendingMutations.isEmpty else { return }
        var mutations = state.pendingMutations
        if state.faultInjectOutdatedRevision {
            state.faultInjectOutdatedRevision = false
            for index in mutations.indices where mutations[index].baseRevision > 0 {
                mutations[index].baseRevision -= 1
            }
            persistOnly()
        }
        let batch = WSEMutationBatch(baseRevision: localRevision, mutations: mutations)
        guard let envelope = try? WSEEnvelope(
            type: .mutationBatch,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            body: batch
        ) else { return }
        _ = session.sendDurable(envelope)
        if state.faultInjectDuplicateMutation {
            state.faultInjectDuplicateMutation = false
            _ = session.sendDurable(envelope)
            log("debug", "duplicateMutation")
            persistOnly()
        }
        log("mutation", "batchSent", number: Double(mutations.count))
    }

    private func handleMutationAck(_ ack: WSEMutationAck) {
        let accepted = Set(ack.acceptedIDs)
        let rejectedIDs = Set(ack.rejected.map(\.mutationID))
        let before = state.pendingMutations.count
        state.pendingMutations.removeAll { accepted.contains($0.mutationID) || rejectedIDs.contains($0.mutationID) }
        if let rejection = ack.rejected.first {
            state.lastError = rejection.reason
            log("mutation", "rejected", text: String(rejection.reason.prefix(40)))
        }
        if state.pendingMutations.count != before {
            persistOnly()
        }
        // Reconcile the authoritative state (favorites, revisions) from the
        // iPhone. A state report makes the iPhone send the current delta.
        if !accepted.isEmpty || !rejectedIDs.isEmpty {
            sendStateReport()
        }
        if !state.pendingMutations.isEmpty {
            flushPendingMutationsIfNeeded()
        }
        onChange?()
    }

    // MARK: - Audio

    private func handleFileOffer(_ offer: WSEFileOffer) {
        if let index = state.audioDownloads.firstIndex(where: { $0.itemID == offer.itemID }) {
            state.audioDownloads[index].title = offer.title ?? state.audioDownloads[index].title
            state.audioDownloads[index].artist = offer.artist ?? state.audioDownloads[index].artist
            persistOnly()
            onAudioChanged?()
            return
        }
        var stored = WSEWatchAudioOffer(
            transferID: offer.transferID,
            itemID: offer.itemID,
            title: offer.title,
            artist: offer.artist,
            byteSize: offer.byteSize,
            checksum: offer.checksum,
            receivedAt: Date()
        )
        if let index = state.pendingAudioOffers.firstIndex(where: { $0.transferID == offer.transferID }) {
            stored.receivedAt = state.pendingAudioOffers[index].receivedAt
            state.pendingAudioOffers[index] = stored
        } else {
            state.pendingAudioOffers.append(stored)
        }
        if state.pendingAudioOffers.count > 50 {
            state.pendingAudioOffers.removeFirst(state.pendingAudioOffers.count - 50)
        }
        persistOnly()
        onAudioChanged?()
    }

    private func processAudio(_ record: WSEIncomingFileRecord) {
        let transferID = record.transferID ?? ""
        let offer = state.pendingAudioOffers.first { $0.transferID == transferID }
        let itemID = record.itemID ?? offer?.itemID ?? ""
        guard WSEWatchProcessing.isSafeItemID(itemID) else {
            finishAudio(record, transferID: transferID, itemID: itemID, result: .failure(WSEWatchProcessingError.invalidItemID))
            return
        }
        let expectedSize = offer?.byteSize ?? record.sizeBytes
        let expectedChecksum = record.checksum ?? offer?.checksum
        let existing = state.audioDownloads.first { $0.itemID == itemID }
        let audioDirectory = store.audioURL
        let filePath = record.filePath
        let measurement = LWCapabilitiesDetector.storageMeasurement(capacityOf: audioDirectory)
        let available = measurement.availableBytes ?? 0
        let capacityReliable = measurement.isReliable
        let storagePreferences = state.preferences.storage
        Task.detached(priority: .utility) { [weak self] in
            func store(available availableBytes: Int64, reliable: Bool) -> Result<WSEWatchAudioOutcome, Error> {
                do {
                    let outcome = try WSEWatchProcessing.storeAudio(
                        filePath: filePath,
                        itemID: itemID,
                        expectedSize: expectedSize,
                        expectedChecksum: expectedChecksum,
                        audioDirectory: audioDirectory,
                        existingFileName: existing?.fileName,
                        availableBytes: availableBytes,
                        capacityReliable: reliable,
                        limitBytes: storagePreferences.audioLimitBytes
                    )
                    return .success(outcome)
                } catch {
                    return .failure(error)
                }
            }
            var result = store(available: available, reliable: capacityReliable)
            if case .failure(let error) = result,
               case WSEWatchProcessingError.insufficientStorage = error {
                // Artwork cache is evicted before audio is refused.
                await MainActor.run { [weak self] in self?.artwork.purge() }
                let refreshed = LWCapabilitiesDetector.storageMeasurement(capacityOf: audioDirectory)
                result = store(
                    available: refreshed.availableBytes ?? 0,
                    reliable: refreshed.isReliable
                )
            }
            await MainActor.run {
                self?.finishAudio(record, transferID: transferID, itemID: itemID, offer: offer, result: result)
            }
        }
    }

    private func finishAudio(
        _ record: WSEIncomingFileRecord,
        transferID: String,
        itemID: String,
        offer: WSEWatchAudioOffer? = nil,
        result: Result<WSEWatchAudioOutcome, Error>
    ) {
        let offer = offer ?? state.pendingAudioOffers.first { $0.transferID == transferID }
        switch result {
        case .success(let outcome):
            let existing = state.audioDownloads.first { $0.itemID == itemID }
            if existing?.fileName != outcome.fileName {
                if let existing { WSEWatchProcessing.removeAudioFile(named: existing.fileName, audioDirectory: store.audioURL) }
            }
            let download = WSEWatchAudioDownload(
                itemID: itemID,
                fileName: outcome.fileName,
                byteSize: outcome.byteSize,
                checksum: outcome.checksum,
                transferID: transferID.isEmpty ? nil : transferID,
                title: offer?.title ?? existing?.title,
                artist: offer?.artist ?? existing?.artist,
                savedAt: Date()
            )
            state.audioDownloads.removeAll { $0.itemID == itemID }
            state.audioDownloads.append(download)
            state.pendingAudioOffers.removeAll { $0.transferID == transferID }
            // A successful transfer clears any older audio error.
            if state.lastError != nil { state.lastError = nil }
            log("audio", "stored", number: Double(outcome.byteSize))
            let receipt = WSETransferReceipt(
                transferID: transferID,
                kind: .audio,
                state: .complete,
                bytes: outcome.byteSize,
                checksum: outcome.checksum
            )
            sendReceipt(receipt)
            store.save(state, to: store.stateURL)
            session.discardIncoming(record)
            onAudioChanged?()
            finishProcessing()
            onChange?()
        case .failure(let error):
            let message = error.localizedDescription
            state.lastError = message
            state.pendingAudioOffers.removeAll { $0.transferID == transferID }
            log("audio", "failed", text: String(message.prefix(40)))
            let receipt = WSETransferReceipt(
                transferID: transferID,
                kind: .audio,
                state: .failed,
                bytes: record.sizeBytes ?? 0,
                error: message
            )
            sendReceipt(receipt)
            store.save(state, to: store.stateURL)
            session.discardIncoming(record)
            onAudioChanged?()
            scheduleAutoRetry()
            finishProcessing()
            onChange?()
        }
    }

    private func sendReceipt(_ receipt: WSETransferReceipt) {
        guard let envelope = try? WSEEnvelope(
            type: .receipt,
            originDeviceID: watchID,
            destinationDeviceID: peerDeviceID,
            accountScope: accountScope,
            requiresAcknowledgement: true,
            body: receipt
        ) else { return }
        _ = session.sendDurable(envelope)
    }

    func removeAudio(itemID: String) {
        guard let index = state.audioDownloads.firstIndex(where: { $0.itemID == itemID }) else { return }
        WSEWatchProcessing.removeAudioFile(named: state.audioDownloads[index].fileName, audioDirectory: store.audioURL)
        state.audioDownloads.remove(at: index)
        log("audio", "removed")
        persistOnly()
        onAudioChanged?()
        onChange?()
    }

    /// Removes local audio copies no longer listed by the iPhone. An empty list
    /// means "no instruction", so it never wipes audio on its own.
    private func applyOfflineSelection(_ desiredIDs: [String]) {
        let desired = Set(desiredIDs)
        if desired.isEmpty {
            // Clear Downloaded Music / no offline selection: drop pending
            // offers so no queued audio can arrive after the clear.
            state.pendingAudioOffers.removeAll()
        }
        let removed = state.audioDownloads.filter { !desired.contains($0.itemID) }
        guard !removed.isEmpty else { return }
        for download in removed {
            WSEWatchProcessing.removeAudioFile(named: download.fileName, audioDirectory: store.audioURL)
        }
        state.audioDownloads.removeAll { !desired.contains($0.itemID) }
        onAudioChanged?()
        log("audio", "pruned", number: Double(removed.count))
    }

    func audioDownloads() -> [WSEWatchAudioDownload] { state.audioDownloads }

    // MARK: - Storage and diagnostics

    func storageReport() -> LCWStorageReport {
        LCWStorageReport(
            availableBytes: LWCapabilitiesDetector.availableStorage(),
            audioBytes: store.audioBytes(),
            artworkBytes: artwork.usageBytes(),
            metadataBytes: ((try? FileManager.default.attributesOfItem(atPath: store.stateURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
                + ((try? FileManager.default.attributesOfItem(atPath: store.libraryURL.path)[.size] as? NSNumber)?.int64Value ?? 0),
            limitBytes: state.preferences.storage.audioLimitBytes + state.preferences.storage.artworkLimitBytes
        )
    }

    func healthReport() -> WSEHealthReport {
        let facts = session.facts
        return WSEHealthReport(
            sessionActivationState: facts.activation.rawValue,
            isReachable: facts.isReachable,
            isPaired: isPaired,
            syncState: state.syncStatus.state,
            libraryRevision: localRevision,
            watchRevision: localRevision,
            pendingTransfers: session.pendingTransferCount,
            outstandingAcknowledgment: state.pendingMutations.count + state.pendingAudioOffers.count,
            snapshotBytes: state.snapshotProgress?.prototype.compressedSize ?? state.lastSnapshotAck?.bytes ?? 0,
            importedSongCount: importedSongCount,
            importedPlaylistCount: importedPlaylistCount,
            retryCount: state.retryCount,
            lastError: state.lastError ?? state.pairingError,
            recentEvents: Array(state.eventLog.records.suffix(12)),
            timings: Array(state.timings.suffix(8))
        )
    }

    /// Sanitized diagnostics export for the debug screen. Counts, states and
    /// fixed vocabulary only; no secrets, codes, tokens or account ids.
    func exportedDiagnostics() -> String {
        let report = healthReport()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var sanitized = report
        sanitized.recentEvents = report.redactedEventLog
        guard let data = try? encoder.encode(sanitized), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    // MARK: - Debug actions (compiled in all builds, exposed only under DEBUG)

    func debugForceBootstrap() {
        state.hasDismissedSyncScreen = false
        state.retryCount = 0
        state.lastError = nil
        publish()
        sendSnapshotRequest(reason: "debug-bootstrap", full: true)
    }

    func debugForceIncremental() {
        sendHello()
        sendStateReport()
    }

    func debugSimulateDuplicateMutation() {
        guard isPaired, let snapshot = librarySnapshot, let songID = snapshot.songs.first?.id else { return }
        let already = snapshot.favoriteSongIDs.contains(songID)
        state.faultInjectDuplicateMutation = true
        toggleFavorite(songID: songID)
        if already { log("debug", "duplicateMutationArmed") }
    }

    func debugSimulateOutdatedRevision() {
        state.faultInjectOutdatedRevision = true
        log("debug", "outdatedRevisionArmed")
        publish()
    }

    func debugSimulateCorruptSnapshot() {
        state.faultInjectCorruptNextSnapshot = true
        log("debug", "corruptSnapshotArmed")
        publish()
        sendSnapshotRequest(reason: "debug-corrupt", full: true)
    }
}
