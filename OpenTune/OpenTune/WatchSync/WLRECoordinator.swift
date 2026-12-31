import BackgroundTasks
import Combine
import Foundation
import Observation
import OpenTuneCore
import OSLog
import UIKit

/// Live status for the Download to Watch card: which song is downloading
/// now, which comes next, and how far the whole library has got.
struct WLRELiveDownloadStatus: Sendable, Equatable {
    var phase = "Waiting"
    var currentTitle: String?
    var currentArtist: String?
    var nextTitle: String?
    var nextArtist: String?
    var completed = 0
    var total = 0
    var fraction = 0.0
    var isActive = false
}

/// One song that is not offline-ready, shown in Download Details.
struct WLREProblemTrack: Identifiable, Sendable, Equatable {
    let id: String
    let trackID: String
    let title: String
    let artist: String
    let eligibility: WLREAssetEligibility
    let summary: String
    let isEligible: Bool
}

/// Stored user preferences for one account scope and one paired watch.
/// UserDefaults holds only this lightweight preference; the replication queue
/// and ledger live in SQLite.
struct WLREStoredPreferences: Codable, Sendable, Equatable {
    var automaticDownloadEnabled: Bool
    var paused: Bool
    var updatedAt: Date
}

/// iOS-side orchestration for Automatic Download Library.
///
/// `WLRECoordinator` owns the single-flight gate, the per-(account, watch)
/// engine, the preference, lifecycle triggers and the UI snapshot. The
/// replication protocol itself lives in `WLREReplicationEngine`.
@MainActor
@Observable
final class WLRECoordinator {
    static let shared = WLRECoordinator()

    // MARK: Observable state

    private(set) var progress = WLREProgressSnapshot()
    private(set) var liveStatus = WLRELiveDownloadStatus()
    private(set) var automaticDownloadEnabled = true
    private(set) var paused = false
    private(set) var isReconciling = false
    private(set) var isConfigured = false
    private(set) var isWatchPaired = false
    private(set) var watchAppInstalled = false
    private(set) var sessionActivated = false
    private(set) var accountScope: String?
    private(set) var targetDeviceID: String?
    private(set) var health = WLREHealthStatus(level: .attention, reasons: ["Not started yet."])
    private(set) var lastBackgroundOpportunity: Date?
    private(set) var lastError: String?

    // MARK: Internal state

    @ObservationIgnored weak var library: Library?
    @ObservationIgnored private(set) var engine: WLREReplicationEngine?
    @ObservationIgnored private var store: WLREPersistentStore?
    @ObservationIgnored private var layout: WLREFilesystemLayout?
    @ObservationIgnored private var gate = WLRESingleFlightGate()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var pendingTriggerAfterRun: WLRETrigger?
    @ObservationIgnored var songCache: [String: Song] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.library.replication")
    @ObservationIgnored private var lastLibrarySignalAt = Date.distantPast
    @ObservationIgnored private var lastHealthReasons: [String] = []

    private init() {}

    // MARK: Derived

    /// True when WLRE owns audio replication for this pairing, so legacy WSE
    /// audio queueing must not also submit the same files. Metadata sync
    /// through WSE stays untouched.
    var ownsAudioReplication: Bool {
        WSEEngineCoordinator.shared.isPaired && isConfigured
    }

    var isPaused: Bool { paused }

    var statusHeadline: String {
        if !isWatchPaired { return "Pair an Apple Watch to download your library." }
        if !automaticDownloadEnabled { return "Automatic Download Library is off." }
        if paused { return "Downloads paused." }
        return progress.completion.headline
    }

    // MARK: Lifecycle

