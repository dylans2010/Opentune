import Combine
import Foundation
import OpenShare
import OpenTuneCore
import UIKit

@MainActor
final class LocalSyncManager: ObservableObject {
    @Published private(set) var discoveredPeers: [DiscoveredSyncPeer] = []
    @Published private(set) var pairedDevices: [PairedDevice] = []
    @Published private(set) var remotePresences: [String: RemotePlaybackPresence] = [:]
    @Published private(set) var incomingPairRequest: PairingSession?
    @Published private(set) var outgoingPairRequest: PairingSession?
    @Published private(set) var pairingSessions: [PairingSession] = []
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncMessage: String?

    @Published var syncSettingsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(syncSettingsEnabled, forKey: Self.syncSettingsKey)
        }
    }

    @Published var sharePlayingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(sharePlayingEnabled, forKey: Self.sharePlayingKey)
            broadcastCurrentPresence()
        }
    }

    private static let syncSettingsKey = "localSync.syncSettings"
    private static let sharePlayingKey = "localSync.sharePlaying"

    private let deviceStore: PairedDeviceStore
    private let transport: LocalSyncTransport
    private weak var library: Library?
    private weak var player: Player?
    private weak var haptics: MusicHapticsManager?
    private var openShareStorage: OpenShareStorage?

    private var localDeviceID: String = ""
    private var localDeviceName: String = UIDevice.current.name
    private var transportCancellables: Set<AnyCancellable> = []
    private var playerCancellables: Set<AnyCancellable> = []
    private var started = false

    init(deviceStore: PairedDeviceStore = PairedDeviceStore()) {
        self.deviceStore = deviceStore
        self.transport = LocalSyncTransport(store: deviceStore)
        let defaults = UserDefaults.standard
        self.syncSettingsEnabled = defaults.object(forKey: Self.syncSettingsKey) as? Bool ?? true
        self.sharePlayingEnabled = defaults.object(forKey: Self.sharePlayingKey) as? Bool ?? true
        bindTransport()
    }

    func start(
        library: Library,
        player: Player,
        haptics: MusicHapticsManager? = nil,
        openShareStorage: OpenShareStorage? = nil
    ) {
        self.library = library
        self.player = player
        self.haptics = haptics
        self.openShareStorage = openShareStorage

        guard !started else { return }
        started = true
        let deviceName = UIDevice.current.name
        localDeviceName = deviceName

        transport.localLibraryProvider = { [weak self] in
            await self?.buildLocalPayload() ?? SyncPayload(
                library: LibraryDocument(),
                settings: nil,
                sentAt: Date(),
                senderName: deviceName,
                senderDeviceID: ""
            )
        }

        transport.onMergeLibraryDocument = { [weak self] merged in
            await self?.handleMergedDocument(merged)
        }

        transport.onReceiveSyncPayload = { [weak self] payload in
            await self?.applyRemoteSettings(payload)
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.localDeviceID = await self.deviceStore.localIdentity()
            self.transport.start(deviceName: self.localDeviceName, platform: .iOS)
            self.bindPlayer(player)
            self.broadcastCurrentPresence()
        }
    }

    func stop() {
        started = false
        playerCancellables.removeAll()
        transport.stop()
    }

    func syncNow(with deviceID: String) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            try await transport.syncNow(with: deviceID)
            lastSyncMessage = transport.lastSyncStatus ?? "Sync completed."
        } catch {
            lastSyncMessage = error.localizedDescription
        }
    }

    @discardableResult
    func requestPair(with peer: DiscoveredSyncPeer) -> String {
        let requestID = transport.requestPair(with: peer)
        lastSyncMessage = "Pairing request sent to \(peer.name)."
        return requestID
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

    func unpair(deviceID: String) {
        transport.unpair(deviceID: deviceID)
        lastSyncMessage = "Device unpaired."
    }

    var activeRemotePresences: [RemotePlaybackPresence] {
        let pairedIDs = Set(pairedDevices.map(\.id))
        return remotePresences.values
            .filter { pairedIDs.contains($0.deviceID) && ($0.title?.isEmpty == false) }
            .sorted { lhs, rhs in
                if lhs.isPlaying != rhs.isPlaying {
                    return lhs.isPlaying && !rhs.isPlaying
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    var primaryRemotePresence: RemotePlaybackPresence? {
        activeRemotePresences.first
    }

    var availableMacs: [PairedDevice] {
        pairedDevices.filter { device in
            device.platform == .macOS && (isRecentlyActive(device.id) || discoveredPeers.contains { $0.deviceID == device.id })
        }
    }

    func playOnMac(song: Song, position: Double) {
        let transfer = PlaybackTransfer(song: song, position: position, senderName: localDeviceName)
        transport.sendPlaybackTransfer(transfer)
    }

    private func isRecentlyActive(_ deviceID: String) -> Bool {
        guard let presence = remotePresences[deviceID] else { return false }
        return Date().timeIntervalSince(presence.updatedAt) < 45
    }

    var unpairedDiscoveredPeers: [DiscoveredSyncPeer] {
        let pairedIDs = Set(pairedDevices.map(\.id))
        return discoveredPeers.filter { !pairedIDs.contains($0.deviceID) }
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

        transport.$lastSyncStatus
            .compactMap { $0 }
            .assign(to: &$lastSyncMessage)
    }

    private func bindPlayer(_ player: Player) {
        playerCancellables.removeAll()

        player.$queueState
            .map(\.current)
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.broadcastCurrentPresence()
            }
            .store(in: &playerCancellables)

        player.$isPlaying
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.broadcastCurrentPresence()
            }
            .store(in: &playerCancellables)

        player.$duration
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.broadcastCurrentPresence()
            }
            .store(in: &playerCancellables)

        player.progress.$position
            .throttle(for: .seconds(5), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.broadcastCurrentPresence()
            }
            .store(in: &playerCancellables)
    }

    private func broadcastCurrentPresence() {
        guard started, !localDeviceID.isEmpty else { return }

        let presence: RemotePlaybackPresence
        if sharePlayingEnabled, let song = player?.current, let player {
            presence = RemotePlaybackPresence(
                deviceID: localDeviceID,
                deviceName: localDeviceName,
                platform: .iOS,
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                thumbnailURL: song.thumbnailUrl,
                isPlaying: player.isPlaying,
                position: player.position,
                duration: player.duration,
                updatedAt: Date()
            )
        } else {
            presence = RemotePlaybackPresence(
                deviceID: localDeviceID,
                deviceName: localDeviceName,
                platform: .iOS,
                videoId: nil,
                title: nil,
                artist: nil,
                thumbnailURL: nil,
                isPlaying: false,
                position: 0,
                duration: 0,
                updatedAt: Date()
            )
        }

        transport.broadcastPresence(presence)
    }

    private func buildLocalPayload() async -> SyncPayload {
        if localDeviceID.isEmpty {
            localDeviceID = await deviceStore.localIdentity()
        }

        let libraryDoc: LibraryDocument
        if let store = library?.intelligenceStore {
            let snapshot = store.snapshot(recentLimit: 50)
            libraryDoc = LibraryDocument(snapshot: snapshot)
        } else {
            libraryDoc = LibraryDocument()
        }

        var settingsSnapshot: OpenTuneCore.BackupSettingsSnapshot?
        if syncSettingsEnabled {
            let (collected, _) = await BackupSettingsCollector.collect(openShareStorage: openShareStorage)
            settingsSnapshot = OpenTuneCore.BackupSettingsSnapshot(collected)
        }

        return SyncPayload(
            library: libraryDoc,
            settings: settingsSnapshot,
            sentAt: Date(),
            senderName: localDeviceName,
            senderDeviceID: localDeviceID
        )
    }

    private func handleMergedDocument(_ merged: LibraryDocument) async {
        guard let library else { return }
        library.intelligenceStore.applySyncDocument(merged)
        library.refreshAfterImport()
    }

    private func applyRemoteSettings(_ payload: SyncPayload) async {
        if syncSettingsEnabled,
           let coreSettings = payload.settings,
           let player,
           let haptics {
            let appSettings = BackupSettingsSnapshot(coreSettings)
            await BackupSettingsCollector.apply(
                appSettings,
                player: player,
                haptics: haptics,
                openShareStorage: openShareStorage
            )
        }
        lastSyncMessage = "Synced with \(payload.senderName)"
    }
}
