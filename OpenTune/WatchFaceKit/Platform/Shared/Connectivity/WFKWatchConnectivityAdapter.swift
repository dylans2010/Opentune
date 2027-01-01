import Foundation
import WatchFaceKitCore

#if os(iOS)
import Combine
import WatchConnectivity

/// iPhone side of the WatchFaceKit side channel.
///
/// It rides on the existing `WSESessionManager` (`WCSession.default`) through
/// raw message and file hooks. No second session or delegate is created.
/// Durable `transferUserInfo` messages carry designs, settings and snapshots;
/// `transferFile` carries artwork and single-file `.watchface` packages.
@MainActor
public final class WFKWatchConnectivityAdapter {
    public static let shared = WFKWatchConnectivityAdapter()

    /// Supplies the current statistics/privacy snapshot. Installed by
    /// `WFKAppIntegration`; returning nil falls back to a minimal snapshot.
    public var snapshotProvider: (() -> WFKSharedSnapshot)?

    private var started = false
    private var cancellables = Set<AnyCancellable>()
    private var drainScheduled = false

    private var manager: WFKManager { .shared }

    private init() {}

    public func start() {
        guard !started else { return }
        started = true
        WSESessionManager.shared.setWFKHandlers(
            message: { [weak self] dictionary in self?.receive(dictionary) },
            file: { [weak self] url, metadata in self?.receiveFile(url, metadata: metadata) }
        )
        NotificationCenter.default.publisher(for: .wseSessionStateChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshDeviceProfile()
                    self?.drainIfPossible()
                }
            }
            .store(in: &cancellables)
        refreshDeviceProfile()
    }

    // MARK: Device profile

    /// Reads the paired watch identity from the existing pairing stack
    /// (Listenify Connect). Unknown models stay unknown instead of guessed.
    public func refreshDeviceProfile() {
        let session = WSESessionManager.shared
        guard session.isWatchPaired else {
            WFKDeviceManager.shared.clear()
            return
        }
        if let identity = WSEEngineCoordinator.shared.pairedWatch {
            let profile = WFKDeviceProfile(
                name: identity.deviceName,
                modelIdentifier: identity.modelIdentifier,
                watchOSVersion: identity.systemVersion,
                appVersion: identity.appVersion,
                isPaired: true,
                isReachable: session.isReachable
            )
            WFKDeviceManager.shared.update(profile: profile, isReachable: session.isReachable)
        } else if var existing = WFKDeviceManager.shared.connectedWatch {
            existing.isReachable = session.isReachable
            WFKDeviceManager.shared.update(profile: existing, isReachable: session.isReachable)
        }
    }

    // MARK: Sending

    /// Pushes feature state, settings, snapshot and (optionally) every saved
    /// design to the watch. Safe to call repeatedly; the outbox coalesces.
    public func pushStateToWatch(includeDesigns: Bool = false) async {
        let session = WSESessionManager.shared
        guard session.activation == .active else { return }
        guard manager.featureEnabled else {
            // Push the disabled state so the watch hides its entry points
            // without touching saved designs or installed faces.
            let disabled = WFKSharedSnapshot(
                featureEnabled: false,
                privacy: manager.configuration.preferences.complicationPrivacy,
                favoriteTemplateIDs: manager.configuration.favoriteTemplateIDs
            )
            await manager.sync.enqueue(WFKSyncMessage(kind: .snapshotUpdate, featureEnabled: false, snapshot: disabled))
            await manager.sync.enqueue(WFKSyncMessage(kind: .hello, featureEnabled: false))
            drainIfPossible()
            return
        }
        var snapshot = snapshotProvider?() ?? WFKSharedSnapshot()
        snapshot.featureEnabled = true
        snapshot.privacy = manager.configuration.preferences.complicationPrivacy
        snapshot.favoriteTemplateIDs = manager.configuration.favoriteTemplateIDs
        let active = manager.designs.first(where: { $0.isFavorite }) ?? manager.designs.first
        snapshot.activeFaceID = active?.id
        snapshot.activeFaceName = active?.name
        await manager.sync.enqueue(WFKSyncMessage(kind: .snapshotUpdate, snapshot: snapshot))
        await manager.sync.enqueue(WFKSyncMessage(kind: .settingsUpdate, featureEnabled: true, configuration: manager.configuration))
        await manager.sync.enqueue(WFKSyncMessage(kind: .hello, featureEnabled: true, favoriteTemplateIDs: manager.configuration.favoriteTemplateIDs))
        if includeDesigns, manager.configuration.preferences.syncSavedDesigns {
            for design in manager.designs {
                await manager.sync.enqueue(WFKSyncMessage(kind: .designUpsert, design: design, designID: design.id))
            }
        }
        drainIfPossible()
    }

    /// Sends queued outbox messages when the existing session is active.
    public func drainIfPossible() {
        guard !drainScheduled else { return }
        let session = WSESessionManager.shared
        guard session.activation == .active else { return }
        drainScheduled = true
        Task { @MainActor in
            defer { self.drainScheduled = false }
            let messages = await self.manager.sync.pendingMessages()
            for message in messages {
                guard let dictionary = WFKConnectivityCodec.dictionary(for: message) else {
                    await self.manager.sync.markFailed(message.id)
                    continue
                }
                do {
                    try session.sendRawUserInfo(dictionary)
                } catch {
                    await self.manager.sync.markFailed(message.id)
                    if let designID = message.designID ?? message.design?.id {
                        await self.manager.markSyncState(.failed, for: [designID])
                    }
                    break
                }
                await self.manager.sync.markSent(message.id)
                _ = session.sendRawInteractive(dictionary)
                if message.kind == .designUpsert, let design = message.design {
                    await self.manager.markSyncState(.synced, for: [design.id])
                    if self.manager.configuration.preferences.syncArtworkAssets,
                       let reference = design.style.artwork.reference,
                       let fileName = reference.localFileName,
                       let url = self.manager.storage.artworkURL(fileName: fileName) {
                        _ = self.transferFile(
                            at: url,
                            kind: WFKConstants.ConnectivityKey.artworkFileKind,
                            fileName: fileName,
                            transferID: "wfkart-\(design.id.prefix(8))-\(reference.id.prefix(8))",
                            extra: [
                                WFKConstants.ConnectivityKey.designID: design.id,
                                WFKConstants.ConnectivityKey.artworkID: reference.id,
                            ]
                        )
                    }
                }
            }
        }
    }

    /// Queues a file (artwork or a single-file `.watchface` package) over the
    /// existing session's file transfer queue.
    @discardableResult
    public func transferFile(
        at url: URL,
        kind: String,
        fileName: String,
        transferID: String? = nil,
        extra: [String: Any] = [:]
    ) -> Bool {
        let id = transferID.map(WFKWatchConnectivityAdapter.safeTransferID) ?? UUID().uuidString
        var metadata = extra
        metadata["wse.transferID"] = id
        metadata["wse.file.kind"] = kind
        metadata[WFKConstants.ConnectivityKey.fileKind] = kind
        metadata[WFKConstants.ConnectivityKey.transferID] = id
        metadata[WFKConstants.ConnectivityKey.fileName] = fileName
        return WSESessionManager.shared.transferFile(at: url, metadata: metadata)
    }

    public static func safeTransferID(_ raw: String) -> String {
        let filtered = raw.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let trimmed = String(filtered.prefix(64))
        return trimmed.isEmpty ? UUID().uuidString : trimmed
    }

    // MARK: Receiving

    private func receive(_ dictionary: [String: Any]) {
        guard let message = WFKConnectivityCodec.message(from: dictionary), message.sender == .watch else { return }
        Task { @MainActor in await self.apply(message) }
    }

    private func apply(_ message: WFKSyncMessage) async {
        switch message.kind {
        case .hello:
            if let enabled = message.featureEnabled {
                WFKSharedFeatureState.setEnabled(enabled)
            }
            await pushStateToWatch(includeDesigns: true)
        case .designUpsert:
            if let design = message.design {
                await manager.applyRemoteDesigns([design])
            }
        case .designDelete:
            if let ids = message.designIDs {
                await manager.applyRemoteDelete(ids: ids)
            } else if let id = message.designID {
                await manager.applyRemoteDelete(ids: [id])
            }
        case .settingsUpdate:
            if let configuration = message.configuration {
                await manager.applyRemoteConfiguration(configuration)
            }
        case .favoriteTemplates:
            if let ids = message.favoriteTemplateIDs {
                await manager.updateConfiguration { $0.favoriteTemplateIDs = Array(Set(ids)).sorted() }
            }
        case .artworkRequest:
            await sendRequestedArtwork(for: message)
        case .snapshotUpdate, .artworkAvailable, .nativeTemplateAvailable, .syncAck:
            break
        }
    }

    private func receiveFile(_ url: URL, metadata: [String: Any]) {
        // The phone does not consume WFK files from the watch; discard the
        // staged copy so temporary storage stays clean.
        WFKIncomingFileStager.discard(url)
    }

    private func sendRequestedArtwork(for request: WFKSyncMessage) async {
        guard manager.configuration.preferences.syncArtworkAssets else { return }
        let designID = request.artworkDesignID ?? request.designID
        guard let design = designID.flatMap({ manager.design(id: $0) }) ?? manager.designs.first(where: { $0.style.artwork.reference?.id == request.artworkID }) else {
            return
        }
        guard let reference = design.style.artwork.reference,
              let fileName = reference.localFileName ?? request.artworkFileName,
              WFKPackageValidator.isSafeFileName(fileName),
              let fileURL = manager.storage.artworkURL(fileName: fileName) else {
            return
        }
        _ = transferFile(
            at: fileURL,
            kind: WFKConstants.ConnectivityKey.artworkFileKind,
            fileName: fileName,
            transferID: "wfkart-\(design.id.prefix(8))-\(reference.id.prefix(8))",
            extra: [
                WFKConstants.ConnectivityKey.designID: design.id,
                WFKConstants.ConnectivityKey.artworkID: reference.id,
            ]
        )
    }
}

