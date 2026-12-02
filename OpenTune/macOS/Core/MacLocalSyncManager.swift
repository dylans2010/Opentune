import Combine
import Foundation
import OpenTuneCore

@MainActor
final class MacLocalSyncManager: ObservableObject {
    @Published private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    @Published private(set) var pairedDevices: [PairedDevice] = []
    @Published private(set) var remotePresences: [String: RemotePlaybackPresence] = [:]
    @Published private(set) var incomingPairRequest: LocalSyncTransport.IncomingPairRequest?
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var lastSyncStatus: String?

    let transport: LocalSyncTransport
    private let deviceStore: PairedDeviceStore
    private let library: MacLibrary
    private let player: MacPlayer
    private let settings: MacSettingsStore
    private let deviceName: String

    private var localDeviceID: String = ""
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

    func acceptPairRequest() {
        incomingPairRequest?.accept()
    }

    func rejectPairRequest() {
        incomingPairRequest?.reject()
    }

    // MARK: - Private

    private func bindTransport() {
        transport.$discoveredPeers
            .assign(to: &$discoveredPeers)
        transport.$pairedDevices
            .assign(to: &$pairedDevices)
        transport.$remotePresences
            .assign(to: &$remotePresences)
        transport.$incomingPairRequest
            .assign(to: &$incomingPairRequest)
        transport.$isRunning
            .assign(to: &$isRunning)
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

        transport.onReceiveSyncPayload = { [weak self] payload in
            await MainActor.run {
                guard let self else { return }
                let localDoc = self.library.currentSyncDocument()
                let merged = LibrarySyncMerger.merge(local: localDoc, remote: payload.library)
                self.library.applyMergedLibraryDocument(merged)

                if self.settings.syncSettingsEnabled, let remoteSettings = payload.settings {
                    self.settings.applyBackupSnapshot(remoteSettings)
                }
                self.library.refresh()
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
