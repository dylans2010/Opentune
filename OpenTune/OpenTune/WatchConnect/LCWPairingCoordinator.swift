import Foundation
import Observation
import OSLog

/// Drives Listenify application-level pairing with an Apple Watch.
///
/// System pairing (iPhone + Watch app) is Apple's; this coordinator never
/// pretends to scan for watches. It reacts to what WatchConnectivity reports,
/// runs the persistent state machine in `LCWPairingStateMachine`, and keeps a
/// recoverable record so a disconnection never forces the user to start again.
@MainActor
@Observable
final class LCWPairingCoordinator {
    static let shared = LCWPairingCoordinator()

    // MARK: Published state

    private(set) var record = LCWPairingRecord()
    private(set) var activeSession: LCWPairingSession?
    private(set) var watchCapabilities: LCWCapabilities?
    private(set) var errorMessage: String?
    private(set) var isBusy = false
    private(set) var lastSyncAt: Date?
    private(set) var syncJob: LCWSyncJob?
    private(set) var syncSummary: String?
    private(set) var plan: LCWMusicSyncCoordinator.Plan?
    private(set) var manifest: LCWSyncManifest?
    private(set) var awaitingWatchConfirmation = false

    /// Chosen content, kept across relaunch.
    private(set) var selectedTrackIDs: Set<String> = []
    private(set) var selectedPlaylistIDs: Set<String> = []
    private(set) var preferences = LCWSyncPreferences()

    // MARK: Dependencies

    @ObservationIgnored private let connectivity = LCWConnectivityManager.shared
    @ObservationIgnored private let registry = LCWDeviceRegistry.shared
    @ObservationIgnored private let accountBridge = LCWAccountBridge.shared
    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.pairing")
    @ObservationIgnored private var accountID: String?
    @ObservationIgnored private var handshakeDeadline: Task<Void, Never>?

    private init() {
        load()
        connectivity.setHandler { [weak self] envelope in
            self?.handle(envelope: envelope)
        }
        if let watch = registry.watch {
            record.state = watch.pairingState
            record.device = watch.device
            record.accountScope = watch.accountScope
            preferences = watch.preferences
            lastSyncAt = watch.lastSyncAt
        }
    }

    // MARK: Derived

    var state: LCWPairingState { record.state }
    var isPaired: Bool { record.state.isPaired && registry.hasRegisteredWatch }
    var registeredWatch: LCWRegisteredWatch? { registry.watch }
    var connectionState: LCWConnectionState { connectionStateNow }
    var isReachable: Bool { connectivity.isReachable }
    var watchInstalled: Bool { connectivity.isWatchAppInstalled }
    var watchSystemPaired: Bool { connectivity.isWatchPaired }
    var confirmationCode: String? { activeSession?.confirmationCode }
    var discoveredDevice: LCWDeviceInfo? { pendingWatchDevice ?? registry.watch?.device }

    private var connectionStateNow: LCWConnectionState {
        switch connectivity.activation {
        case .unsupported: return .unsupported
        case .unknown: return .unknown
        case .notActivated, .inactive: return .notActivated
        case .active:
            if !connectivity.isWatchPaired { return .activatedNoWatch }
            if !connectivity.isWatchAppInstalled { return .watchNotInstalled }
            if registry.watch != nil && connectivity.isReachable { return .paired }
            return connectivity.isReachable ? .reachable : .unreachable
        }
    }

    func setAccountID(_ accountID: String?) {
        self.accountID = accountID
        connectivity.setSecurityScope(
            accountScope: accountBridge.accountScope(accountID: accountID),
            knownInstallations: knownInstallations()
        )
    }

    private func knownInstallations() -> Set<String> {
        var ids: Set<String> = [connectivity.localInstallationID]
        if let watch = registry.watch { ids.insert(watch.installationID) }
        if let responder = activeSession?.responderInstallationID { ids.insert(responder) }
        return ids
    }

    // MARK: Lifecycle

    func resumeSetup() {
        guard !isPaired else { return }
        if record.state == .notConfigured || record.state == .revoked {
            record = LCWPairingRecord(preferences: preferences)
        }
        connectivity.activateIfNeeded()
        Task { await refreshSystemPairingAfterActivation() }
    }

    func beginSetup() {
        errorMessage = nil
        connectivity.activateIfNeeded()
        transition(.beginSetup)
        Task { await refreshSystemPairingAfterActivation() }
    }