#elseif os(watchOS)
import Combine
import WatchConnectivity

/// Apple Watch side of the WatchFaceKit side channel. Uses the existing
/// `WSEWatchSessionManager` (the watch's single `WCSession` delegate) through
/// its WFK hooks. Everything works from locally cached designs when the iPhone
/// is unreachable; outbox entries wait for the next reachable moment.
@MainActor
public final class WFKWatchConnectivityAdapter {
    public static let shared = WFKWatchConnectivityAdapter()

    private var started = false
    private var drainScheduled = false

    private var manager: WFKManager { .shared }

    private init() {}

    public func start() {
        guard !started else { return }
        started = true
        let session = WSEWatchSessionManager.shared
        session.onWFKMessage = { dictionary in
            guard let message = WFKConnectivityCodec.message(from: dictionary) else { return }
            Task { @MainActor in
                await WFKWatchConnectivityAdapter.shared.apply(message)
            }
        }
        session.onWFKFile = { url, metadata in
            let box = WSEUncheckedSendableBox(value: metadata)
            Task { @MainActor in
                await WFKWatchConnectivityAdapter.shared.receiveFile(url: url, metadata: box.value)
            }
        }
    }

    // MARK: Sending

    public func enqueue(_ message: WFKSyncMessage) {
        Task { @MainActor in
            await self.manager.sync.enqueue(message)
            self.drainIfPossible()
        }
    }

