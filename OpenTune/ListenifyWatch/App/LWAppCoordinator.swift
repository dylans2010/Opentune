import Combine
import Foundation
import os
import WatchFaceKitCore

enum LWTransportMode {
    case interactive
    case durable
    case context
}

/// The watch app's one coordinator. It wires WatchSyncEngine to companion
/// playback, the library store, the legacy LCW playback channel and the
/// screens. All persisted synchronization state lives in `WSEWatchEngine`.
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
    @Published private(set) var preferences = LCWSyncPreferences()
    /// The Listenify watch face picked on the watch or synced from iPhone.
    @Published private(set) var watchFacePresetID = LWWatchFaceCatalog.defaultPresetID
    @Published private(set) var watchFaceLook: LWWatchFaceLook = LWWatchFaceCatalog.defaultLook
    @Published private(set) var lyrics: LCWLyricsSnapshot?
    @Published private(set) var isPaired = false
    /// True after the wearer picked "Start Listening" on the watch itself.
    @Published private(set) var onboardingCompleted = false
    /// A short message shown when a stand-alone action cannot run yet.
    @Published var playbackNotice: String?
    /// Screen a widget, complication or Control Center control asked to open.
    @Published private(set) var pendingWidgetDestination: LWWidgetDestination?

    private static let onboardingKey = "lcw.onboarding.completed"

    // MARK: Collaborators

    let engine: WSEWatchEngine
    let playback: LWPlaybackManager
    let library: LWLibraryStore
    let connection = LWConnectionStateStore()
    let router = LWMessageRouter()
    let artwork = LWArtworkCache.shared
    let session = WSEWatchSessionManager.shared

    // MARK: Private state

    private var installationID = ""
    private var started = false
    private var outgoingRevision: Int64 = 0
    private var cancellables: Set<AnyCancellable> = []
    private var legacyDeviceInfo: LCWDeviceInfo?
    /// songID → library track, rebuilt whenever the library snapshot applies.
    private var libraryTrackByID: [String: LCWLibraryTrack] = [:]
    /// itemID → completed audio download, rebuilt on library/audio changes.
    private var downloadsByItemID: [String: WSEWatchAudioDownload] = [:]
    /// Tracks sent by the iPhone for a transfer that are not in the synced library.
    private var transferredTracks: [String: LCWLibraryTrack] = [:]
    /// Server search results not yet in the synced library.
    private var serverTracks: [String: LCWLibraryTrack] = [:]
    /// Haptic transition tracking: pairing, sync completion, downloads.
    private var wasPaired = false
    private var wasSyncing = false
    private var lastWidgetSignature = ""
    private var knownAudioDownloadIDs = Set<String>()
    private var didSeedAudioHaptics = false
    private var songworkTask: Task<Void, Never>?
    /// Pending stream URL requests sent to the paired iPhone.
    private var streamRequests: [String: CheckedContinuation<WPEStreamResource?, Never>] = [:]

    private init(
        engine: WSEWatchEngine = WSEWatchEngine(),
        playback: LWPlaybackManager = LWPlaybackManager(),
        library: LWLibraryStore = LWLibraryStore()
    ) {
        self.engine = engine
        self.playback = playback
        self.library = library
    }

    // MARK: Derived helpers for the screens

    /// Server Stream is on by default; the watch searches and resolves audio
    /// directly from the server.
    var serverStreamEnabled: Bool { preferences.serverStreamEnabled }

    /// Screen shown by the selected watch face when the complication is set
    /// to "Follow Watch Face".
    var watchFaceDisplay: LWWidgetDisplay { LWWatchFaceCatalog.preset(id: watchFacePresetID).display }

    /// Picks a watch face from the gallery. Saves it for the widget, syncs it
    /// to the iPhone and refreshes the watch face complication at once.
    func setWatchFace(display: LWWidgetDisplay, look: LWWatchFaceLook) {
        let preset = LWWatchFaceCatalog.preset(display: display, look: look)
        watchFacePresetID = preset.id
        watchFaceLook = preset.look
        LWWidgetSharedStore.writeFace(presetID: preset.id, look: preset.look)
        engine.updateWatchFace(presetID: preset.id, lookRaw: preset.look.rawValue)
        updateWidgetIfNeeded()
    }

    /// Toggles Server Stream on the watch and persists it in sync state.
    func setServerStreamEnabled(_ enabled: Bool) {
        engine.updateServerStream(enabled)
        preferences = engine.state.preferences
        objectWillChange.send()
    }

    var phaseTitle: String { engine.phaseTitle }
    var phaseDetail: String { engine.phaseDetail }
    var progressFraction: Double? { engine.progressFraction }
    var syncStateTitle: String { engine.syncState.title }
    var syncStorageReport: LCWStorageReport { engine.storageReport() }
    var watchRevision: Int64 { engine.localRevision }
    var pendingMutationCount: Int { engine.pendingMutationCount }
    var importedSongCount: Int { engine.importedSongCount }
    var importedPlaylistCount: Int { engine.importedPlaylistCount }
    var accountScope: String? { engine.isPaired ? engine.accountScope : nil }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        onboardingCompleted = UserDefaults.standard.bool(forKey: Self.onboardingKey)
        installationID = WSEWatchIdentity.installationID()
        capabilities = LWCapabilitiesDetector.detect()
        router.localInstallationID = installationID
        loadLegacyDeviceInfo()
        applyStoredWatchFace()

        engine.onChange = { [weak self] in self?.syncPublishedState() }
        engine.onLibraryChanged = { [weak self] snapshot in
            self?.applyLibrary(snapshot)
            self?.applyReplicatedLibrary()
        }
        engine.onAudioChanged = { [weak self] in self?.refreshLibraryOfflineFlags() }
        engine.onPlaybackUnavailable = { [weak self] unavailable in self?.playback.markCompanionUnavailable(unavailable) }

        // Playback updates (including the local playhead tick) must not
        // invalidate the whole app. Only the widget snapshot follows them, and
        // only when the song or play state really changes.
        playback.objectWillChange
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in self.updateWidgetIfNeeded() }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .lwWidgetRequest)
            .sink { [weak self] _ in
                Task { @MainActor in self?.consumeWidgetRequests() }
            }
            .store(in: &cancellables)
        playback.$snapshot
            .removeDuplicates()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] snapshot in
                Task { @MainActor in self?.publishLocalPlayback(snapshot) }
            }
            .store(in: &cancellables)
        wireSession()
        registerLegacyHandlers()
        wirePlayback()
        mirrorPairing()

        session.configure(incomingDirectory: engine.store.incomingURL)
        session.activate()
        engine.start()
        // Create Watch Face side channel on the same single WCSession.
        WFKWatchIntegration.shared.start(app: self)
        applyLibrary(engine.librarySnapshot)
        library.cleanupDuplicatePlaylistArtwork()
        scheduleSongworkFetch()

        WSEWatchBackgroundCoordinator.shared.isEngineBusy = { [weak self] in
            (self?.engine.isBusy ?? false) || WLREWatchReceiver.shared.isBusy
        }
        // Automatic Download Library receiver: a client of the one WCSession
        // above. It reads the paired identity from `engine`.
        WLREWatchReceiver.shared.onLibraryChanged = { [weak self] in
            Task { @MainActor in self?.applyReplicatedLibrary() }
        }
        WLREWatchReceiver.shared.start(app: self)
        applyReplicatedLibrary()
        if isPaired {
            requestPlaybackSnapshot()
        }
        refreshConnection()
        consumeWidgetRequests()
    }

    // MARK: Device

    func makeDeviceInfo() -> LCWDeviceInfo {
        let version = LWCapabilitiesDetector.appVersion()
        return LCWDeviceInfo(
            installationID: installationID.isEmpty ? WSEWatchIdentity.installationID() : installationID,
            deviceName: LWCapabilitiesDetector.deviceName(),
            modelIdentifier: capabilities.modelIdentifier,
            systemVersion: capabilities.systemVersion,
            appVersion: version.version,
            buildNumber: version.build,
            isCellular: capabilities.isCellular,
            pairedAt: isPaired ? Date() : nil,
            lastSeenAt: nil,
            lastSyncAt: engine.state.lastSyncAt
        )
    }

    // MARK: Onboarding and pairing actions

    /// Stand-alone start: the watch app works at once without an iPhone.
    func startListeningStandalone() {
        onboardingCompleted = true
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        syncPublishedState()
    }

    /// Pairing is optional and can be reached later from Settings.
    func openPairingFromSettings() {
        onboardingCompleted = true
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        syncPublishedState()
    }

    func submitPairingCode(_ digits: String) {
        // Pairing means the wearer chose to connect an iPhone; leave the
        // onboarding choice behind so the sync screen can show.
        if !onboardingCompleted {
            onboardingCompleted = true
            UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        }
        engine.submitPairingCode(digits)
        syncPublishedState()
    }

    func cancelPairingVerification() {
        engine.cancelVerification()
    }

    func dismissSyncScreen() {
        engine.dismissSyncScreen()
    }

    func refreshConnection() {
        session.refreshStateForUI()
        let facts = session.facts
        isReachable = facts.activation == .activated && facts.isReachable
        connection.update(facts: facts)
        playback.markCompanionUnavailable(!isReachable && isPaired)
        if isReachable {
            engine.handleConnection(facts)
            if isPaired {
                requestPlaybackSnapshot()
            }
        } else {
            engine.handleConnection(facts)
        }
        refreshHealthIfNeeded()
    }

    func requestSync() {
        engine.requestSync()
        engine.sendHello()
        engine.sendStateReport()
        requestPlaybackSnapshot()
    }

    func requestRebuild() {
        engine.requestRebuild()
    }

    func requestPlaybackSnapshot() {
        guard isPaired else { return }
        sendLCW(LCWEnvelope(
            type: .playbackRequest,
            originInstallationID: installationID,
            accountScope: accountScope,
            revision: nextRevision()
        ), mode: .durable)
    }

    /// Removes the Listenify relationship with this iPhone. Apple's own Apple
    /// Watch pairing is untouched.
    func resetPairing() {
        engine.unpairFromWatch()
        playback.markCompanionUnavailable(true)
        mirrorPairing()
    }

    func toggleFavorite(songID: String) {
        if isPaired {
            engine.toggleFavorite(songID: songID)
        } else {
            _ = library.toggleFavoriteLocally(songID: songID)
            objectWillChange.send()
        }
    }

    // MARK: Playlist editing (works on the watch alone)

    @discardableResult
    func createPlaylist(name: String, songIDs: [String]) -> String {
        let id = "watch-" + UUID().uuidString.prefix(8).lowercased()
        if isPaired {
            engine.createPlaylist(id: id, name: name, songIDs: songIDs)
        } else {
            library.createLocalPlaylist(id: id, name: name, songIDs: songIDs)
            objectWillChange.send()
        }
        return id
    }

    func renamePlaylist(id: String, name: String) {
        if isPaired {
            engine.renamePlaylist(id: id, name: name)
        } else {
            library.renameLocalPlaylist(id: id, name: name)
            objectWillChange.send()
        }
    }

    func deletePlaylist(id: String) {
        if isPaired {
            engine.deletePlaylist(id: id)
        } else {
            library.deleteLocalPlaylist(id: id)
            objectWillChange.send()
        }
    }

    func addSong(songID: String, toPlaylist id: String) {
        if isPaired {
            engine.addSongToPlaylist(playlistID: id, songID: songID)
        } else {
            library.addLocalSong(songID: songID, toPlaylist: id)
            objectWillChange.send()
        }
    }

    func removeSong(songID: String, fromPlaylist id: String) {
        if isPaired {
            engine.removeSongFromPlaylist(playlistID: id, songID: songID)
        } else {
            library.removeLocalSong(songID: songID, fromPlaylist: id)
            objectWillChange.send()
        }
    }

    func isFavorite(songID: String) -> Bool {
        if isPaired {
            return engine.librarySnapshot?.favoriteSongIDs.contains(songID) == true
        }
        return library.isFavorite(songID: songID)
    }

    func handleAppForeground() {
        engine.handleAppForeground()
        refreshConnection()
        consumeWidgetRequests()
    }

    // MARK: Widgets and Watch-face controls

    /// Handles a complication or control deep link, running it immediately
    /// when the app is ready or queueing it for launch/foreground pickup.
    func handleDeepLink(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "listenify" || scheme == "opentune" else { return }
        let host = (url.host ?? "").lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let key = host == "watch" ? path : (path.isEmpty ? host : "\(host)/\(path)")
        // Create Watch Face deep links. When the feature flag is off the
        // watch-face routes are blocked; existing destinations keep working.
        if let faceDestination = WFKWatchDestination(deepLinkURL: url) {
            switch faceDestination {
            case .nowPlaying:
                LWWidgetSharedStore.enqueue(destination: .nowPlaying)
            case .library:
                LWWidgetSharedStore.enqueue(destination: .library)
            case .search:
                LWWidgetSharedStore.enqueue(destination: .search)
            case .downloads:
                LWWidgetSharedStore.enqueue(destination: .downloads)
            case .queue:
                LWWidgetSharedStore.enqueue(destination: .queue)
            case .dj:
                LWWidgetSharedStore.enqueue(destination: .dj)
            default:
                WFKWatchIntegration.shared.handleDeepLink(destination: faceDestination)
                return
            }
            consumeWidgetRequests()
            return
        }
        if let command = LWWidgetCommand(rawValue: key) {
            LWWidgetSharedStore.enqueue(command: command)
        } else if let destination = LWWidgetDestination(rawValue: key) {
            LWWidgetSharedStore.enqueue(destination: destination)
        } else {
            return
        }
        consumeWidgetRequests()
    }

    /// Applies requests left by the widget extension or a system control.
    func consumeWidgetRequests() {
        guard started else { return }
        if let destination = LWWidgetSharedStore.takePendingDestination() {
            pendingWidgetDestination = destination
            NotificationCenter.default.post(name: .lwOpenWatchDestination, object: nil)
        }
        if let command = LWWidgetSharedStore.takePendingCommand() {
            performWidgetCommand(command)
        }
    }

    /// Returns the pending screen once and clears it so it opens only once.
    func takePendingWidgetDestination() -> LWWidgetDestination? {
        defer { pendingWidgetDestination = nil }
        return pendingWidgetDestination
    }

    private func performWidgetCommand(_ command: LWWidgetCommand) {
        switch command {
        case .playPause:
            if playback.currentTrack == nil {
                playLibraryFromWidget(shuffle: false)
            } else {
                playback.toggle()
            }
        case .nextTrack:
            playback.next()
        case .previousTrack:
            playback.previous()
        case .toggleShuffle:
            playback.setShuffle(!playback.shuffleEnabled)
        case .playLibrary:
            playLibraryFromWidget(shuffle: false)
        case .shuffleLibrary:
            playLibraryFromWidget(shuffle: true)
        }
        updateWidgetIfNeeded()
    }

    private func playLibraryFromWidget(shuffle: Bool) {
        guard let first = library.tracks.first else {
            playbackNotice = "Your Listenify library is empty. Sync from your iPhone first."
            objectWillChange.send()
            return
        }
        if shuffle {
            playback.setShuffle(true)
            let chosen = library.tracks.randomElement()?.track ?? first.track
            playSong(songID: chosen.id)
        } else {
            playback.setShuffle(false)
            playSong(songID: first.track.id)
        }
    }

    // MARK: Commands

    /// True when the watch itself should resolve and play the audio. A paired
    /// iPhone in Companion (or Automatic) mode is authoritative: taps go to the
    /// iPhone instead of Server Stream. An unpaired watch may stream directly
    /// when Server Stream is on, and Independent Playback always plays here.
    private var streamsOnWatch: Bool {
        if playback.playbackMode == .independent { return true }
        return !isPaired && serverStreamEnabled
    }

    /// Plays a song. Downloaded audio plays on the watch itself; anything else
    /// goes to the paired iPhone in Companion mode, or streams on the watch
    /// when it is independent. `queueIDs` is the ordered context (playlist/
    /// album/library order); nil means the whole library in library order.
    func playSong(songID: String, queueIDs: [String]? = nil) {
        let ids = queueIDs ?? library.tracks.map { $0.track.id }
        // A verified Watch file always plays here first.
        if playback.hasLocalTrack(songID), playback.playLocal(songID: songID, queueIDs: ids) {
            playbackNotice = nil
            return
        }
        // Stream from the paired iPhone to this Watch. The iPhone serves
        // downloaded files over the local network without internet.
        if playback.playbackMode == .companion, isPaired {
            // Play first: stream from the paired iPhone as soon as the song is
            // in the watch library, even while the rest synced in the background.
            if playback.playStream(songID: songID, queueIDs: ids) {
                playbackNotice = nil
                objectWillChange.send()
                return
            }
            playRemotelyOrExplain(.playSong(id: songID))
            return
        }
        if playback.playLocal(songID: songID, queueIDs: ids) {
            playbackNotice = nil
            return
        }
        if streamsOnWatch {
            if playback.playStream(songID: songID, queueIDs: ids) {
                playbackNotice = nil
                objectWillChange.send()
                return
            }
            playbackNotice = "Could not stream this song. Check your connection."
            objectWillChange.send()
            return
        }
        playRemotelyOrExplain(.playSong(id: songID))
    }

    /// Never redirect playback silently: when the watch cannot play the song
    /// itself and no iPhone is paired, say so. Independent Playback never
    /// sends playback commands to the iPhone.
    private func playRemotelyOrExplain(_ command: LCWPlaybackCommand) {
        playbackNotice = nil
        if playback.playbackMode == .independent {
            playbackNotice = "Playback is set to Independent on this Apple Watch. Download this music to play it here."
            objectWillChange.send()
            return
        }
        if isPaired {
            send(command: command)
            return
        }
        playbackNotice = "This song is not downloaded to Apple Watch. Pair your iPhone to stream it, or download it to the watch."
        objectWillChange.send()
    }

    /// Plays the first downloaded song in `songIDs` locally; returns false when
    /// nothing in the collection is on the watch so callers can fall back to a
    /// companion command.
    @discardableResult
    func playLocalQueue(songIDs: [String]) -> Bool {
        // Pre-filter to locally available items so resolution stays O(n), not
        // O(n²). Both legacy downloads and WLRE verified assets count.
        let playable = songIDs.filter { downloadsByItemID[$0] != nil || WLREWatchReceiver.shared.hasVerifiedLocalAsset(forTrack: $0) }
        guard let first = playable.first else { return false }
        return playback.playLocal(songID: first, queueIDs: playable)
    }

    func playPlaylist(id: String, songIDs: [String]) {
        if let first = songIDs.first,
           playback.hasLocalTrack(first),
           playLocalQueue(songIDs: songIDs) {
            playbackNotice = nil
            return
        }
        if playback.playbackMode == .companion, isPaired {
            if let first = songIDs.first,
               playback.playStream(songID: first, queueIDs: songIDs) {
                playbackNotice = nil
                objectWillChange.send()
                return
            }
            playRemotelyOrExplain(.playPlaylist(id: id))
            return
        }
        if playLocalQueue(songIDs: songIDs) {
            playbackNotice = nil
            return
        }
        if streamsOnWatch {
            if let first = songIDs.first,
               playback.playStream(songID: first, queueIDs: songIDs) {
                playbackNotice = nil
                return
            }
            playbackNotice = "Could not stream this playlist. Check your connection."
            objectWillChange.send()
            return
        }
        playRemotelyOrExplain(.playPlaylist(id: id))
    }

    func playCollection(songIDs: [String]) {
        if let first = songIDs.first,
           playback.hasLocalTrack(first),
           playLocalQueue(songIDs: songIDs) {
            playbackNotice = nil
            return
        }
        if playback.playbackMode == .companion, isPaired {
            if let first = songIDs.first {
                if playback.playStream(songID: first, queueIDs: songIDs) {
                    playbackNotice = nil
                    objectWillChange.send()
                    return
                }
                playRemotelyOrExplain(.playSong(id: first))
            }
            return
        }
        if playLocalQueue(songIDs: songIDs) {
            playbackNotice = nil
            return
        }
        if streamsOnWatch {
            if let first = songIDs.first,
               playback.playStream(songID: first, queueIDs: songIDs) {
                playbackNotice = nil
                return
            }
            playbackNotice = "Could not stream these songs. Check your connection."
            objectWillChange.send()
            return
        }
        if let first = songIDs.first {
            playRemotelyOrExplain(.playSong(id: first))
        }
    }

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
            // Commands still travel only within their 20 s lifetime: the
            // iPhone refuses stale queued commands.
            if case .setLiked(let liked) = command, let trackID = playback.currentTrack?.id {
                engine.setFavorite(songID: trackID, liked: liked)
            }
            sendLCW(envelope, mode: .interactive)
        } catch {
            lastError = "That command could not be sent."
            Self.logger.error("Playback command encoding failed")
        }
    }

    private func nextRevision() -> Int64 {
        outgoingRevision += 1
        return outgoingRevision
    }

    private func sendLCW(_ envelope: LCWEnvelope, mode: LWTransportMode = .interactive) {
        guard let dictionary = try? LCWCodec.dictionary(for: envelope) else {
            lastError = "The message could not be built."
            return
        }
        LWDiagnostics.shared.record(.outbound, type: envelope.type, bytes: envelope.payload.count)
        switch mode {
        case .interactive:
            if !session.sendRawInteractive(dictionary) {
                _ = session.sendRawUserInfo(dictionary)
            }
        case .durable:
            _ = session.sendRawUserInfo(dictionary)
        case .context:
            Task { [weak self] in
                guard let self else { return }
                _ = self.session.sendContext(envelope)
            }
        }
    }

    // MARK: Wiring

    private func wireSession() {
        session.onWSEEnvelope = { [weak self] envelope in
            Task { @MainActor in
                self?.engine.handleWSE(envelope)
            }
        }
        session.onLCWEnvelope = { [weak self] envelope in
            Task { @MainActor in
                self?.router.route(envelope)
            }
        }
        session.onFile = { [weak self] record in
            Task { @MainActor in
                self?.engine.handleIncomingFile(record)
            }
        }
        session.onInlineSnapshot = { [weak self] manifest, compressedData in
            Task { @MainActor in
                self?.engine.handleInlineSnapshot(manifest: manifest, compressedData: compressedData)
            }
        }
        session.onMalformedInlineSnapshot = { [weak self] in
            Task { @MainActor in
                self?.engine.reportMalformedInlineSnapshot()
            }
        }
        session.onConnectionChange = { [weak self] facts in
            Task { @MainActor in
                self?.handleConnectionFacts(facts)
            }
        }
    }

    private func handleConnectionFacts(_ facts: WSEWatchConnectionFacts) {
        let reachable = facts.activation == .activated && facts.isReachable
        isReachable = reachable
        connection.update(facts: facts)
        playback.markCompanionUnavailable(!reachable && isPaired)
        engine.handleConnection(facts)
        WLREWatchReceiver.shared.connectionChanged()
        if reachable, isPaired {
            requestPlaybackSnapshot()
        }
        if reachable {
            WFKWatchConnectivityAdapter.shared.drainIfPossible()
            Task { @MainActor in
                await WFKWatchIntegration.shared.publishSnapshotFromLocalStateIfNeeded()
            }
        }
        objectWillChange.send()
    }

    private func wirePlayback() {
        artwork.onRequest = { [weak self] artworkID, pixelSize in
            Task { @MainActor in self?.requestArtwork(artworkID, pixelSize: pixelSize) }
        }
        playback.onCommand = { [weak self] command in
            Task { @MainActor in self?.send(command: command) }
        }
        playback.onRequestSnapshot = { [weak self] in
            Task { @MainActor in self?.requestPlaybackSnapshot() }
        }
        playback.localResolver = { [weak self] songID in
            guard let self else { return nil }
            // 1. WLRE verified offline asset (independent, permanent storage).
            if let url = WLREWatchReceiver.shared.verifiedLocalFileURL(forTrack: songID) {
                if let track = self.libraryTrackByID[songID]?.track
                    ?? self.transferredTracks[songID]?.track
                    ?? WLREWatchReceiver.shared.trackSnapshot(forTrack: songID) {
                    return WPEQueueItem(songID: songID, fileURL: url, track: track)
                }
            }
            // 2. Legacy WSE download kept for backward compatibility.
            guard let download = self.downloadsByItemID[songID],
                  let track = self.libraryTrackByID[songID] ?? self.transferredTracks[songID] else { return nil }
            let url = self.engine.store.audioFileURL(fileName: download.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return WPEQueueItem(songID: songID, fileURL: url, track: track.track)
        }
        playback.streamQueueResolver = { [weak self] songID in
            guard let self else { return nil }
            let track = self.libraryTrackByID[songID] ?? self.transferredTracks[songID] ?? self.serverTracks[songID]
            // A verified local file always wins over streaming.
            if let url = WLREWatchReceiver.shared.verifiedLocalFileURL(forTrack: songID),
               let snapshot = track?.track ?? WLREWatchReceiver.shared.trackSnapshot(forTrack: songID) {
                return WPEQueueItem(songID: songID, fileURL: url, track: snapshot)
            }
            if let download = self.downloadsByItemID[songID] {
                let legacyURL = self.engine.store.audioFileURL(fileName: download.fileName)
                if FileManager.default.fileExists(atPath: legacyURL.path), let track {
                    return WPEQueueItem(songID: songID, fileURL: legacyURL, track: track.track)
                }
            }
            guard let track else { return nil }
            return WPEQueueItem(songID: songID, track: track.track, streamURL: nil)
        }
        playback.engine.streamResolver = { [weak self] songID in
            await self?.requestStreamResource(songID: songID)
        }
        playback.engine.onStreamFailed = { [weak self] _ in
            guard let self else { return }
            self.playbackNotice = "Could not stream this song. Check your connection."
            self.objectWillChange.send()
        }
        playback.localIsFavorite = { [weak self] songID in
            self?.isFavorite(songID: songID) ?? false
        }
        playback.onLocalFavoriteToggle = { [weak self] songID, liked in
            self?.engine.setFavorite(songID: songID, liked: liked)
        }
        playback.onLocalTrackStarted = { [weak self] songID in
            guard let self else { return }
            // Protect the playing asset from pruning, removal or replacement.
            WLREWatchReceiver.shared.updatePlaybackLease(trackID: songID)
            if self.isPaired {
                self.engine.recordPlay(songID: songID)
            } else {
                self.library.recordLocalPlay(songID: songID)
                self.objectWillChange.send()
            }
        }
    }

    /// Rebuilds the songID/download lookup tables used by local playback.
    private func refreshLocalPlaybackIndex() {
        let downloads = engine.audioDownloads()
        let downloadIDs = Set(downloads.map(\.itemID))
        if didSeedAudioHaptics {
            if !downloadIDs.subtracting(knownAudioDownloadIDs).isEmpty, isPaired {
                LWHaptics.success()
            }
        } else {
            didSeedAudioHaptics = true
        }
        knownAudioDownloadIDs.formUnion(downloadIDs)
        libraryTrackByID = Dictionary(
            library.tracks.map { ($0.track.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        downloadsByItemID = Dictionary(
            downloads.map { ($0.itemID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Projects the watch's independently committed replication library into
    /// the local library store so tracks that exist only in the replication
    /// manifest stay browsable and playable without the iPhone.
    private func applyReplicatedLibrary() {
        guard WLREWatchReceiver.shared.isConfigured else { return }
        let replicated = WLREWatchReceiver.shared.replicatedLibrary()
        guard !replicated.tracks.isEmpty || !replicated.playlists.isEmpty else { return }
        library.applyReplicatedLibrary(
            tracks: replicated.tracks,
            playlists: replicated.playlists,
            playlistSongOrder: replicated.playlistSongOrder
        )
        libraryTrackByID = Dictionary(library.tracks.map { ($0.track.id, $0) }, uniquingKeysWith: { first, _ in first })
        objectWillChange.send()
    }

    // MARK: Streaming (stream URL from the paired iPhone)

    /// Searches the music server for songs the watch can play itself.
    func searchServer(term: String) async -> [LCWLibraryTrack] {
        guard serverStreamEnabled else { return [] }
        let tracks = await LWServerStreamClient.shared.search(query: term)
        guard !Task.isCancelled else { return [] }
        for track in tracks { serverTracks[track.id] = track }
        return tracks
    }

    /// Resolves a playable stream URL for `songID`. The paired iPhone is the
    /// first choice: it serves downloaded files over the local network. The
    /// Watch tries its own server in parallel when the first LAN candidate
    /// stalls, so a failed reply never adds seconds of silence.
    func requestStreamResource(songID: String) async -> WPEStreamResource? {
        if isPaired {
            let requestID = UUID().uuidString
            let body = LCWStreamRequest(requestID: requestID, songID: songID)
            if let envelope = try? LCWEnvelope(
                type: .streamRequest,
                originInstallationID: installationID,
                destinationInstallationID: engine.peerDeviceID,
                accountScope: accountScope,
                expiresAt: Date().addingTimeInterval(15),
                revision: 0,
                body: body
            ) {
                NSLog("WSE_DEBUG streamRequestSend song=%@ reachable=%d", songID, isReachable ? 1 : 0)
                let resource = await withTaskGroup(of: WPEStreamResource?.self, returning: WPEStreamResource?.self) { group in
                    group.addTask { [weak self] in
                        await self?.awaitStreamResponse(requestID: requestID, songID: songID, envelope: envelope)
                    }
                    if serverStreamEnabled {
                        group.addTask {
                            // Give the iPhone a short head start, then race the
                            // server fallback instead of waiting for a full
                            // WatchConnectivity round trip timeout.
                            try? await Task.sleep(for: .milliseconds(220))
                            guard !Task.isCancelled else { return nil }
                            return await LWServerStreamClient.shared.streamResource(songID: songID)
                        }
                    }
                    let first = await group.next() ?? nil
                    group.cancelAll()
                    return first
                }
                NSLog("WSE_DEBUG streamRequestResult song=%@ ok=%d", songID, resource == nil ? 0 : 1)
                if let resource { return resource }
            }
        }
        guard serverStreamEnabled else { return nil }
        return await LWServerStreamClient.shared.streamResource(songID: songID)
    }

    private func awaitStreamResponse(requestID: String, songID: String, envelope: LCWEnvelope) async -> WPEStreamResource? {
        await withCheckedContinuation { (continuation: CheckedContinuation<WPEStreamResource?, Never>) in
            streamRequests[requestID] = continuation
            let sent = sendStreamRequest(envelope)
            if !sent {
                streamRequests.removeValue(forKey: requestID)
                continuation.resume(returning: nil)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, let pending = self.streamRequests.removeValue(forKey: requestID) else { return }
                NSLog("WSE_DEBUG streamRequestTimeout song=%@", songID)
                pending.resume(returning: nil)
            }
        }
    }

    private func sendStreamRequest(_ envelope: LCWEnvelope) -> Bool {
        guard let dictionary = try? LCWCodec.dictionary(for: envelope) else { return false }
        LWDiagnostics.shared.record(.outbound, type: envelope.type, bytes: envelope.payload.count)
        return session.sendRawInteractive(dictionary)
    }

    /// Plays a song sent from the iPhone on the watch, using downloaded audio
    /// first and streaming through the paired iPhone otherwise.
    func playTransferredTrack(_ track: LCWTrackSnapshot, position: Double) {
        transferredTracks[track.id] = LCWLibraryTrack(track: track)
        let ids = [track.id]
        let started = playback.playLocal(songID: track.id, queueIDs: ids)
            || playback.playStream(songID: track.id, queueIDs: ids)
        if started {
            playbackNotice = nil
            if position > 1 {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(0.6))
                    guard let self, self.playback.currentTrack?.id == track.id else { return }
                    self.playback.seek(to: position)
                }
            }
        } else {
            playbackNotice = "Could not play this song on Apple Watch."
        }
        objectWillChange.send()
    }

    /// Sends the watch's own playback state to the iPhone so the iPhone can
    /// show the transfer option while the watch is playing.
    private func publishLocalPlayback(_ snapshot: LCWPlaybackSnapshot?) {
        guard isPaired else { return }
        let outgoing: LCWPlaybackSnapshot
        if let snapshot, snapshot.playbackMode == .independent {
            outgoing = snapshot
        } else {
            outgoing = LCWPlaybackSnapshot(
                track: nil,
                isPlaying: false,
                sourceDeviceName: "This Apple Watch",
                sourceDeviceKind: "Apple Watch",
                playbackMode: .independent
            )
        }
        guard let envelope = try? LCWEnvelope(
            type: .playbackSnapshot,
            originInstallationID: installationID,
            destinationInstallationID: engine.peerDeviceID,
            accountScope: accountScope,
            revision: nextRevision(),
            body: outgoing
        ) else { return }
        sendLCW(envelope, mode: isReachable ? .interactive : .durable)
    }

    private func handleStreamResponse(_ response: LCWStreamResponse) {
        guard let continuation = streamRequests.removeValue(forKey: response.requestID) else { return }
        if let raw = response.url, let url = URL(string: raw) {
            continuation.resume(returning: WPEStreamResource(url: url, headers: response.headers))
        } else {
            continuation.resume(returning: nil)
        }
    }

    private func requestArtwork(_ artworkID: String, pixelSize: Int = 200) {
        let request = LWArtworkTransfer(artworkID: artworkID, data: Data(), pixelSize: pixelSize)
        guard let envelope = try? LCWEnvelope(
            type: .artworkRequest,
            originInstallationID: installationID,
            accountScope: accountScope,
            revision: nextRevision(),
            body: request
        ) else { return }
        sendLCW(envelope, mode: .interactive)
    }

    // MARK: Legacy LCW channel (playback, authorization, artwork)

    /// Body shape the iPhone sends in the legacy LCW authorization grant.
    private struct LegacyAuthorizationGrantBody: Codable, Sendable {
        var id: String
        var watchInstallationID: String
        var accountScope: String
        var scopes: [String]
        var issuedAt: Date
        var expiresAt: Date
    }

    private func registerLegacyHandlers() {
        router.register([.playbackSnapshot]) { [weak self] envelope in
            guard let self, let snapshot = try? envelope.decodePayload(LCWPlaybackSnapshot.self) else { return }
            self.playback.apply(snapshot)
            self.isReachable = true
            self.objectWillChange.send()
        }
        router.register([.playbackRequest]) { [weak self] _ in
            guard let self, let snapshot = self.playback.snapshot,
                  let envelope = try? LCWEnvelope(
                      type: .playbackSnapshot,
                      originInstallationID: self.installationID,
                      accountScope: self.accountScope,
                      body: snapshot
                  ) else { return }
            self.sendLCW(envelope, mode: .context)
        }
        router.register([.queueSnapshot]) { [weak self] envelope in
            guard let self, let queue = try? envelope.decodePayload(LCWQueueSnapshot.self) else { return }
            self.playback.apply(queue)
        }
        router.register([.lyricsSnapshot]) { [weak self] envelope in
            guard let self, let snapshot = try? envelope.decodePayload(LCWLyricsSnapshot.self) else { return }
            if snapshot.trackID == self.playback.currentTrack?.id {
                self.lyrics = snapshot
                self.objectWillChange.send()
            }
        }
        router.register([.streamResponse]) { [weak self] envelope in
            guard let self, let response = try? envelope.decodePayload(LCWStreamResponse.self) else { return }
            self.handleStreamResponse(response)
        }
        router.register([.playbackTransfer]) { [weak self] envelope in
            guard let self, let transfer = try? envelope.decodePayload(LCWPlaybackTransfer.self) else { return }
            switch transfer.direction {
            case .toWatch:
                self.playTransferredTrack(transfer.track, position: transfer.position)
            case .toPhone:
                self.playback.stopLocal()
                self.objectWillChange.send()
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
                  let cached = self.artwork.data(for: request.artworkID, pixelSize: request.pixelSize) else { return }
            let transfer = LWArtworkTransfer(artworkID: request.artworkID, data: cached, pixelSize: request.pixelSize)
            guard let reply = try? LCWEnvelope(
                type: .artworkResponse,
                originInstallationID: self.installationID,
                accountScope: self.accountScope,
                body: transfer
            ) else { return }
            self.sendLCW(reply, mode: .durable)
        }
        router.register([.authorizationGrant]) { envelope in
            if let body = try? envelope.decodePayload(LegacyAuthorizationGrantBody.self) {
                let grant = LCWAuthorizationGrant(
                    watchInstallationID: body.watchInstallationID,
                    accountScope: body.accountScope,
                    grantID: body.id,
                    issuedAt: body.issuedAt,
                    expiresAt: body.expiresAt,
                    scopes: body.scopes
                )
                LWAuthorizationManager.shared.accept(grant)
            }
        }
        router.register([.deviceRemoval, .deviceRevocation]) { [weak self] _ in
            self?.engine.handleRemoteRemoval()
        }
        router.register([.ping]) { [weak self] envelope in
            guard let self else { return }
            let reply = LCWEnvelope(
                type: .pong,
                originInstallationID: self.installationID,
                destinationInstallationID: envelope.originInstallationID,
                correlationID: envelope.messageID
            )
            self.sendLCW(reply, mode: .durable)
        }
        router.register([.pong, .authorizationStatus, .hello, .helloReply, .capabilityReport, .settingsUpdate]) { _ in }
    }

    // MARK: Library bridge

    private func applyLibrary(_ snapshot: WSESongLibrarySnapshot?) {
        // Local playback needs the track/audio lookup tables in every mode,
        // including a watch that has no paired iPhone.
        refreshLocalPlaybackIndex()
        guard let snapshot else {
            // No paired snapshot: keep the local watch library untouched.
            objectWillChange.send()
            return
        }
        let offlineIDs = Set(engine.audioDownloads().map(\.itemID))
        let favorites = Set(snapshot.favoriteSongIDs)
        var membership: [String: [String]] = [:]
        for playlist in snapshot.playlists {
            for songID in playlist.songIDs where !(membership[songID]?.contains(playlist.id) ?? false) {
                membership[songID, default: []].append(playlist.id)
            }
        }
        let tracks: [LCWLibraryTrack] = snapshot.songs.map { song in
            let track = LCWTrackSnapshot(
                id: song.id,
                title: song.title,
                artist: song.artist,
                album: song.album,
                duration: Double(song.durationMs) / 1000,
                artworkID: song.artworkID,
                providerID: song.providerID,
                isExplicit: song.isExplicit,
                isLocal: song.isLocal,
                isAvailableOffline: song.isAvailableOffline || offlineIDs.contains(song.id)
            )
            return LCWLibraryTrack(
                track: track,
                playlists: membership[song.id] ?? [],
                favorite: favorites.contains(song.id),
                addedAt: song.addedAt,
                playCount: song.playCount,
                lastPlayedAt: song.lastPlayedAt
            )
        }
        // Same order as the iPhone Library: pinned first, then most recently
        // updated.
        let orderedPlaylists = snapshot.playlists.sorted { lhs, rhs in
            let leftPinned = lhs.isPinned == true
            let rightPinned = rhs.isPinned == true
            if leftPinned != rightPinned { return leftPinned && !rightPinned }
            let leftUpdated = lhs.updatedAt ?? .distantPast
            let rightUpdated = rhs.updatedAt ?? .distantPast
            if leftUpdated != rightUpdated { return leftUpdated > rightUpdated }
            return lhs.id < rhs.id
        }
        let playlists: [LCWPlaylistSummary] = orderedPlaylists.map { playlist in
            LCWPlaylistSummary(
                id: playlist.id,
                name: playlist.name,
                trackCount: playlist.songIDs.count,
                artworkID: playlist.artworkPath,
                updatedAt: playlist.updatedAt
            )
        }
        let librarySnapshot = LCWLibrarySnapshot(
            revision: snapshot.revision,
            generatedAt: snapshot.generatedAt,
            tracks: tracks,
            playlists: playlists
        )
        var playlistOrder: [String: [String]] = [:]
        for playlist in snapshot.playlists {
            playlistOrder[playlist.id] = playlist.songIDs
        }
        library.apply(librarySnapshot, playlistSongOrder: playlistOrder)
        if engine.isPagedSyncIncomplete {
            // Play first, sync later: keep per-page UI work small while the
            // rest of a large library arrives in the background, but refresh
            // the playback lookup so the songs already here play at once.
            refreshLocalPlaybackIndex()
            objectWillChange.send()
            return
        }
        library.cleanupDuplicatePlaylistArtwork()
        refreshLocalPlaybackIndex()
        prefetchArtwork(for: snapshot)
        objectWillChange.send()
        scheduleSongworkFetch()
    }

    // MARK: Songwork artwork recovery

    /// Resolves missing artwork for non-local library songs on app start and
    /// caches it in the shared Songwork element store. Local imports are skipped.
    func songworkFetchElement() async {
        let missing = library.tracks.filter { track in
            !track.track.isLocal && (track.track.artworkID ?? "").isEmpty
        }
        guard !missing.isEmpty else { return }
        let descriptors = missing.map { item in
            LSSongworkTrack(
                id: item.id,
                title: item.track.title,
                artist: item.track.artist,
                album: item.track.album,
                durationSeconds: item.track.duration,
                isLocal: item.track.isLocal,
                hasArtwork: !(item.track.artworkID ?? "").isEmpty
            )
        }
        let resolved = await LSSongworkElement.shared.songworkFetchElement(for: descriptors)
        guard !resolved.isEmpty, !Task.isCancelled else { return }
        let changed = library.applySongworkArtwork(resolved)
        guard changed > 0 else { return }
        refreshLocalPlaybackIndex()
        LWWidgetBridge.update(app: self)
        objectWillChange.send()
    }

    private func scheduleSongworkFetch() {
        let hasMissing = library.tracks.contains { track in
            !track.track.isLocal && (track.track.artworkID ?? "").isEmpty
        }
        guard hasMissing else { return }
        songworkTask?.cancel()
        songworkTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            await self.songworkFetchElement()
        }
    }

    /// Asks the iPhone for small artwork thumbnails so colour cards render.
    /// The first song of every playlist and the first library rows go first;
    /// everything else is fetched as its view appears.
    private func prefetchArtwork(for snapshot: WSESongLibrarySnapshot) {
        guard isPaired, engine.state.preferences.automatic.syncArtwork else { return }
        var ordered: [String] = []
        var seen = Set<String>()
        func add(_ id: String?) {
            guard let id, !id.isEmpty, seen.insert(id).inserted else { return }
            ordered.append(id)
        }
        for playlist in snapshot.playlists {
            if let first = playlist.songIDs.first,
               let song = snapshot.songs.first(where: { $0.id == first }) {
                add(song.artworkID)
            }
        }
        for song in snapshot.songs.prefix(40) {
            add(song.artworkID)
        }
        guard !ordered.isEmpty else { return }
        Task { @MainActor [weak self] in
            for id in ordered {
                guard let self, !self.artwork.has(artworkID: id) else { continue }
                self.artwork.request(id)
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    private func refreshLibraryOfflineFlags() {
        refreshLocalPlaybackIndex()
        if let snapshot = engine.librarySnapshot {
            applyLibrary(snapshot)
        }
        // Legacy snapshot application drops manifest-only tracks; merge the
        // replication projection again so both sources stay visible.
        applyReplicatedLibrary()
    }

    // MARK: State mirroring

    private func mirrorPairing() {
        let paired = engine.isPaired
        if paired, !wasPaired {
            reconcileLocalChoicesToEngine()
        }
        isPaired = paired
        let syncing = engine.shouldShowSyncScreen
        if paired, !wasPaired || wasSyncing && !syncing {
            LWHaptics.success()
        }
        wasPaired = paired
        wasSyncing = syncing
        pairingState = resolvedPairingState()
        preferences = engine.state.preferences
        playback.playbackMode = preferences.playbackMode
        lastError = engine.state.lastError ?? engine.state.pairingError
        deviceInfo = resolvedDeviceInfo()
        capabilities = LWCapabilitiesDetector.detect()
        syncPublishedState()
    }

    private func resolvedPairingState() -> LCWPairingState {
        if engine.isPaired {
            if engine.syncState == .failed { return .recoverableFailure }
            if engine.shouldShowSyncScreen { return .syncing }
            return .paired
        }
        if engine.syncState == .verifyingPairing { return .handshakeStarted }
        if engine.state.pairingError != nil && engine.state.migratedFromLegacy { return .recoverableFailure }
        return .notConfigured
    }

    private func resolvedDeviceInfo() -> LCWDeviceInfo? {
        if let peer = engine.state.peerDevice {
            return LCWDeviceInfo(
                installationID: peer.installationID,
                deviceName: peer.deviceName.isEmpty ? "iPhone" : peer.deviceName,
                modelIdentifier: peer.modelIdentifier,
                systemVersion: peer.systemVersion,
                appVersion: peer.appVersion,
                buildNumber: peer.buildNumber,
                isCellular: false,
                pairedAt: engine.state.credential?.pairedAt,
                lastSeenAt: nil,
                lastSyncAt: engine.state.lastSyncAt
            )
        }
        return legacyDeviceInfo
    }

    private func syncPublishedState() {
        let paired = engine.isPaired
        isPaired = paired
        pairingState = resolvedPairingState()
        preferences = engine.state.preferences
        playback.playbackMode = preferences.playbackMode
        applySyncedWatchFaceIfNeeded()
        lastError = engine.state.lastError ?? engine.state.pairingError
        deviceInfo = resolvedDeviceInfo()
        let facts = session.facts
        let reachable = facts.activation == .activated && facts.isReachable
        if isReachable != reachable { isReachable = reachable }
        connection.update(facts: facts)
        router.setPaired(
            paired,
            accountScope: paired ? engine.accountScope : nil,
            knownInstallations: paired ? engine.knownDeviceIDs : []
        )
        // The receiver is started before pairing exists. Once pairing completes,
        // configure its store immediately so incoming replicated assets are
        // accepted instead of dropped until the next connection event.
        if paired, !WLREWatchReceiver.shared.isConfigured {
            WLREWatchReceiver.shared.refreshIdentity()
        }
        let next = resolvedAppState()
        if appState != next { appState = next }
        updateWidgetIfNeeded()
        objectWillChange.send()
    }

    /// Sends favourites and plays made on the watch without a pairing. Local
    /// library data is never erased by pairing.
    private func reconcileLocalChoicesToEngine() {
        let favorites = library.takeLocalFavoritesForReconciliation()
        for songID in favorites where engine.librarySnapshot?.favoriteSongIDs.contains(songID) != true {
            engine.setFavorite(songID: songID, liked: true)
        }
        library.clearLocalFavorites(favorites)
        for songID in library.takePendingLocalPlays() {
            engine.recordPlay(songID: songID)
        }
        // Playlists built on the watch before pairing are sent as normal
        // playlist mutations once the pairing is approved.
        for playlist in library.pendingLocalPlaylists() {
            if engine.librarySnapshot?.playlists.contains(where: { $0.id == playlist.id }) != true {
                engine.createPlaylist(id: playlist.id, name: playlist.name, songIDs: playlist.songIDs)
            }
        }
    }

    private func resolvedAppState() -> LWAppState {
        if !started { return .launching }
        if engine.isPaired {
            if engine.shouldShowSyncScreen { return .waitingForDevice }
            return .ready
        }
        if !onboardingCompleted { return .onboarding }
        return .ready
    }

    private func refreshHealthIfNeeded() {
        objectWillChange.send()
    }

    /// Writes the widget snapshot only when its visible content changed, so
    /// the local playhead does not rewrite it twice a second.
    private func updateWidgetIfNeeded() {
        let track = playback.snapshot?.track
        let signature = [
            track?.id ?? "-",
            track?.artworkID ?? "-",
            playback.isPlaying ? "1" : "0",
            playback.shuffleEnabled ? "1" : "0",
            "\(library.tracks.count)",
            "\(library.playlists.count)",
            watchFacePresetID,
            watchFaceLook.rawValue,
        ].joined(separator: "|")
        guard signature != lastWidgetSignature else { return }
        lastWidgetSignature = signature
        LWWidgetBridge.update(app: self)
        // Keep the Create Watch Face snapshot and complications in step with
        // playback and library changes. Coalesced and signature-guarded inside
        // WatchFaceKit; does nothing while the feature flag is off.
        Task { @MainActor in
            await WFKWatchIntegration.shared.publishSnapshotFromLocalStateIfNeeded()
        }
    }

    // MARK: Watch faces

    private func applyStoredWatchFace() {
        let snapshot = LWWidgetSharedStore.read()
        let preset = LWWatchFaceCatalog.preset(id: snapshot.facePresetID)
        watchFacePresetID = preset.id
        watchFaceLook = preset.look
    }

    private func applySyncedWatchFaceIfNeeded() {
        guard let raw = preferences.automatic.watchFacePreset, !raw.isEmpty else { return }
        let preset = LWWatchFaceCatalog.preset(id: raw)
        guard LWWatchFaceCatalog.presetID(display: preset.display, look: preset.look) == raw else { return }
        guard preset.id != watchFacePresetID || preset.look != watchFaceLook else { return }
        watchFacePresetID = preset.id
        watchFaceLook = preset.look
        LWWidgetSharedStore.writeFace(presetID: preset.id, look: preset.look)
        updateWidgetIfNeeded()
    }

    // MARK: Persistence of legacy display info

    private func loadLegacyDeviceInfo() {
        guard let data = UserDefaults.standard.data(forKey: "lcw.watch.device"),
              let device = try? LCWCodec.decode(LCWDeviceInfo.self, from: data) else { return }
        legacyDeviceInfo = device
    }
}