    func refreshSystemPairing() {
        connectivity.activateIfNeeded()
        connectivity.refreshState()
        Task { await refreshSystemPairingAfterActivation() }
    }

    private func refreshSystemPairingAfterActivation() async {
        // Activation is asynchronous; give WCSession a moment to report the
        // real pairing and installation state before deciding.
        for _ in 0..<10 where connectivity.activation != .active {
            try? await Task.sleep(for: .milliseconds(150))
        }
        connectivity.refreshState()
        if connectivity.activation == .unsupported {
            fail(LCWTransportError.sessionUnsupported.localizedDescription)
            return
        }
        guard connectivity.isWatchPaired else {
            transition(.systemPairingMissing)
            if record.state != .watchNotPaired && record.state != .checkingSystemPairing {
                record.state = .watchNotPaired
            }
            return
        }
        guard connectivity.isWatchAppInstalled else {
            transition(.watchAppMissing)
            record.state = .watchAppNotInstalled
            return
        }
        startHandshake()
    }

    func startHandshake() {
        guard connectivity.isWatchAppInstalled else { return }
        transition(.watchBecameReachable)
        transition(.handshakeCompleted)
        if record.state != .handshakeStarted && record.state != .awaitingConfirmation {
            record.state = .handshakeStarted
        }
        let session = LCWPairingSession(
            initiatorInstallationID: connectivity.localInstallationID,
            accountScope: accountBridge.accountScope(accountID: accountID)
        )
        activeSession = session
        isBusy = true
        errorMessage = nil
        let envelope: LCWEnvelope
        do {
            let watchInstallation = registry.watch?.installationID
            envelope = try LCWEnvelope(
                type: .pairingRequest,
                originInstallationID: connectivity.localInstallationID,
                destinationInstallationID: watchInstallation,
                accountScope: session.accountScope,
                expiresAt: session.expiresAt,
                requiresAcknowledgement: true,
                body: session
            )
        } catch {
            isBusy = false
            fail(error.localizedDescription)
            return
        }
        handshakeDeadline?.cancel()
        handshakeDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard let self, !Task.isCancelled else { return }
            if self.activeSession?.isConfirmed == false, self.state == .handshakeStarted {
                self.activeSession = nil
                self.isBusy = false
                self.errorMessage = "Your Apple Watch did not answer. Open Listenify on the watch, then try again."
                self.transition(.sessionExpired)
            }
        }
        Task {
            do {
                try await connectivity.sendInteractive(envelope)
            } catch {
                // Not reachable is not a failure state: keep waiting.
                isBusy = false
                if connectivity.isWatchAppInstalled {
                    record.state = .waitingForWatch
                    errorMessage = "Open Listenify on your Apple Watch, then try again."
                } else {
                    fail(error.localizedDescription)
                }
            }
        }
    }

    func sendConfirmationCode() {
        guard let session = activeSession, let responder = session.responderInstallationID else { return }
        do {
            let body = LCWPairingConfirmationBody(
                sessionID: session.id,
                confirmationCode: session.confirmationCode,
                installationID: responder,
                accountScope: session.accountScope
            )
            let envelope = try LCWEnvelope(
                type: .pairingResponse,
                originInstallationID: connectivity.localInstallationID,
                destinationInstallationID: responder,
                accountScope: session.accountScope,
                expiresAt: session.expiresAt,
                requiresAcknowledgement: true,
                body: body
            )
            connectivity.send(envelope)
        } catch {
            fail(error.localizedDescription)
        }
    }

    func cancelSetup() {
        handshakeDeadline?.cancel()
        if let session = activeSession {
            if let envelope = try? LCWEnvelope(
                type: .pairingCancelled,
                originInstallationID: connectivity.localInstallationID,
                destinationInstallationID: session.responderInstallationID,
                correlationID: session.id,
                rejectReason: .unauthorized
            ) {
                connectivity.send(envelope)
            }
        }
        activeSession = nil
        awaitingWatchConfirmation = false
        isBusy = false
        errorMessage = nil
        transition(.cancellation)
    }

    // MARK: Account + registration

    func authorizeAccount(accountID: String?) {
        setAccountID(accountID)
        guard let watch = activeSession?.responderInstallationID ?? registry.watch?.installationID else {
            fail("The Apple Watch identity is not known yet.")
            return
        }
        transition(.confirmationAccepted)
        activeSession?.isConfirmed = true
        awaitingWatchConfirmation = false
        isBusy = true
        do {
            let grant = try accountBridge.makeGrant(accountID: accountID, watchInstallationID: watch)
            let envelope = try LCWEnvelope(
                type: .authorizationGrant,
                originInstallationID: connectivity.localInstallationID,
                destinationInstallationID: watch,
                accountScope: grant.accountScope,
                requiresAcknowledgement: true,
                body: grant
            )
            connectivity.send(envelope)
        } catch {
            isBusy = false
            fail(error.localizedDescription)
            transition(.authorizationFailed)
            return
        }
        transition(.authorizationSucceeded)
        isBusy = false
        registerDevice()
    }

    func registerDevice() {
        guard let session = activeSession,
              let watchInstallation = session.responderInstallationID,
              let device = watchDeviceInfo(installationID: watchInstallation),
              let scope = accountBridge.accountScope(accountID: accountID) else {
            fail("The Apple Watch did not send its device details. Try connecting again.")
            return
        }
        transition(.registrationSucceeded)
        let grant = try? accountBridge.makeGrant(accountID: accountID, watchInstallationID: watchInstallation)
        let registered = LCWRegisteredWatch(
            installationID: watchInstallation,
            device: device,
            capabilities: watchCapabilities,
            pairingState: .paired,
            playbackMode: preferences.playbackMode,
            preferences: preferences,
            accountScope: scope,
            grantID: grant?.id,
            grantExpiresAt: grant?.expiresAt
        )
        registry.register(registered)
        record.device = device
        record.accountScope = scope
        persist()
        if let envelope = try? LCWEnvelope(
            type: .deviceRegistration,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: watchInstallation,
            accountScope: scope,
            requiresAcknowledgement: true,
            body: LCWDeviceRegistrationBody(
                installationID: watchInstallation,
                accountScope: scope,
                registeredAt: Date(),
                grantID: grant?.id ?? "",
                preferences: preferences
            )
        ) {
            connectivity.send(envelope)
        }
    }

    private func watchDeviceInfo(installationID: String) -> LCWDeviceInfo? {
        if let existing = registry.watch, existing.installationID == installationID {
            return existing.device
        }
        return pendingWatchDevice
    }

    @ObservationIgnored private var pendingWatchDevice: LCWDeviceInfo?

    // MARK: Configuration steps

    func choosePlaybackMode(_ mode: LCWPlaybackMode) {
        preferences.playbackMode = mode
        record.playbackMode = mode
        registry.update { $0.playbackMode = mode; $0.preferences = self.preferences }
        transition(.playbackModeChosen)
        persist()
    }

    func commitMusicSelection(trackIDs: Set<String>, playlistIDs: Set<String>) {
        selectedTrackIDs = trackIDs
        selectedPlaylistIDs = playlistIDs
        preferences.syncedTrackIDs = Array(trackIDs)
        preferences.syncedPlaylistIDs = Array(playlistIDs)
        transition(.musicChosen)
        persist()
    }

    func commitAutomaticSync(_ automatic: LCWAutoSyncPreferences) {
        preferences.automatic = automatic
        transition(.automaticSyncChosen)
        persist()
    }

    func commitStorage(_ storage: LCWStoragePreferences) {
        preferences.storage = storage
        transition(.storageChosen)
        persist()
    }

    // MARK: Synchronization

    func prepareSync(input: LCWMusicSyncCoordinator.Input) {
        let revision = max(input.revision, (manifest?.revision ?? 0) + 1)
        var planInput = input
        planInput.revision = revision
        let plan = LCWMusicSyncCoordinator.plan(
            input: planInput,
            selectedTrackIDs: selectedTrackIDs,
            selectedPlaylistIDs: selectedPlaylistIDs
        )
        self.plan = plan
        manifest = plan.manifest
        transition(.preparationFinished)
        let envelope: LCWEnvelope?
        do {
            envelope = try LCWEnvelope(
                type: .transferManifest,
                originInstallationID: connectivity.localInstallationID,
                destinationInstallationID: registry.watch?.installationID,
                accountScope: registry.watch?.accountScope,
                revision: plan.manifest.revision,
                requiresAcknowledgement: false,
                body: plan.manifest
            )
        } catch {
            fail(error.localizedDescription)
            return
        }
        guard let envelope else { return }
        connectivity.send(envelope)
        if let watch = registry.watch?.installationID,
           let request = try? LCWEnvelope(
               type: .syncRequest,
               originInstallationID: connectivity.localInstallationID,
               destinationInstallationID: watch,
               accountScope: registry.watch?.accountScope,
               revision: plan.manifest.revision,
               body: LCWSyncRequestBody(manifestRevision: plan.manifest.revision, requestedAt: Date(), fullResync: false)
           ) {
            connectivity.send(request)
        }
        registry.update {
            $0.preferences = self.preferences
            $0.manifestRevision = plan.manifest.revision
            $0.pendingItemCount = plan.manifest.entries.count
        }
        transition(.syncStarted)
        syncSummary = "Waiting for the Apple Watch to confirm the transfer list."
    }

    func syncNow(input: LCWMusicSyncCoordinator.Input? = nil) {
        if let input {
            prepareSync(input: input)
            return
        }
        guard let watch = registry.watch, let manifest else {
            requestWatchState()
            return
        }
        record.state = .syncing
        registry.setConnection(.syncing)
        if let envelope = try? LCWEnvelope(
            type: .syncRequest,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: watch.installationID,
            accountScope: watch.accountScope,
            revision: manifest.revision,
            body: LCWSyncRequestBody(manifestRevision: manifest.revision, requestedAt: Date(), fullResync: false)
        ) {
            connectivity.send(envelope)
        }
        syncSummary = "Sync requested. The Apple Watch continues in the background."
    }

    func requestWatchState() {
        guard let watch = registry.watch,
              let envelope = try? LCWEnvelope(
                  type: .hello,
                  originInstallationID: connectivity.localInstallationID,
                  destinationInstallationID: watch.installationID,
                  accountScope: watch.accountScope,
                  requiresAcknowledgement: true,
                  body: LCWDeviceInfo(
                      installationID: connectivity.localInstallationID,
                      deviceName: "iPhone",
                      systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                      appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                      buildNumber: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
                  )
              ) else { return }
        connectivity.send(envelope)
    }

    func retrySync() {
        guard let watch = registry.watch else { return }
        registry.update { $0.failedItemCount = 0; $0.pairingState = .syncing }
        if let envelope = try? LCWEnvelope(
            type: .syncRequest,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: watch.installationID,
            accountScope: watch.accountScope,
            body: LCWSyncRequestBody(manifestRevision: watch.manifestRevision, requestedAt: Date(), fullResync: true)
        ) {
            connectivity.send(envelope)
        }
    }

    // MARK: Removal + recovery

    func removeWatch(removeLocalData: Bool = true) {
        guard let watch = registry.watch else { return }
        if let envelope = try? LCWEnvelope(
            type: .deviceRemoval,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: watch.installationID,
            accountScope: watch.accountScope,
            body: LCWDeviceRemovalBody(
                installationID: watch.installationID,
                removeLocalData: removeLocalData,
                revokedGrantID: watch.grantID
            )
        ) {
            connectivity.send(envelope)
        }
        registry.remove()
        record = LCWPairingRecord(preferences: preferences)
        activeSession = nil
        lastSyncAt = nil
        syncJob = nil
        errorMessage = nil
        persist()
    }

    func setUpAgain() {
        registry.update { $0.pairingState = .disconnected }
        record.state = .notConfigured
        record.device = nil
        beginSetup()
    }

    func recoverFromFailure() {
        errorMessage = nil
        transition(.retry)
        refreshSystemPairing()
    }

    func refreshConnection() {
        connectivity.refreshState()
        guard let watch = registry.watch else { return }
        if connectivity.isReachable {
            if watch.pairingState == .disconnected { registry.setConnection(.paired) }
            requestWatchState()
        } else if connectivity.isWatchAppInstalled {
            registry.setConnection(.disconnected)
        }
    }

    // MARK: Envelope handling

    private func handle(envelope: LCWEnvelope) {
        switch envelope.type {
        case .pairingChallenge:
            guard let device = try? envelope.decodePayload(LCWDeviceInfo.self) else { return }
            pendingWatchDevice = device
            if let capabilities = try? envelope.decodePayload(LCWCapabilities.self) {
                watchCapabilities = capabilities
            }
            activeSession?.responderInstallationID = device.installationID
            awaitingWatchConfirmation = true
            isBusy = false
            handshakeDeadline?.cancel()
            sendConfirmationCode()
            connectivity.setSecurityScope(
                accountScope: accountBridge.accountScope(accountID: accountID),
                knownInstallations: knownInstallations()
            )
        case .helloReply:
            if let device = try? envelope.decodePayload(LCWDeviceInfo.self) {
                watchCapabilities = (try? envelope.decodePayload(LCWCapabilities.self)) ?? watchCapabilities
                registry.update { $0.device = device; $0.pairingState = .paired }
                connectivity.setSecurityScope(
                    accountScope: accountBridge.accountScope(accountID: accountID),
                    knownInstallations: knownInstallations()
                )
            }
        case .capabilityReport:
            watchCapabilities = try? envelope.decodePayload(LCWCapabilities.self)
        case .pairingApproved:
            activeSession?.isConfirmed = true
            awaitingWatchConfirmation = false
            errorMessage = nil
        case .pairingRejected, .pairingCancelled:
            cancelSetup()
        case .authorizationStatus:
            // The watch confirms it stored the grant.
            break
        case .syncState:
            guard let job = try? envelope.decodePayload(LCWSyncJob.self) else { return }
            apply(job: job)
        case .transferResult:
            guard let result = try? envelope.decodePayload(LCWTransferResultBody.self) else { return }
            apply(result: result)
        case .storageReport:
            if let report = try? envelope.decodePayload(LCWStorageReport.self) {
                registry.update { $0.storage = report }
            }
        case .ping:
            if let pong = try? LCWEnvelope(
                type: .pong,
                originInstallationID: connectivity.localInstallationID,
                destinationInstallationID: envelope.originInstallationID,
                correlationID: envelope.messageID
            ) {
                connectivity.send(pong)
            }
        case .deviceRevocation:
            registry.remove()
            record.state = .revoked
            persist()
        default:
            break
        }
    }

    private func apply(job: LCWSyncJob) {
        syncJob = job
        if job.verifiedBytes > 0 {
            syncSummary = "\(job.completedIDs.count) of \(job.completedIDs.count + job.pendingIDs.count + job.failedIDs.count) items verified"
        }
        registry.update {
            $0.syncedItemCount = job.completedIDs.count
            $0.pendingItemCount = job.pendingIDs.count
            $0.failedItemCount = job.failedIDs.count
            $0.manifestRevision = job.manifestRevision
            if job.isFinished && job.failedIDs.isEmpty {
                $0.lastSyncAt = Date()
                $0.pairingState = .paired
            } else if job.isFinished {
                $0.pairingState = .pairedWithPendingSync
            } else {
                $0.pairingState = .syncing
            }
        }
        lastSyncAt = job.isFinished && job.failedIDs.isEmpty ? Date() : lastSyncAt
        if job.isFinished {
            record.state = job.failedIDs.isEmpty ? .paired : .pairedWithPendingSync
            if job.failedIDs.isEmpty { transition(.syncVerified) } else { transition(.syncPending) }
        } else if state == .preparingSync || state == .syncing || state == .configuringStorage {
            record.state = .syncing
        }
        persist()
    }

    private func apply(result: LCWTransferResultBody) {
        registry.update { watch in
            switch result.state {
            case .complete, .verifying:
                watch.syncedItemCount += 1
                watch.pendingItemCount = max(0, watch.pendingItemCount - 1)
            case .failed:
                watch.failedItemCount += 1
                watch.pendingItemCount = max(0, watch.pendingItemCount - 1)
            default:
                break
            }
        }
    }

    // MARK: State machine

    private func transition(_ event: LCWPairingEvent) {
        switch record.applying(event) {
        case .success(let next):
            record = next
            if next.state == .paired, let watch = registry.watch {
                registry.setConnection(.paired)
                _ = watch
            }
            persist()
        case .failure(let error):
            logger.debug("transition \(self.record.state.rawValue, privacy: .public) + \(event.rawValue, privacy: .public) refused: \(error.message, privacy: .public)")
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        isBusy = false
        record.lastError = message
        transition(.failure)
    }

    // MARK: Persistence

    private struct Stored: Codable {
        var record: LCWPairingRecord
        var preferences: LCWSyncPreferences
        var selectedTrackIDs: [String]
        var selectedPlaylistIDs: [String]
    }

    private static var storageURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = support.appendingPathComponent("OpenTune/WatchConnect", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pairing.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let stored = try? decoder.decode(Stored.self, from: data) else { return }
        record = stored.record
        preferences = stored.preferences
        selectedTrackIDs = Set(stored.selectedTrackIDs)
        selectedPlaylistIDs = Set(stored.selectedPlaylistIDs)
    }

    private func persist() {
        let stored = Stored(
            record: record,
            preferences: preferences,
            selectedTrackIDs: Array(selectedTrackIDs),
            selectedPlaylistIDs: Array(selectedPlaylistIDs)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(stored) else { return }
        try? data.write(to: Self.storageURL, options: .atomic)
    }
}