    /// Sends pending messages now when the iPhone is reachable. Messages stay
    /// in the durable outbox when it is not.
    public func drainIfPossible() {
        guard manager.featureEnabled, !drainScheduled else { return }
        let session = WSEWatchSessionManager.shared
        guard session.isReachable else { return }
        drainScheduled = true
        Task { @MainActor in
            defer { self.drainScheduled = false }
            let messages = await self.manager.sync.pendingMessages()
            for message in messages {
                guard let dictionary = WFKConnectivityCodec.dictionary(for: message) else {
                    await self.manager.sync.markFailed(message.id)
                    continue
                }
                guard session.sendRawUserInfo(dictionary) else {
                    await self.manager.sync.markFailed(message.id)
                    break
                }
                _ = session.sendRawInteractive(dictionary)
                await self.manager.sync.markSent(message.id)
            }
        }
    }

    /// Asks the iPhone for a fresh snapshot, saved designs and settings.
    public func requestFullSync() {
        enqueue(WFKSyncMessage(kind: .hello, featureEnabled: manager.featureEnabled, favoriteTemplateIDs: manager.configuration.favoriteTemplateIDs))
    }

    // MARK: Receiving

    private func apply(_ message: WFKSyncMessage) async {
        guard message.sender == .phone else { return }
        if let snapshot = message.snapshot {
            WFKSharedFeatureState.setEnabled(snapshot.featureEnabled)
            manager.refreshFeatureState()
            var merged = WFKSharedSnapshotStore.load()
            merged.featureEnabled = snapshot.featureEnabled
            merged.privacy = snapshot.privacy
            if let statistics = snapshot.statistics { merged.statistics = statistics }
            if !snapshot.favoriteTemplateIDs.isEmpty { merged.favoriteTemplateIDs = snapshot.favoriteTemplateIDs }
            _ = WFKSharedSnapshotStore.save(merged)
        }
        if let enabled = message.featureEnabled {
            WFKSharedFeatureState.setEnabled(enabled)
            manager.refreshFeatureState()
        }
        switch message.kind {
        case .hello, .settingsUpdate:
            if let configuration = message.configuration {
                await manager.applyRemoteConfiguration(configuration)
            }
            if let favorites = message.favoriteTemplateIDs, !favorites.isEmpty {
                var updated = manager.configuration
                updated.favoriteTemplateIDs = favorites
                await manager.applyRemoteConfiguration(updated)
            }
        case .designUpsert:
            if let design = message.design {
                await manager.applyRemoteDesigns([design])
                if manager.configuration.preferences.syncArtworkAssets,
                   let reference = design.style.artwork.reference,
                   let fileName = reference.localFileName,
                   !(await manager.storage.artworkExists(fileName: fileName)) {
                    enqueue(WFKSyncMessage(
                        kind: .artworkRequest,
                        designID: design.id,
                        artworkID: reference.id,
                        artworkFileName: fileName,
                        artworkDesignID: design.id
                    ))
                }
            }
        case .designDelete:
            if let ids = message.designIDs {
                await manager.applyRemoteDelete(ids: ids)
            } else if let id = message.designID {
                await manager.applyRemoteDelete(ids: [id])
            }
        case .snapshotUpdate, .favoriteTemplates, .artworkAvailable, .nativeTemplateAvailable, .artworkRequest, .syncAck:
            break
        }
        await WFKWatchIntegration.shared.publishSnapshotFromLocalState()
        drainIfPossible()
    }