    /// Idempotent start. Wires WLRE as a client of the one WCSession delegate
    /// and the existing pairing identity.
    func start(library: Library) {
        self.library = library
        subscribe(to: library)
        if !started {
            started = true
            WSESessionManager.shared.setWLREHandlers(
                envelope: { [weak self] envelope in
                    guard let self else { return }
                    Task { @MainActor in await self.handleIncoming(envelope) }
                },
                file: { [weak self] url, journal in
                    self?.handleIncomingFile(url, journal: journal)
                },
                transferFinished: { [weak self] operationID, errorText in
                    self?.handleTransferFinished(operationID: operationID, errorText: errorText)
                }
            )
            if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                let staging = support
                    .appendingPathComponent("OpenTune", isDirectory: true)
                    .appendingPathComponent("WatchReplication", isDirectory: true)
                    .appendingPathComponent("Incoming", isDirectory: true)
                WSESessionManager.shared.configureWLREIncomingDirectory(staging)
            }
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: .wseSessionStateChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sessionStateChanged() }
            })
            observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.applicationDidBecomeActive() }
            })
            observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.applicationDidEnterBackground() }
            })
            WLREBackgroundScheduler.shared.register()
        }
        refreshIdentity()
        if isConfigured {
            requestReconcile(trigger: .automaticLibraryDownload, debounce: 0.4)
        }
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    private func subscribe(to library: Library) {
        cancellables.removeAll()
        library.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.scheduleLibraryMutationCheck() }
            }
            .store(in: &cancellables)
    }

    private func scheduleLibraryMutationCheck() {
        let now = Date()
        guard now.timeIntervalSince(lastLibrarySignalAt) > 0.25 else { return }
        lastLibrarySignalAt = now
        // Coalesce rapid library mutations (bulk imports, playlist edits).
        requestReconcile(trigger: .libraryMutation, debounce: 0.8)
    }

    // MARK: Identity and engine configuration

    /// Resolves the authorized account scope and paired watch from the existing
    /// pairing relationship. No content is prepared or transferred before the
    /// pairing is authorized.
    private func refreshIdentity() {
        let wse = WSEEngineCoordinator.shared
        let credential = wse.pairing.credential
        let paired = wse.isPaired && credential != nil
        isWatchPaired = paired
        sessionActivated = WSESessionManager.shared.activation == .active
        watchAppInstalled = WSESessionManager.shared.isWatchAppInstalled
        guard paired, let credential else {
            if engine != nil {
                teardownEngine()
                accountScope = nil
                targetDeviceID = nil
            }
            return
        }
        let scope = credential.accountScope
        let peer = credential.peerDeviceID
        guard !scope.isEmpty, !peer.isEmpty else { return }
        if scope != accountScope || peer != targetDeviceID || engine == nil {
            configureEngine(accountScope: scope, deviceID: peer)
        }
    }

    private func configureEngine(accountScope: String, deviceID: String) {
        teardownEngine()
        self.accountScope = accountScope
        self.targetDeviceID = deviceID
        let layout = WLREFilesystemLayout.defaultLayout(accountID: accountScope)
        do {
            try layout.prepare()
            let store = try WLREPersistentStore(url: layout.databaseURL, createDirectories: true)
            let transport = WLREWatchConnectivityTransport(session: WSESessionManager.shared)
            let engine = WLREReplicationEngine(
                accountID: accountScope,
                deviceID: deviceID,
                localDeviceID: WSEKeychain.installationID,
                store: store,
                transport: transport,
                layout: layout
            )
            engine.host = self
            self.layout = layout
            self.store = store
            self.engine = engine
            loadPreferences(scope: accountScope, deviceID: deviceID)
            isConfigured = true
            lastError = nil
            refreshProgress()
            logger.info("WLRE configured for the paired watch")
        } catch {
            isConfigured = false
            lastError = "The library replication database could not be opened."
            logger.error("WLRE store failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func teardownEngine() {
        debounceTask?.cancel()
        retryTask?.cancel()
        engine?.host = nil
        engine = nil
        store = nil
        layout = nil
        isConfigured = false
    }

    /// Called by WSE when pairing completes so replication starts right away.
    func pairingDidComplete() {
        refreshIdentity()
        guard isConfigured else { return }
        requestReconcile(trigger: .initialPairing, debounce: 0.5)
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    /// Called by WSE when the signed-in account changes.
    func accountDidChange() {
        refreshIdentity()
        refreshProgress()
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    private func sessionStateChanged() {
        let wasActive = sessionActivated
        let wasInstalled = watchAppInstalled
        refreshIdentity()
        if isConfigured && (sessionActivated != wasActive || watchAppInstalled != wasInstalled) {
            if sessionActivated && watchAppInstalled {
                requestReconcile(trigger: .watchReconnection, debounce: 0.4)
            } else {
                refreshProgress()
            }
        }
    }

    private func applicationDidBecomeActive() {
        if isConfigured {
            refreshIdentity()
            requestReconcile(trigger: .applicationLaunch, debounce: 0.3)
        }
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    private func applicationDidEnterBackground() {
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    // MARK: Preferences (per account scope and paired watch)

    private func preferenceKey(scope: String, deviceID: String) -> String {
        "wlre.preferences.v1.\(WLREIdentifierValidator.sanitizedComponent(scope)).\(WLREIdentifierValidator.sanitizedComponent(deviceID))"
    }

    private func loadPreferences(scope: String, deviceID: String) {
        let key = preferenceKey(scope: scope, deviceID: deviceID)
        if let data = UserDefaults.standard.data(forKey: key),
           let stored = try? JSONDecoder().decode(WLREStoredPreferences.self, from: data) {
            // Explicit values always win; migration never overwrites them.
            automaticDownloadEnabled = stored.automaticDownloadEnabled
            paused = stored.paused
        } else {
            // First time for this account and watch: enabled by default.
            automaticDownloadEnabled = true
            paused = false
            savePreferences()
        }
    }

    private func savePreferences() {
        guard let accountScope, let targetDeviceID else { return }
        let stored = WLREStoredPreferences(
            automaticDownloadEnabled: automaticDownloadEnabled,
            paused: paused,
            updatedAt: Date()
        )
        let key = preferenceKey(scope: accountScope, deviceID: targetDeviceID)
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func setAutomaticDownloadEnabled(_ enabled: Bool) {
        refreshIdentity()
        guard accountScope != nil, isWatchPaired else { return }
        guard automaticDownloadEnabled != enabled else { return }
        automaticDownloadEnabled = enabled
        savePreferences()
        if enabled {
            Task { @MainActor in await self.downloadingLibraryOnWatch(trigger: .enabledPreference) }
        } else {
            // Disabling automatic scheduling preserves verified downloads,
            // metadata and already submitted transfers. Nothing is deleted.
            engine?.store.appendEvent(category: "control", name: WLREEventName.controlApplied, text: "automaticDownloadsDisabled")
            refreshProgress()
        }
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    // MARK: Secondary controls

    func downloadNow() {
        guard isConfigured else { return }
        engine?.clearSuppressionForDownloadNow()
        Task { @MainActor in await self.downloadingLibraryOnWatch(trigger: .downloadNow) }
    }

    func pauseDownloads() {
        guard isConfigured, !paused else { return }
        paused = true
        savePreferences()
        Task { @MainActor in
            await self.engine?.cancelOutstandingForPause()
            self.refreshProgress()
            WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
        }
    }

    func resumeDownloads() {
        guard isConfigured, paused else { return }
        paused = false
        savePreferences()
        Task { @MainActor in
            await self.engine?.requestControl(.resumeDownloads, sessionActivated: self.sessionActivated)
            await self.downloadingLibraryOnWatch(trigger: .resume)
        }
    }

    func retryFailedDownloads() {
        guard isConfigured else { return }
        engine?.clearSuppressionForDownloadNow()
        Task { @MainActor in
            await self.engine?.clearRetryBackoff()
            await self.downloadingLibraryOnWatch(trigger: .retryFailed)
        }
    }

    func verifyDownloadedLibrary() {
        guard isConfigured else { return }
        Task { @MainActor in
            await self.engine?.requestControl(.verifyDownloadedLibrary, sessionActivated: self.sessionActivated)
            self.refreshProgress()
        }
    }

    func refreshWatchInventory() {
        guard isConfigured else { return }
        Task { @MainActor in
            await self.engine?.requestControl(.refreshInventory, sessionActivated: self.sessionActivated)
            self.refreshProgress()
        }
    }

    /// Removes only this watch's downloaded audio. The preference stays as it
    /// is and automatic re-download is suppressed until the library changes or
    /// the user chooses Download Now.
    func removeDownloadedMusic() {
        guard isConfigured else { return }
        Task { @MainActor in
            await self.engine?.beginRemoveDownloadedMusic(sessionActivated: self.sessionActivated)
            self.refreshProgress()
        }
    }

    // MARK: Mandatory orchestration function

    /// Mandatory public orchestration entry point. Initiates and reconciles the
    /// complete library replication lifecycle. Safe to call repeatedly:
    /// concurrent calls coalesce and never start a second competing pass.
    func downloadingLibraryOnWatch() async {
        await downloadingLibraryOnWatch(trigger: .automaticLibraryDownload)
    }

    func downloadingLibraryOnWatch(trigger: WLRETrigger) async {
        guard started else { return }
        guard gate.begin(trigger: trigger.rawValue) else {
            // A pass is already running. Remember that another trigger arrived
            // so it is processed without being lost.
            pendingTriggerAfterRun = trigger
            return
        }
        isReconciling = true
        var currentTrigger = trigger
        var shouldScheduleRetry = false
        while true {
            refreshIdentity()
            guard isConfigured, let engine else { break }
            let session = WSESessionManager.shared
            let followUp = await engine.reconcile(
                trigger: currentTrigger,
                automaticDownloadEnabled: automaticDownloadEnabled,
                paused: paused,
                watchAppInstalled: session.isWatchAppInstalled,
                sessionActivated: session.activation == .active
            )
            refreshProgress()
            if let pending = pendingTriggerAfterRun {
                pendingTriggerAfterRun = nil
                currentTrigger = pending
                continue
            }
            shouldScheduleRetry = followUp
            break
        }
        isReconciling = false
        _ = gate.finish()
        if let engine, shouldScheduleRetry, automaticDownloadEnabled, !paused {
            scheduleRetry(after: nextRetryDelay(engine: engine))
        }
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
        if let pending = pendingTriggerAfterRun {
            pendingTriggerAfterRun = nil
            await downloadingLibraryOnWatch(trigger: pending)
        }
    }

    private func requestReconcile(trigger: WLRETrigger, debounce: TimeInterval) {
        guard started else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(debounce))
            guard !Task.isCancelled else { return }
            await self?.downloadingLibraryOnWatch(trigger: trigger)
        }
    }

    private func scheduleRetry(after delay: TimeInterval) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.downloadingLibraryOnWatch(trigger: .automaticLibraryDownload)
        }
    }

    /// Delay until the earliest persisted retry deadline, clamped so a single
    /// reconciliation pass never becomes a busy loop.
    private func nextRetryDelay(engine: WLREReplicationEngine) -> TimeInterval {
        let now = Date()
        var earliest: Date?
        let ledger = engine.store.fetchLedger(accountID: engine.accountID, deviceID: engine.deviceID)
        for entry in ledger where entry.eligibility.isEligible && !entry.isAvailableOfflineOnWatch {
            if let due = entry.nextRetryDate, due > now {
                earliest = min(earliest ?? due, due)
            }
        }
        for job in engine.store.fetchTransportJobs(accountID: engine.accountID, deviceID: engine.deviceID) where job.state == .failed || job.state == .queued {
            if let due = job.nextRetryDate, due > now {
                earliest = min(earliest ?? due, due)
            }
        }
        guard let earliest else { return 45 }
        return min(900, max(20, earliest.timeIntervalSince(now)))
    }

    // MARK: Inbound events

    private func handleIncoming(_ envelope: WLRETransportEnvelope) async {
        guard isConfigured, let engine else { return }
        let followUp = await engine.handleIncomingEnvelope(envelope)
        refreshProgress()
        if followUp {
            await downloadingLibraryOnWatch(trigger: envelope.kind == .libraryInventoryDigest || envelope.kind == .libraryInventoryPage || envelope.kind == .libraryReconciliation ? .watchInventoryUpdate : .verificationReceipt)
        } else if automaticDownloadEnabled, !paused, envelope.kind == .libraryReceipt {
            scheduleRetry(after: nextRetryDelay(engine: engine))
        }
        WLREBackgroundScheduler.shared.scheduleNextIfNeeded()
    }

    private func handleIncomingFile(_ url: URL, journal: WLREIncomingJournalEntry?) {
        engine?.handleStagedIncomingFile(at: url, journal: journal)
    }

    private func handleTransferFinished(operationID: UUID, errorText: String?) {
        guard let engine else { return }
        engine.handleTransportFinished(operationID: operationID, errorDescription: errorText)
        refreshProgress()
        if errorText == nil {
            requestReconcile(trigger: .fileTransferCompleted, debounce: 0.3)
        } else if automaticDownloadEnabled, !paused {
            scheduleRetry(after: nextRetryDelay(engine: engine))
        }
    }

    // MARK: Background opportunities

    func handleBackgroundOpportunity() async {
        lastBackgroundOpportunity = Date()
        await downloadingLibraryOnWatch(trigger: .backgroundOpportunity)
    }

    // MARK: Progress and diagnostics

    func refreshProgress() {
        guard let engine else {
            progress = WLREProgressSnapshot()
            liveStatus = WLRELiveDownloadStatus()
            return
        }
        let snapshot = engine.progressSnapshot()
        progress = snapshot
        liveStatus = makeLiveStatus(engine: engine, snapshot: snapshot)
        health = WLREHealthMonitor.evaluate(
            summary: snapshot.ledger,
            completion: snapshot.completion,
            paused: paused,
            preferenceEnabled: automaticDownloadEnabled,
            sessionActivated: sessionActivated,
            watchPaired: isWatchPaired,
            lastError: snapshot.lastError
        )
        lastHealthReasons = health.reasons
    }

    private func makeLiveStatus(engine: WLREReplicationEngine, snapshot: WLREProgressSnapshot) -> WLRELiveDownloadStatus {
        let revision = engine.store.intValue(forKey: WLREReplicationEngine.Keys.revision) ?? 0
        let ledger = engine.store.fetchLedger(accountID: engine.accountID, deviceID: engine.deviceID)
        let remaining = ledger
            .filter { $0.desiredRevision == revision && $0.eligibility.isEligible && !$0.isAvailableOfflineOnWatch }
            .sorted { lhs, rhs in
                lhs.createdAt == rhs.createdAt ? lhs.assetID < rhs.assetID : lhs.createdAt < rhs.createdAt
            }
        let active = remaining.filter {
            $0.transportState == .submitted || $0.preparationState == .downloading
        }
        let ordered = active + remaining.filter { entry in !active.contains(entry) }
        let current = ordered.first
        let next = ordered.dropFirst().first
        let total = snapshot.ledger.eligibleAssets
        let completed = snapshot.ledger.verifiedOfflineAssets
        let fraction: Double
        if total > 0 {
            fraction = min(1, max(0, Double(completed) / Double(total)))
        } else {
            fraction = snapshot.completion.barrierPassed ? 1 : 0
        }
        let phase: String
        if remaining.isEmpty {
            phase = total > 0 ? "All songs are on Apple Watch" : "Waiting for your library"
        } else if active.contains(where: { $0.transportState == .submitted }) {
            phase = "Sending to Apple Watch"
        } else if active.contains(where: { $0.preparationState == .downloading }) {
            phase = "Downloading to iPhone"
        } else if remaining.contains(where: { $0.preparationState == .prepared }) {
            phase = "Preparing to send"
        } else {
            phase = "Preparing songs"
        }
        func song(_ entry: WLREAssetLedgerEntry?) -> (String?, String?) {
            guard let entry else { return (nil, nil) }
            if let cached = songCache[entry.trackID] {
                return (cached.title, cached.artist)
            }
            return (entry.trackID, nil)
        }
        let currentSong = song(current)
        let nextSong = song(next)
        return WLRELiveDownloadStatus(
            phase: phase,
            currentTitle: currentSong.0,
            currentArtist: currentSong.1,
            nextTitle: nextSong.0,
            nextArtist: nextSong.1,
            completed: completed,
            total: total,
            fraction: fraction,
            isActive: automaticDownloadEnabled && !paused && !remaining.isEmpty
        )
    }

    func diagnosticsSnapshot() -> WLREDiagnosticsSnapshot {
        let session = WSESessionManager.shared
        guard let engine else {
            return WLREDiagnosticsSnapshot(
                sessionState: isConfigured ? "idle" : "not configured",
                sessionActivation: session.activation.rawValue,
                reachable: session.isReachable,
                hasContentPending: session.hasContentPending,
                watchStorage: "Not configured",
                completionHeadline: statusHeadline
            )
        }
        return WLREDiagnosticsEngine.snapshot(
            store: engine.store,
            accountID: engine.accountID,
            deviceID: engine.deviceID,
            sessionState: progress.sessionState.rawValue,
            sessionActivation: session.activation.rawValue,
            reachable: session.isReachable,
            hasContentPending: session.hasContentPending,
            outstandingFileTransfers: session.outstandingWLREFileTransferCount,
            outstandingUserInfoTransfers: session.outstandingWLREUserInfoTransferCount,
            watchStorage: engine.watchStorage,
            completion: progress.completion,
            lastBackgroundOpportunity: lastBackgroundOpportunity,
            lastPlaybackResolution: nil
        )
    }

    /// Tracks that are not offline-ready, with the persisted reason. Used by
    /// the Download Details screen. No URLs, tokens or account ids are exposed.
    func problemTracks(limit: Int = 200) -> [WLREProblemTrack] {
        guard let engine else { return [] }
        let revision = engine.store.intValue(forKey: WLREReplicationEngine.Keys.revision) ?? 0
        let ledger = engine.store.fetchLedger(accountID: engine.accountID, deviceID: engine.deviceID)
        let filtered = ledger.filter { entry in
            entry.desiredRevision == revision && !entry.isAvailableOfflineOnWatch
                && (entry.eligibility != .requiresSourceResolution || entry.lastErrorCode != nil || entry.preparationState == .downloading)
        }.sorted { lhs, rhs in
            if lhs.eligibility.isEligible != rhs.eligibility.isEligible { return lhs.eligibility.isEligible && !rhs.eligibility.isEligible }
            return lhs.assetID < rhs.assetID
        }
        let songLookup = songCache
        return filtered.prefix(limit).map { entry in
            let song = songLookup[entry.trackID]
            let summary: String
            if let code = entry.lastErrorCode {
                if code == "storageBlocked" {
                    summary = "Waiting for free space on the Apple Watch."
                } else if let category = WLREFailureCategory(rawValue: code) {
                    summary = category.summary
                } else {
                    summary = entry.eligibility.title
                }
            } else {
                switch entry.preparationState {
                case .downloading: summary = "Downloading to this iPhone."
                case .pending, .resolvingSource, .verifyingSource: summary = "Preparing the audio file."
                case .prepared: summary = entry.isAwaitingWatch ? "Waiting for the Apple Watch to confirm." : "Waiting to transfer."
                default: summary = entry.eligibility.title
                }
            }
            return WLREProblemTrack(
                id: entry.assetID,
                trackID: entry.trackID,
                title: song?.title ?? entry.trackID,
                artist: song?.artist ?? "",
                eligibility: entry.eligibility,
                summary: summary,
                isEligible: entry.eligibility.isEligible
            )
        }
    }

    // MARK: Debug-only simulation hooks (diagnostics screen)

    #if DEBUG
    func debugReconcileNow() {
        Task { @MainActor in await self.downloadingLibraryOnWatch(trigger: .recovery) }
    }

    /// Simulates a transport interruption: submitted jobs are re-queued as if
    /// the system dropped them. Recovery must correlate and resubmit safely.
    func debugSimulateTransportInterruption() {
        guard let engine else { return }
        let now = Date()
        for var job in engine.store.fetchTransportJobs(accountID: engine.accountID, deviceID: engine.deviceID) where job.state == .submitted {
            job.state = .queued
            job.submittedAt = nil
            job.updatedAt = now
            try? engine.store.saveTransportJob(job)
        }
        debugReconcileNow()
    }

    /// Simulates lost acknowledgements: the watch keeps the installed assets
    /// and its inventory, while the sender ledger looks unconfirmed again. The
    /// next inventory reconciliation must repair the ledger without resending.
    func debugSimulateLostAcknowledgement() {
        guard let engine else { return }
        let now = Date()
        for var entry in engine.store.fetchLedger(accountID: engine.accountID, deviceID: engine.deviceID) where entry.isAvailableOfflineOnWatch {
            entry.transportState = .submitted
            entry.verificationState = .pending
            entry.installationState = .none
            entry.updatedAt = now
            try? engine.store.saveLedger(entry)
        }
        debugReconcileNow()
    }

    /// Asks the watch to re-verify installed files; a corrupted file on the
    /// watch is rejected with a checksum failure and re-prepared/resent.
    func debugSimulateCorruptedAsset() {
        verifyDownloadedLibrary()
    }

    func debugSimulateUnknownStorage() {
        engine?.debugSimulateUnknownStorage()
        refreshProgress()
    }
    #endif
}

/// Registers and schedules the two iOS background task kinds used by WLRE.
/// Registration happens once during application initialization; scheduling is
/// best effort and never assumed to run at an exact time.
@MainActor
final class WLREBackgroundScheduler {
    static let shared = WLREBackgroundScheduler()
    static let refreshIdentifier = "com.opentune.watch.library.refresh"
    static let processingIdentifier = "com.opentune.watch.library.processing"

    private var registered = false
    private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.library.background")

    private init() {}

    func register() {
        guard !registered else { return }
        registered = true
        let refreshRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshIdentifier, using: nil) { @Sendable task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = WLREBackgroundTaskBox(refresh)
            Task { @MainActor in Self.shared.handle(box) }
        }
        let processingRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processingIdentifier, using: nil) { @Sendable task in
            guard let processing = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = WLREBackgroundTaskBox(processing)
            Task { @MainActor in Self.shared.handle(box) }
        }
        if !refreshRegistered || !processingRegistered {
            logger.error("WLRE background task registration failed refresh=\(refreshRegistered, privacy: .public) processing=\(processingRegistered, privacy: .public)")
        }
        scheduleNextIfNeeded()
    }

    func scheduleNextIfNeeded() {
        let coordinator = WLRECoordinator.shared
        guard coordinator.isConfigured, coordinator.automaticDownloadEnabled, !coordinator.paused, !coordinator.progress.completion.barrierPassed else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshIdentifier)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingIdentifier)
            return
        }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshIdentifier)
        let refresh = BGAppRefreshTaskRequest(identifier: Self.refreshIdentifier)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(refresh)
        } catch {
            logger.debug("WLRE refresh submit failed: \(error.localizedDescription, privacy: .public)")
        }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingIdentifier)
        let processing = BGProcessingTaskRequest(identifier: Self.processingIdentifier)
        processing.requiresNetworkConnectivity = false
        processing.requiresExternalPower = false
        processing.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do {
            try BGTaskScheduler.shared.submit(processing)
        } catch {
            logger.debug("WLRE processing submit failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handle(_ box: WLREBackgroundTaskBox) {
        scheduleNextIfNeeded()
        let work = Task { @MainActor in
            // A background launch can run before any SwiftUI scene exists.
            if let library = AppPlaybackBridge.shared.library {
                WLRECoordinator.shared.start(library: library)
            }
            await WLRECoordinator.shared.handleBackgroundOpportunity()
            box.complete(!Task.isCancelled)
        }
        // Persisted state is transactional; cancelling stops new steps and
        // the next opportunity resumes from the durable ledger.
        box.setExpirationHandler { @Sendable in
            work.cancel()
            box.complete(false)
        }
    }
}

/// Thread-safe wrapper so the non-Sendable `BGTask` never crosses into a
/// `@MainActor` task closure.
private final class WLREBackgroundTaskBox: @unchecked Sendable {
    private let task: BGTask
    private let lock = NSLock()
    private var finished = false

    init(_ task: BGTask) { self.task = task }

    func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
        task.expirationHandler = handler
    }

    func complete(_ success: Bool) {
        lock.lock()
        let alreadyFinished = finished
        finished = true
        lock.unlock()
        guard !alreadyFinished else { return }
        task.setTaskCompleted(success: success)
    }
}
