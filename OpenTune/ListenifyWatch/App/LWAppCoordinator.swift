import Combine
import Foundation
import os

/// The watch app's one coordinator. It wires WatchConnectivity to the shared
/// pairing manager, playback, library and sync, owns the persisted document and
/// exposes the single API the screens read.
@MainActor
final class LWAppCoordinator: ObservableObject {
    static let shared = LWAppCoordinator()

    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "coordinator")

    // MARK: Published state

    @Published private(set) var appState: LWAppState = .launching
    @Published private(set) var pairingState: LCWPairingState = .notConfigured
    @Published private(set) var deviceInfo: LCWDeviceInfo?
    @Published private(set) var capabilities: LWDeviceCapabilities = .unknown
    @Published private(set) var isReachable = false
    @Published private(set) var lastError: String?
    @Published private(set) var pendingConfirmationCode: String?
    @Published private(set) var preferences = LCWSyncPreferences()
    @Published private(set) var lyrics: LCWLyricsSnapshot?
    @Published private(set) var receivedFiles: [LWReceivedFileTransfer] = []
    @Published private(set) var isPaired = false

    // MARK: Collaborators

    let connectivity: LWConnectivityManager
    let playback: LWPlaybackManager
    let library: LWLibraryStore
    let sync: LWSyncController
    let pairing: LWPairingManager
    let connection = LWConnectionStateStore()
    let router = LWMessageRouter()
    let artwork = LWArtworkCache.shared

    // MARK: Private state

    private let storage = LWStorage()
    private var document = LWWatchDocument()
    private var installationID = ""
    private var started = false
    private var outgoingRevision: Int64 = 0
    private var helloTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    /// Library parts that arrived, kept until the last part of the same
    /// revision is here.
    private var libraryParts: [Int: LCWLibraryChunk] = [:]
    private var libraryPartsRevision: Int64 = 0

    private init(
        connectivity: LWConnectivityManager = LWConnectivityManager(),
        playback: LWPlaybackManager = LWPlaybackManager(),
        library: LWLibraryStore = LWLibraryStore(),
        sync: LWSyncController = .shared,
        pairing: LWPairingManager = .shared
    ) {
        self.connectivity = connectivity
        self.playback = playback
        self.library = library
        self.sync = sync
        self.pairing = pairing
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true

        storage.prepare()
        connectivity.configure(incomingDirectory: storage.importsURL)
        installationID = LWInstallationIdentity.currentID()
        capabilities = LWCapabilitiesDetector.detect()
        deviceInfo = makeDeviceInfo()
        router.localInstallationID = installationID

        loadPersistedState()
        wireConnectivity()
        attachManagers()
        registerHandlers()
        observeManagers()
        artwork.onRequest = { [weak self] artworkID in
            Task { @MainActor in self?.requestArtwork(artworkID) }
        }
        playback.onCommand = { [weak self] command in
            Task { @MainActor in self?.send(command: command) }
        }
        playback.onRequestSnapshot = { [weak self] in
            Task { @MainActor in self?.requestPlaybackSnapshot() }
        }

        mirrorPairing()
        connectivity.activate()
        if isPaired {
            scheduleHello()
            requestPlaybackSnapshot()
        } else {
            appState = .needsSetup
        }
    }

    // MARK: Device

    func makeDeviceInfo() -> LCWDeviceInfo {
        let version = LWCapabilitiesDetector.appVersion()
        return LCWDeviceInfo(
            installationID: installationID.isEmpty ? LWInstallationIdentity.currentID() : installationID,
            deviceName: LWCapabilitiesDetector.deviceName(),
            modelIdentifier: capabilities.modelIdentifier,
            systemVersion: capabilities.systemVersion,
            appVersion: version.version,
            buildNumber: version.build,
            isCellular: capabilities.isCellular,
            pairedAt: pairing.state.isPaired ? Date() : nil,
            lastSeenAt: nil,
            lastSyncAt: document.lastSyncAt
        )
    }

    // MARK: Setup actions

    func acceptPairing() {
        pairing.acceptConfirmation()
        mirrorPairing()
        appState = .needsSetup
    }

    func rejectPairing() {
        pairing.rejectConfirmation()
        mirrorPairing()
        appState = .needsSetup
    }

    func refreshConnection() {
        isReachable = connectivity.isReachable
        connection.apply(.reachability(isReachable))
        playback.markCompanionUnavailable(!isReachable && isPaired)
        if isReachable {
            if isPaired, pairing.state == .disconnected {
                pairing.markReconnected()
                mirrorPairing()
            }
            scheduleHello()
            requestPlaybackSnapshot()
        }
    }

    func retrySetup() {
        lastError = nil
        pairing.beginSetup()
        mirrorPairing()
        appState = .needsSetup
        scheduleHello()
    }

    func completeSetup() {
        if isPaired {
            pairing.markSyncFinished()
        }
        mirrorPairing()
        appState = isPaired ? .ready : .needsSetup
    }

    /// Removes the Listenify relationship with this iPhone. Apple's own Apple
    /// Watch pairing is untouched.
    func resetPairing() {
        pairing.reset()
        playback.markCompanionUnavailable(true)
        mirrorPairing()
        appState = .needsSetup
    }

    func requestSync() {
        sync.requestSync()
        send(.syncRequest, body: LWSyncRequestMessage(reason: "manual", requestedAt: Date()))
        if isPaired, pairing.state == .paired {
            pairing.markSyncing()
            mirrorPairing()
        }
    }

    func requestPlaybackSnapshot() {
        guard isPaired else { return }
        send(.playbackRequest)
    }

    // MARK: Commands

    func send(command: LCWPlaybackCommand) {
        let body = LCWPlaybackCommandEnvelopeBody(
            command: command,
            basePlaybackRevision: playback.snapshot?.playbackRevision ?? 0
        )
        do {
            let envelope = try LCWEnvelope(
                type: .playbackCommand,
                originInstallationID: installationID,
                accountScope: accountScope,
                expiresAt: Date().addingTimeInterval(LCWProtocol.interactiveCommandLifetime),
                revision: nextRevision(),
                body: body
            )
            connectivity.sendSafely(envelope, mode: .interactive)
        } catch {
            lastError = "That command could not be sent."
            Self.logger.error("Playback command encoding failed")
        }
    }

    /// Envelope without a payload.
    private func send(_ type: LCWMessageType, mode: LWTransportMode = .interactive, lifetime: TimeInterval? = nil) {
        let revision = nextRevision()
        let envelope = LCWEnvelope(
            type: type,
            originInstallationID: installationID,
            accountScope: accountScope,
            expiresAt: lifetime.map { Date().addingTimeInterval($0) },
            revision: revision
        )
        connectivity.sendSafely(envelope, mode: mode)
    }

    private func send<T: Encodable>(_ type: LCWMessageType, body: T?, mode: LWTransportMode = .interactive, lifetime: TimeInterval? = nil) {
        do {
            let revision = nextRevision()
            let envelope: LCWEnvelope
            if let body {
                envelope = try LCWEnvelope(
                    type: type,
                    originInstallationID: installationID,
                    accountScope: accountScope,
                    expiresAt: lifetime.map { Date().addingTimeInterval($0) },
                    revision: revision,
                    body: body
                )
            } else {
                envelope = LCWEnvelope(
                    type: type,
                    originInstallationID: installationID,
                    accountScope: accountScope,
                    expiresAt: lifetime.map { Date().addingTimeInterval($0) },
                    revision: revision
                )
            }
            connectivity.sendSafely(envelope, mode: mode)
        } catch {
            Self.logger.error("Envelope for \(type.rawValue, privacy: .public) could not be built")
            lastError = "The message could not be built."
        }
    }

    private func nextRevision() -> Int64 {
        outgoingRevision += 1
        return outgoingRevision
    }

    private var accountScope: String? {
        UserDefaults.standard.string(forKey: LCWIdentity.accountScopeDefaultsKey)
    }

    // MARK: Wiring

    private func wireConnectivity() {
        connectivity.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.handleConnectivity(event)
            }
        }
        connectivity.onEnvelope = { [weak self] envelope in
            Task { @MainActor in
                self?.router.route(envelope)
            }
        }
    }

    private func attachManagers() {
        let sender: @Sendable (LCWEnvelope) async -> Void = { [weak self] envelope in
            await self?.sendEnvelope(envelope)
        }
        pairing.attach(sender: sender)
        sync.attach(sender: sender, storageAccountScope: accountScope)
        if let stored = document.preferences as LCWSyncPreferences? {
            sync.apply(preferences: stored)
        }
    }

    @MainActor
    private func sendEnvelope(_ envelope: LCWEnvelope) {
        let mode: LWTransportMode
        switch envelope.type {
        case .syncState:
            mode = .context
        case .pairingRequest, .pairingChallenge, .pairingResponse:
            // The typed code must reach the iPhone even when its app is in the
            // background, so it is queued instead of sent interactively.
            mode = .durable
        default:
            mode = .interactive
        }
        connectivity.sendSafely(envelope, mode: mode)
    }

    private func observeManagers() {
        pairing.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.mirrorPairing() }
            }
            .store(in: &cancellables)

        sync.$phase
            .sink { [weak self] phase in
                Task { @MainActor in self?.handleSyncPhase(phase) }
            }
            .store(in: &cancellables)
    }

    private func handleConnectivity(_ event: LWConnectivityEvent) {
        connection.apply(event)
        switch event {
        case .activation(let state, let isSystemPaired, let isCompanionInstalled, _):
            isReachable = connectivity.isReachable
            if state == .activated {
                if !isSystemPaired || !isCompanionInstalled {
                    lastError = isCompanionInstalled
                        ? "Pair an Apple Watch with this iPhone, then open Listenify on your iPhone."
                        : "Install Listenify on your iPhone to connect your Apple Watch."
                }
                scheduleHello()
            }
        case .activationFailed(let message):
            lastError = message
            appState = .recovery
        case .reachability(let reachable):
            isReachable = reachable
            playback.markCompanionUnavailable(!reachable && isPaired)
            if reachable {
                scheduleHello()
                if isPaired {
                    requestPlaybackSnapshot()
                    if pairing.state == .disconnected {
                        pairing.markReconnected()
                        mirrorPairing()
                    }
                }
            } else if isPaired, pairing.state == .paired || pairing.state == .pairedWithPendingSync {
                pairing.markDisconnected()
                mirrorPairing()
            }
        case .companionInstalled(let installed):
            if !installed {
                lastError = "Listenify is not installed on your iPhone."
            }
        case .receivedFile(let transfer):
            receivedFiles.append(transfer)
            if receivedFiles.count > 8 {
                receivedFiles.removeFirst(receivedFiles.count - 8)
            }
            if let entryID = transfer.entryID {
                let url = transfer.url
                Task { [weak self] in
                    do {
                        try await self?.sync.noteReceivedFile(entryID: entryID, temporaryURL: url)
                    } catch {
                        self?.lastError = "A music file could not be saved."
                    }
                }
            }
        case .acknowledged, .sendFailed:
            break
        }
    }

    private func registerHandlers() {
        router.register([.hello]) { [weak self] envelope in
            guard let self else { return }
            if let peer = try? envelope.decodePayload(LCWDeviceInfo.self) {
                self.router.knownInstallations.insert(peer.installationID)
            }
            self.send(.helloReply, body: self.makeDeviceInfo())
            Task { @MainActor in await self.pairing.handle(envelope) }
        }
        router.register([.helloReply, .capabilityReport]) { [weak self] envelope in
            guard let self else { return }
            if let info = try? envelope.decodePayload(LCWDeviceInfo.self), info.installationID != self.installationID {
                self.router.knownInstallations.insert(info.installationID)
            }
        }

        let pairingTypes: [LCWMessageType] = [
            .pairingRequest, .pairingChallenge, .pairingResponse, .pairingApproved, .pairingRejected,
            .pairingCancelled, .authorizationGrant, .authorizationStatus, .deviceRegistration,
            .deviceRevocation, .deviceRemoval,
        ]
        router.register(pairingTypes) { [weak self] envelope in
            guard let self else { return }
            if let peer = try? envelope.decodePayload(LCWPairingChallenge.self) {
                self.router.knownInstallations.insert(peer.responderInstallationID)
            }
            Task { @MainActor in
                await self.pairing.handle(envelope)
                self.mirrorPairing()
            }
        }

        router.register([.settingsUpdate]) { [weak self] envelope in
            self?.handleSettingsUpdate(envelope)
        }

        router.register([.playbackSnapshot]) { [weak self] envelope in
            guard let self, let snapshot = try? envelope.decodePayload(LCWPlaybackSnapshot.self) else { return }
            self.playback.apply(snapshot)
            self.isReachable = true
            if self.pairingState == .disconnected {
                self.pairing.markReconnected()
                self.mirrorPairing()
            }
            if self.isPaired, self.pairingState != .syncing, self.pairingState != .verifying {
                self.appState = .ready
            }
        }

        router.register([.playbackRequest]) { [weak self] _ in
            guard let self, let snapshot = self.playback.snapshot else { return }
            self.send(.playbackSnapshot, body: snapshot, mode: .context)
        }

        router.register([.queueSnapshot]) { [weak self] envelope in
            guard let self, let queue = try? envelope.decodePayload(LCWQueueSnapshot.self) else { return }
            self.playback.apply(queue)
        }

        router.register([.librarySnapshot]) { [weak self] envelope in
            self?.handleLibrarySnapshot(envelope)
        }

        router.register([.libraryChunk]) { [weak self] envelope in
            self?.handleLibraryChunk(envelope)
        }

        router.register([.lyricsSnapshot]) { [weak self] envelope in
            guard let self, let snapshot = try? envelope.decodePayload(LCWLyricsSnapshot.self) else { return }
            if snapshot.trackID == self.playback.currentTrack?.id {
                self.lyrics = snapshot
            }
        }

        router.register([.artworkResponse]) { [weak self] envelope in
            guard let self else { return }
            guard let transfer = try? envelope.decodePayload(LWArtworkTransfer.self) else {
                self.lastError = "Artwork could not be read."
                return
            }
            self.artwork.store(transfer)
        }

        router.register([.artworkRequest]) { [weak self] envelope in
            guard let self,
                  let request = try? envelope.decodePayload(LWArtworkTransfer.self),
                  let cached = self.artwork.data(for: request.artworkID) else { return }
            let transfer = LWArtworkTransfer(artworkID: request.artworkID, data: cached, pixelSize: 200)
            self.send(.artworkResponse, body: transfer, mode: .durable)
        }

        router.register([.transferManifest]) { [weak self] envelope in
            guard let self, let manifest = try? envelope.decodePayload(LCWSyncManifest.self) else { return }
            if self.pairing.state == .paired {
                self.pairing.markSyncing()
                self.mirrorPairing()
            }
            self.sync.apply(manifest: manifest)
        }

        router.register([.transferOffer]) { [weak self] envelope in
            guard let self, let offer = try? envelope.decodePayload(LWTransferOffer.self) else { return }
            self.sync.noteTransferOffer(offer)
        }

        router.register([.transferResult]) { [weak self] envelope in
            guard let self, let report = try? envelope.decodePayload(LWTransferResultReport.self) else { return }
            if !report.succeeded {
                self.sync.noteFailure(entryID: report.entryID, reason: report.reason ?? "The iPhone could not send this item.")
            }
        }

        router.register([.syncState, .transferAcknowledgement, .transferVerification]) { envelope in
            LWDiagnostics.shared.record(.inbound, type: envelope.type, bytes: envelope.payload.count)
        }

        router.register([.ping]) { [weak self] _ in
            self?.send(.pong)
        }

        router.register([.pong]) { _ in }
    }

    // MARK: Inbound content

    private func handleSettingsUpdate(_ envelope: LCWEnvelope) {
        guard let update = try? envelope.decodePayload(LWSettingsUpdateMessage.self) else { return }
        preferences = update.preferences
        document.preferences = update.preferences
        persist()
        sync.apply(preferences: update.preferences)
        if pairing.state == .paired || pairing.state == .pairedWithPendingSync {
            pairing.markSyncing()
            mirrorPairing()
        }
        appState = .needsSetup
        requestPlaybackSnapshot()
        sync.requestSync()
    }

    /// Collects the library parts. The library is applied only when the last
    /// part of the newest revision is in, so the watch never shows half a
    /// library.
    private func handleLibraryChunk(_ envelope: LCWEnvelope) {
        guard let part = try? envelope.decodePayload(LCWLibraryChunk.self),
              part.count > 0,
              part.index >= 0,
              part.index < part.count else { return }
        if libraryPartsRevision != part.revision {
            libraryPartsRevision = part.revision
            libraryParts.removeAll()
        }
        libraryParts[part.index] = part
        guard libraryParts.count == part.count else { return }
        let ordered = (0..<part.count).compactMap { libraryParts[$0] }
        guard ordered.count == part.count else { return }
        let snapshot = LCWLibrarySnapshot(
            revision: part.revision,
            generatedAt: ordered.first?.generatedAt ?? Date(),
            tracks: ordered.flatMap(\.tracks),
            playlists: ordered.flatMap(\.playlists)
        )
        libraryParts.removeAll()
        applyLibrary(snapshot)
    }

    private func handleLibrarySnapshot(_ envelope: LCWEnvelope) {
        guard let snapshot = try? envelope.decodePayload(LCWLibrarySnapshot.self) else { return }
        applyLibrary(snapshot)
    }

    private func applyLibrary(_ snapshot: LCWLibrarySnapshot) {
        library.apply(snapshot)
        sync.noteLibraryTitles(
            Dictionary(uniqueKeysWithValues: snapshot.tracks.map { ($0.id, $0.track.title) }),
            artists: Dictionary(uniqueKeysWithValues: snapshot.tracks.map { ($0.id, $0.track.artist) })
        )
        document.libraryTracks = snapshot.tracks
        document.libraryPlaylists = snapshot.playlists
        document.libraryUpdatedAt = snapshot.generatedAt
        persist()
        if isPaired, appState != .recovery {
            appState = .ready
        }
    }

    private func requestArtwork(_ artworkID: String) {
        let request = LWArtworkTransfer(artworkID: artworkID, data: Data(), pixelSize: 200)
        send(.artworkRequest, body: request, mode: .interactive)
    }

    // MARK: State

    private func mirrorPairing() {
        pairingState = pairing.state
        if let info = pairing.deviceInfo {
            deviceInfo = info
        }
        if let error = pairing.lastError {
            lastError = error
        }
        pendingConfirmationCode = pairing.pendingSession?.confirmationCode
        let paired = pairing.state.isPaired
        if isPaired != paired {
            isPaired = paired
            router.setPaired(paired, accountScope: accountScope, knownInstallations: router.knownInstallations)
            if paired {
                scheduleHello()
                // Ask for the library and music now; the iPhone answers with
                // everything it holds.
                requestSync()
            }
        }
        appState = resolvedAppState()
    }

    private func resolvedAppState() -> LWAppState {
        if !started { return .launching }
        switch pairingState {
        case .authorizationExpired, .recoverableFailure:
            return .recovery
        case .paired, .pairedWithPendingSync, .disconnected:
            return .ready
        default:
            return .needsSetup
        }
    }

    private func handleSyncPhase(_ phase: LWSyncPhase) {
        switch phase {
        case .finished:
            document.lastSyncAt = Date()
            persist()
            if isPaired {
                pairing.markSyncFinished()
                mirrorPairing()
            }
        case .failed:
            if isPaired {
                pairing.markSyncPending()
                mirrorPairing()
            }
            if let error = sync.lastError {
                lastError = error
            }
        default:
            break
        }
    }

    // MARK: Persistence

    private func loadPersistedState() {
        document = storage.loadDocument()
        preferences = document.preferences
        library.restore(
            tracks: document.libraryTracks,
            playlists: document.libraryPlaylists,
            updatedAt: document.libraryUpdatedAt
        )
        if let snapshot = document.lastSnapshot {
            playback.apply(snapshot)
        }
        if let queue = document.lastQueue {
            playback.apply(queue)
        }
        pairingState = pairing.state
        deviceInfo = pairing.deviceInfo ?? deviceInfo
        lastError = pairing.lastError
        pendingConfirmationCode = pairing.pendingSession?.confirmationCode
        isPaired = pairing.state.isPaired
        router.setPaired(isPaired, accountScope: accountScope, knownInstallations: router.knownInstallations)
    }

    private func persist() {
        document.preferences = preferences
        document.lastSnapshot = playback.snapshot
        document.lastQueue = playback.queue
        storage.saveDocument(document)
    }

    // MARK: Hello

    private func scheduleHello() {
        helloTask?.cancel()
        helloTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            await MainActor.run {
                guard self.connectivity.isReachable else { return }
                self.send(.hello, body: self.makeDeviceInfo())
                self.send(.capabilityReport, body: LWCapabilitiesDetector.report(), mode: .durable)
            }
        }
    }
}