    private func receiveFile(url: URL, metadata: [String: Any]) async {
        defer { WFKIncomingFileStager.discard(url) }
        let kind = metadata[WFKConstants.ConnectivityKey.fileKind] as? String
            ?? metadata["wse.file.kind"] as? String
        let rawName = metadata[WFKConstants.ConnectivityKey.fileName] as? String ?? url.lastPathComponent
        guard WFKPackageValidator.isSafeFileName(rawName), let data = try? Data(contentsOf: url) else { return }
        if kind == WFKConstants.ConnectivityKey.artworkFileKind {
            guard data.count <= WFKConstants.maxEmbeddedArtworkBytes * 2,
                  let stored = try? await manager.storage.storeArtwork(data, fileName: rawName) else { return }
            _ = await manager.storage.publishGroupArtwork(data, fileName: stored)
            await WFKWatchIntegration.shared.publishSnapshotFromLocalState()
        } else if kind == WFKConstants.ConnectivityKey.nativeFaceFileKind {
            do {
                let validated = try WFKPackageValidator.validateNativeWatchFace(at: url)
                let fileName: String = {
                    if WFKPackageValidator.isSafeFileName(rawName),
                       (rawName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension {
                        return rawName
                    }
                    return "imported-\(UUID().uuidString.lowercased()).\(WFKConstants.nativeFaceExtension)"
                }()
                let stored = try await manager.storage.storeNativeTemplateFile(from: url, fileName: fileName)
                let descriptor = WFKNativeTemplateDescriptor(
                    id: metadata[WFKConstants.ConnectivityKey.templateID] as? String ?? UUID().uuidString,
                    presetID: metadata[WFKConstants.ConnectivityKey.templatePresetID] as? String ?? "",
                    displayName: metadata[WFKConstants.ConnectivityKey.templateName] as? String ?? "Watch Face",
                    fileName: stored,
                    fileSizeBytes: validated.fileSizeBytes,
                    origin: .userImported
                )
                try await manager.registerNativeTemplate(descriptor)
            } catch let error as WFKError {
                manager.reportError(error)
            } catch {
                manager.reportError(.invalidNativeFacePackage("The watch face package could not be saved."))
            }
        }
    }
}
#endif
