import Combine
import Foundation
import OpenTuneCore

@MainActor
final class MacLocalSyncManager: ObservableObject {
    @Published private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    @Published private(set) var pairedDevices: [PairedDevice] = []
    @Published private(set) var remotePresences: [String: RemotePlaybackPresence] = [:]
    @Published private(set) var incomingPairRequest: PairingSession?
    @Published private(set) var outgoingPairRequest: PairingSession?
    @Published private(set) var pairingSessions: [PairingSession] = []
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var lastSyncStatus: String?

    let transport: LocalSyncTransport
    private let deviceStore: PairedDeviceStore
    private let library: MacLibrary
    private let player: MacPlayer
    private let settings: MacSettingsStore
    private let deviceName: String

    @Published private(set) var localDeviceID: String = ""
    private var cancellables: Set<AnyCancellable> = []
    private var lastBroadcastedVideoId: String?
    private var lastBroadcastedIsPlaying: Bool?
    private var lastPositionBroadcastAt: Date = .distantPast

    init(
        library: MacLibrary,
        player: MacPlayer,
        settings: MacSettingsStore,
        deviceStore: PairedDeviceStore = PairedDeviceStore()
    ) {
        self.library = library
        self.player = player
        self.settings = settings
        self.deviceStore = deviceStore
        self.transport = LocalSyncTransport(store: deviceStore)
        self.deviceName = Host.current().localizedName ?? "Mac"

        bindTransport()
        bindPresenceBroadcasting()
        configureSyncCallbacks()
    }

    func start() {
        guard !isRunning else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.localDeviceID = await self.deviceStore.localIdentity()
            self.transport.start(deviceName: self.deviceName, platform: .macOS)
        }
    }

    func stop() {
        transport.stop()
    }

    func restart() {
        transport.stop()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self else { return }
            if self.localDeviceID.isEmpty {
                self.localDeviceID = await self.deviceStore.localIdentity()
            }
            self.transport.start(deviceName: self.deviceName, platform: .macOS)
        }
    }

    var deviceNameForDisplay: String { deviceName }

    func isRecentlyActive(_ deviceID: String) -> Bool {
        guard let presence = remotePresences[deviceID] else { return false }
        return Date().timeIntervalSince(presence.updatedAt) < 45
    }

    @discardableResult
    func requestPair(with peer: DiscoveredSyncPeer) -> String {
        transport.requestPair(with: peer)
    }

    func unpair(deviceID: String) {
        transport.unpair(deviceID: deviceID)
    }

    func syncNow(with deviceID: String) async throws {
        try await transport.syncNow(with: deviceID)
    }

    func approvePairing(_ requestID: String) {
        transport.approvePairing(requestID: requestID)
    }

    func rejectPairing(_ requestID: String) {
        transport.rejectPairing(requestID: requestID)
    }

    func cancelPairing(_ requestID: String) {
        transport.cancelPairing(requestID: requestID)
    }

    func pairingSession(id: String) -> PairingSession? {
        transport.pairingSession(id: id)
    }

    private func bindTransport() {
        transport.$discoveredPeers
            .assign(to: &$discoveredPeers)
        transport.$pairedDevices
            .assign(to: &$pairedDevices)
        transport.$remotePresences
            .assign(to: &$remotePresences)
        transport.$incomingPairRequest
            .assign(to: &$incomingPairRequest)
        transport.$outgoingPairRequest
            .assign(to: &$outgoingPairRequest)
        transport.$pairingSessions
            .assign(to: &$pairingSessions)
        transport.$isRunning
            .assign(to: &$isRunning)
        transport.$isSyncing
            .assign(to: &$isSyncing)
        transport.$lastSyncStatus
            .assign(to: &$lastSyncStatus)
    }

    private func configureSyncCallbacks() {
        transport.localLibraryProvider = { [weak self] in
            await MainActor.run {
                guard let self else {
                    return SyncPayload(
                        library: LibraryDocument(),
                        settings: nil,
                        sentAt: Date(),
                        senderName: "Mac",
                        senderDeviceID: ""
                    )
                }
                let doc = self.library.currentSyncDocument()
                let settingsSnapshot = self.settings.syncSettingsEnabled ? self.settings.makeBackupSnapshot() : nil
                return SyncPayload(
                    library: doc,
                    settings: settingsSnapshot,
                    sentAt: Date(),
                    senderName: self.deviceName,
                    senderDeviceID: self.localDeviceID
                )
            }
        }

        transport.onMergeLibraryDocument = { [weak self] merged in
            await MainActor.run {
                guard let self else { return }
                self.library.applyMergedLibraryDocument(merged)
                self.library.refresh()
            }
        }

        transport.onReceiveSyncPayload = { [weak self] payload in
            await MainActor.run {
                guard let self else { return }
                if self.settings.syncSettingsEnabled, let remoteSettings = payload.settings {
                    self.settings.applyBackupSnapshot(remoteSettings)
                }
            }
        }

        transport.onReceivePlaybackTransfer = { [weak self] transfer in
            await MainActor.run {
                guard let self else { return }
                self.player.play(transfer.song, startAt: transfer.position)
            }
        }
    }

    private func bindPresenceBroadcasting() {
        player.$current
            .sink { [weak self] _ in
                self?.broadcastPresenceIfNeeded(force: true)
            }
            .store(in: &cancellables)

        player.$isPlaying
            .sink { [weak self] _ in
                self?.broadcastPresenceIfNeeded(force: true)
            }
            .store(in: &cancellables)

        player.$position
            .sink { [weak self] _ in
                self?.broadcastPresenceIfNeeded(force: false)
            }
            .store(in: &cancellables)
    }

    private func broadcastPresenceIfNeeded(force: Bool) {
        guard isRunning, settings.sharePresence, !localDeviceID.isEmpty else { return }

        let currentVideoId = player.current?.videoId
        let currentIsPlaying = player.isPlaying
        let stateChanged = currentVideoId != lastBroadcastedVideoId || currentIsPlaying != lastBroadcastedIsPlaying

        let now = Date()
        if !force && !stateChanged && now.timeIntervalSince(lastPositionBroadcastAt) < 5.0 {
            return
        }

        lastBroadcastedVideoId = currentVideoId
        lastBroadcastedIsPlaying = currentIsPlaying
        lastPositionBroadcastAt = now

        let presence = RemotePlaybackPresence(
            deviceID: localDeviceID,
            deviceName: deviceName,
            platform: .macOS,
            videoId: player.current?.videoId,
            title: player.current?.title,
            artist: player.current?.artist,
            thumbnailURL: player.current?.thumbnailUrl,
            isPlaying: player.isPlaying,
            position: player.position,
            duration: player.duration,
            updatedAt: now
        )
        transport.broadcastPresence(presence)
    }
}
