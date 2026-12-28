import Foundation
import Observation
import OSLog
import UIKit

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

    /// The library used for the last sync, kept so files can be offered from
    /// the manifest the watch confirmed.
    private(set) var lastInput: LCWMusicSyncCoordinator.Input?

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

    /// Opens the setup sheet. A six-digit code is made on this iPhone, so setup
    /// never waits for a system flag such as "watch app installed".
    func resumeSetup() {
        guard !isPaired else { return }
        if record.state == .notConfigured || record.state == .revoked {
            record = LCWPairingRecord(preferences: preferences)
        }
        connectivity.activateIfNeeded()
        connectivity.refreshState()
        openSession(keepingExisting: true)
        Task { await refreshSystemPairingAfterActivation() }
    }

    func beginSetup() {
        errorMessage = nil
        connectivity.activateIfNeeded()
        connectivity.refreshState()
        if record.state != .awaitingConfirmation {
            transition(.beginSetup)
            record.state = .handshakeStarted
        }
        openSession(keepingExisting: false)
        persist()
        sendPairingRequest()
        Task { await refreshSystemPairingAfterActivation() }
    }

    func refreshSystemPairing() {
        connectivity.activateIfNeeded()
        connectivity.refreshState()
        openSession(keepingExisting: true)
        Task { await refreshSystemPairingAfterActivation() }
    }

    /// Makes a fresh code. Used by "New Code" when the old one expired.
    func refreshPairingCode() {
        openSession(keepingExisting: false)
        errorMessage = nil
        sendPairingRequest()
    }

    private func openSession(keepingExisting: Bool) {
        if keepingExisting, let session = activeSession, !session.isExpired() { return }
        activeSession = LCWPairingSession(
            initiatorInstallationID: connectivity.localInstallationID,
            accountScope: accountBridge.accountScope(accountID: accountID)
        )
        pendingWatchDevice = nil
    }

    private func refreshSystemPairingAfterActivation() async {
        // Activation is asynchronous; give WCSession a moment to report the
        // real reachability before deciding what to show.
        for _ in 0..<10 where connectivity.activation != .active {
            try? await Task.sleep(for: .milliseconds(150))
        }
        connectivity.refreshState()
        if connectivity.activation == .unsupported {
            fail(LCWTransportError.sessionUnsupported.localizedDescription)
            return
        }
        if activeSession == nil { openSession(keepingExisting: true) }
        if connectivity.isReachable {
            sendPairingRequest()
            return
        }
        guard connectivity.isWatchPaired else {
            transition(.systemPairingMissing)
            record.state = .watchNotPaired
            errorMessage = "Pair an Apple Watch with this iPhone in Apple's Watch app first."
            persist()
            return
        }
        if record.state != .awaitingConfirmation {
            record.state = .waitingForWatch
            isBusy = false
            errorMessage = "Listening for your Apple Watch. Open Listenify on the watch, then try again."
            persist()
        }
    }

    func startHandshake() {
        sendPairingRequest()
    }

    /// Sends the code to the watch. Works whenever the watch app is reachable,
    /// even when the system reports the app as not installed.
    private func sendPairingRequest() {
        if activeSession == nil { openSession(keepingExisting: false) }
        guard let session = activeSession else { return }
        guard connectivity.activation == .active else {
            errorMessage = LCWTransportError.notActivated.localizedDescription
            return
        }
        guard connectivity.isReachable else {
            isBusy = false
            if record.state != .awaitingConfirmation {
                record.state = .handshakeStarted
            }
            errorMessage = "Open Listenify on your Apple Watch and keep it near this iPhone."
            persist()
            return
        }
        errorMessage = nil
        isBusy = record.state != .awaitingConfirmation
        let request = LCWPairingRequest(
            sessionID: session.id,
            nonce: session.nonce,
            confirmationCode: session.confirmationCode,
            accountScope: session.accountScope ?? accountBridge.accountScope(accountID: accountID),
            expiresAt: session.expiresAt,
            initiatorInstallationID: connectivity.localInstallationID,
            device: localDeviceInfo()
        )
        guard let envelope = try? LCWEnvelope(
            type: .pairingRequest,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: registry.watch?.installationID ?? pendingWatchDevice?.installationID,
            accountScope: request.accountScope,
            expiresAt: session.expiresAt,
            requiresAcknowledgement: true,
            body: request
        ) else {
            isBusy = false
            fail("The connection code could not be prepared.")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.connectivity.sendInteractive(envelope)
            } catch {
                // Not reachable is not a failure state: keep waiting quietly.
                self.isBusy = false
                if self.record.state != .awaitingConfirmation {
                    self.errorMessage = "Your Apple Watch did not answer yet. Open Listenify on the watch, then try again."
                }
            }
        }
        persist()
    }

    func sendConfirmationCode() {
        refreshPairingCode()
    }

    /// The iPhone's own device details, so the watch can show what it is
    /// connected to without inventing a name.
    private func localDeviceInfo() -> LCWDeviceInfo {
        LCWDeviceInfo(
            installationID: connectivity.localInstallationID,
            deviceName: UIDevice.current.name,
            modelIdentifier: UIDevice.current.model,
            systemVersion: UIDevice.current.systemVersion,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            buildNumber: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        )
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
        guard let session = activeSession else {
            fail("Start pairing again so the Apple Watch can be identified.")
            return
        }
        guard let watchInstallation = session.responderInstallationID ?? registry.watch?.installationID else {
            fail("The Apple Watch identity is not known yet. Check the code on both screens and try again.")
            return
        }
        activeSession?.responderInstallationID = watchInstallation
        finishRegistration(session: session, watchInstallation: watchInstallation)
    }

    func registerDevice() {
        authorizeAccount(accountID: accountID)
    }

    /// Completes pairing: mints the account grant, sends the shared pairing
    /// secret and the device record, then registers the watch on this iPhone.
    private func finishRegistration(session: LCWPairingSession, watchInstallation: String) {
        switch record.state {
        case .awaitingConfirmation, .handshakeStarted, .waitingForWatch, .checkingSystemPairing, .watchNotPaired:
            transition(.confirmationAccepted)   // -> authorizingAccount
        default:
            break
        }
        if record.state != .authorizingAccount && record.state != .registeringDevice {
            record.state = .authorizingAccount
        }
        activeSession?.isConfirmed = true
        awaitingWatchConfirmation = false
        isBusy = true

        let device = watchDeviceInfo(installationID: watchInstallation) ?? fallbackDevice(installationID: watchInstallation)
        let grant = try? accountBridge.makeGrant(accountID: accountID, watchInstallationID: watchInstallation)
        let scope = grant?.accountScope
            ?? activeSession?.accountScope
            ?? accountBridge.accountScope(accountID: accountID)
            ?? LCWSecurity.sha256Hex(watchInstallation)

        if let grant, let envelope = try? LCWEnvelope(
            type: .authorizationGrant,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: watchInstallation,
            accountScope: grant.accountScope,
            requiresAcknowledgement: true,
            body: grant
        ) {
            connectivity.send(envelope)
        }

        // The approval carries the secret the watch stores in its Keychain.
        if let envelope = try? LCWEnvelope(
            type: .pairingApproved,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: watchInstallation,
            accountScope: scope,
            requiresAcknowledgement: true,
            body: LCWPairingApproval(
                sessionID: session.id,
                secretBase64: LCWSecurity.randomSecret().base64EncodedString(),
                accountScope: scope,
                device: device,
                grantID: grant?.id
            )
        ) {
            connectivity.send(envelope)
        }

        transition(.authorizationSucceeded)   // -> registeringDevice
        transition(.registrationSucceeded)    // -> configuringPlayback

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
        isBusy = false
        errorMessage = nil
        connectivity.setSecurityScope(accountScope: scope, knownInstallations: knownInstallations())
        persist()
    }

    /// A record built only from what the watch sent. An unknown name stays
    /// "Apple Watch" instead of a guess.
    private func fallbackDevice(installationID: String) -> LCWDeviceInfo {
        let known = pendingWatchDevice ?? registry.watch?.device
        return LCWDeviceInfo(
            installationID: installationID,
            deviceName: known?.deviceName ?? "Apple Watch",
            modelIdentifier: known?.modelIdentifier,
            systemVersion: known?.systemVersion ?? "",
            appVersion: known?.appVersion ?? "",
            buildNumber: known?.buildNumber ?? "",
            isCellular: known?.isCellular ?? false
        )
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
        lastInput = planInput
        transition(.preparationFinished)

        // The watch gets the real playlists and track data first, then the
        // list of what to expect, then the audio files the user owns.
        LCWContentSender.sendLibrary(
            input: planInput,
            revision: plan.manifest.revision,
            accountScope: registry.watch?.accountScope,
            connectivity: connectivity
        )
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
        LCWContentSender.sendAudioFiles(
            manifest: plan.manifest,
            input: planInput,
            accountScope: registry.watch?.accountScope,
            connectivity: connectivity
        )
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
        case .pairingRequest:
            handleWatchPairingRequest(envelope)
        case .pairingChallenge:
            guard let challenge = try? envelope.decodePayload(LCWPairingChallenge.self) else { return }
            if let device = challenge.device { pendingWatchDevice = device }
            if let capabilities = challenge.capabilities { watchCapabilities = capabilities }
            activeSession?.responderInstallationID = challenge.responderInstallationID
            if record.state == .handshakeStarted { record.state = .awaitingConfirmation }
            isBusy = false
            handshakeDeadline?.cancel()
            persist()
        case .pairingResponse:
            handlePairingResponse(envelope)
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
            guard let summary = try? envelope.decodePayload(LCWStateSummary.self) else { return }
            apply(summary: summary)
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

    /// The watch's own report. Counts come from the watch, never from a guess.
    private func apply(summary: LCWStateSummary) {
        registry.update {
            $0.syncedItemCount = summary.completedCount
            $0.pendingItemCount = summary.pendingCount
            $0.failedItemCount = summary.failedCount
            $0.manifestRevision = max($0.manifestRevision, summary.manifestRevision)
            if summary.availableBytes > 0 {
                $0.storage = LCWStorageReport(
                    availableBytes: summary.availableBytes,
                    audioBytes: $0.storage?.audioBytes ?? 0,
                    artworkBytes: $0.storage?.artworkBytes ?? 0,
                    metadataBytes: $0.storage?.metadataBytes ?? 0,
                    limitBytes: $0.storage?.limitBytes ?? 0
                )
            }
            if summary.pendingCount == 0 && summary.failedCount == 0 {
                $0.lastSyncAt = Date()
                $0.pairingState = .paired
            } else if summary.failedCount > 0 {
                $0.pairingState = .pairedWithPendingSync
            } else {
                $0.pairingState = .syncing
            }
        }
        syncSummary = summary.lastError
            ?? "\(summary.completedCount) done · \(summary.pendingCount) pending · \(summary.failedCount) failed"
        if summary.pendingCount == 0 && summary.failedCount == 0 && record.state.isPaired {
            record.state = .paired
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

    // MARK: Code pairing

    /// The watch asked to start. The iPhone answers with the code it already
    /// holds, so one tap on the watch is all that is needed.
    private func handleWatchPairingRequest(_ envelope: LCWEnvelope) {
        guard envelope.originInstallationID != connectivity.localInstallationID else { return }
        guard let request = try? envelope.decodePayload(LCWPairingRequest.self) else {
            errorMessage = "The Apple Watch sent a request Listenify could not read."
            return
        }
        guard request.expiresAt > Date() else {
            errorMessage = "That request expired. Tap Pair Apple Watch again."
            return
        }
        if isPaired { return }
        if record.state == .revoked || record.state == .notConfigured {
            record.state = .checkingSystemPairing
        }
        if activeSession == nil || activeSession?.isExpired() == true {
            openSession(keepingExisting: false)
        }
        activeSession?.responderInstallationID = request.initiatorInstallationID
        if let device = request.device { pendingWatchDevice = device }
        if let capabilities = request.capabilities { watchCapabilities = capabilities }
        errorMessage = nil
        isBusy = false
        if record.state != .awaitingConfirmation {
            record.state = .awaitingConfirmation
        }
        persist()
        if let session = activeSession {
            sendChallenge(session: session, to: request.initiatorInstallationID)
        }
    }

    private func sendChallenge(session: LCWPairingSession, to installationID: String) {
        let body = LCWPairingChallenge(
            sessionID: session.id,
            confirmationCode: session.confirmationCode,
            responderInstallationID: connectivity.localInstallationID,
            expiresAt: session.expiresAt,
            device: localDeviceInfo(),
            capabilities: watchCapabilities
        )
        guard let envelope = try? LCWEnvelope(
            type: .pairingChallenge,
            originInstallationID: connectivity.localInstallationID,
            destinationInstallationID: installationID,
            accountScope: session.accountScope ?? accountBridge.accountScope(accountID: accountID),
            expiresAt: session.expiresAt,
            requiresAcknowledgement: true,
            body: body
        ) else { return }
        connectivity.send(envelope)
    }

    /// The watch accepted the code. The iPhone compares the code itself, then
    /// authorizes and registers without asking the person to tap again.
    private func handlePairingResponse(_ envelope: LCWEnvelope) {
        guard let confirmation = try? envelope.decodePayload(LCWPairingConfirmation.self) else { return }
        guard var session = activeSession, session.id == confirmation.sessionID else { return }
        guard confirmation.accepted else {
            errorMessage = "The Apple Watch did not confirm the code. Try again."
            cancelSetup()
            return
        }
        guard LCWSecurity.secureEquals(confirmation.code, session.confirmationCode) else {
            errorMessage = "The code did not match. Check both screens and try again."
            return
        }
        session.responderInstallationID = confirmation.installationID
        activeSession = session
        if let device = confirmation.device { pendingWatchDevice = device }
        awaitingWatchConfirmation = false
        finishRegistration(session: session, watchInstallation: confirmation.installationID)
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
