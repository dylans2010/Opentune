import Combine
import Foundation
import WatchFaceKitCore

/// Routing targets for Listenify's own watch-face deep links.
/// `nowPlaying`, `library`, `search`, `downloads`, `queue` and `dj` keep using
/// the existing `LWWidgetDestination` path in `LWAppCoordinator`.
enum WFKWatchRoute: String, Hashable {
    case mode
    case install
    case list
    case statistics
    case favorites
    case recents
    case playlists
    case radio
    case quickPicks
    case connection

    init(destination: WFKWatchDestination) {
        switch destination {
        case .watchFaceInstall: self = .install
        case .watchFaceList: self = .list
        case .watchFaceRadio: self = .radio
        case .statistics: self = .statistics
        case .favorites: self = .favorites
        case .recents: self = .recents
        case .playlists: self = .playlists
        case .quickPicks: self = .quickPicks
        case .connection: self = .connection
        case .watchFaceMode, .nowPlaying, .library, .search, .downloads, .queue, .dj, .lyrics:
            self = .mode
        }
    }
}

extension Notification.Name {
    /// Posted inside the watch app when a complication or deep link asks for a
    /// Watch Face Mode destination. Purely in-process.
    static let wfkOpenWatchFaceDestination = Notification.Name("com.listenify.watch.watchface.destination")
}

/// Glue between WatchFaceKit and the existing watch app.
///
/// - Owns no playback engine, session or library. It reads `LWPlaybackManager`,
///   `LWLibraryStore` and `LWArtworkCache` and publishes the App Group snapshot
///   that WidgetKit complications and Watch Face Mode read.
/// - Feature state comes from the iPhone through the existing WatchConnectivity
///   session (`WFKSharedFeatureState`). When it is off, entry points are hidden,
///   deep links are ignored and no snapshot data is published; saved designs
///   and anything installed on Apple Watch are never touched.
@MainActor
final class WFKWatchIntegration: ObservableObject {
    static let shared = WFKWatchIntegration()

    @Published private(set) var isFeatureEnabled = false
    @Published private(set) var pendingRoute: WFKWatchRoute?

    /// Route handed from `LWMainView` to `WFKWatchFaceModeView` after push.
    private(set) var secondaryRoute: WFKWatchRoute?

    private weak var app: LWAppCoordinator?
    private var started = false

    private var manager: WFKManager { .shared }

    private init() {}

    // MARK: Lifecycle

    /// Called from `LWAppCoordinator.start()` after the single `WCSession` is
    /// configured and activated. Never creates a second session.
    func start(app: LWAppCoordinator) {
        guard !started else { return }
        started = true
        self.app = app
        configureManagerHooks()
        WFKWatchConnectivityAdapter.shared.start()
        Task { @MainActor in
            let availability = WFKFeatureAvailability(provider: { WFKSharedFeatureState.isEnabled() })
            await self.manager.start(availability: availability)
            self.manager.refreshFeatureState()
            await WFKNativeTemplateManager.shared.start()
            await WFKNativeTemplateManager.shared.featureStateChanged()
            self.isFeatureEnabled = self.manager.featureEnabled
            await self.publishSnapshotFromLocalState()
            WFKWatchConnectivityAdapter.shared.requestFullSync()
            WFKWatchConnectivityAdapter.shared.drainIfPossible()
            self.manager.clearError()
        }
    }

    private func configureManagerHooks() {
        manager.onDesignsChanged = { [weak self] in
            Task { @MainActor in await self?.publishSnapshotFromLocalState() }
        }
        manager.onConfigurationChanged = { [weak self] in
            Task { @MainActor in await self?.publishSnapshotFromLocalState() }
        }
        manager.onFeatureStateChanged = { [weak self] in
            guard let self else { return }
            self.isFeatureEnabled = self.manager.featureEnabled
            Task { @MainActor in
                await WFKNativeTemplateManager.shared.featureStateChanged()
                await self.publishSnapshotFromLocalState()
            }
        }
    }

    // MARK: Snapshot publishing

    /// Builds the App Group snapshot from local playback, library, device and
    /// the cached statistics pushed by the iPhone, then asks WidgetKit to
    /// reload only when the rendered content really changed.
    func publishSnapshotFromLocalState() async {
        let coordinator = app ?? LWAppCoordinator.shared
        let existing = WFKSharedSnapshotStore.load()
        let playbackState = coordinator.playback
        let track = playbackState.currentTrack

        let playback: WFKPlaybackSnapshotData? = track.map { current in
            WFKPlaybackDataProvider.snapshot(
                title: current.title,
                artist: current.artist,
                album: current.album.isEmpty ? nil : current.album,
                artworkID: current.artworkID,
                isPlaying: playbackState.isPlaying,
                position: playbackState.position,
                duration: playbackState.duration,
                isAvailableOffline: current.isAvailableOffline
            )
        }

        let tracks = coordinator.library.tracks
        let playlists = coordinator.library.playlists
        let offlineCount = tracks.filter { $0.track.isAvailableOffline }.count
        let recentTitle = tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
            .first?
            .track.title
        let addedTitle = tracks
            .filter { $0.addedAt != nil }
            .sorted { ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }
            .first?
            .track.title

        let library = WFKLibraryDataProvider.snapshot(
            songCount: tracks.count,
            playlistCount: playlists.count,
            favoriteCount: tracks.filter(\.favorite).count,
            downloadedCount: offlineCount,
            recentlyPlayedTitle: recentTitle,
            recentlyAddedTitle: addedTitle,
            favoritePlaylistName: playlists.first?.name,
            lastSyncAt: coordinator.library.lastUpdated
        )

        let device = WFKDeviceDataProvider.snapshot(
            downloadActiveCount: 0,
            downloadedCount: offlineCount,
            pendingTransfers: coordinator.pendingMutationCount,
            isPhoneReachable: coordinator.isReachable,
            isPaired: coordinator.isPaired,
            isOfflineReady: offlineCount > 0,
            syncStatusLabel: coordinator.syncStateTitle
        )

        let active = manager.designs.first(where: { $0.isFavorite }) ?? manager.designs.first
        let snapshot = WFKSharedSnapshot(
            featureEnabled: manager.featureEnabled,
            privacy: manager.configuration.preferences.complicationPrivacy,
            playback: playback,
            library: library,
            statistics: existing.statistics,
            device: device,
            activeFaceID: active?.id,
            activeFaceName: active?.name,
            favoriteTemplateIDs: manager.configuration.favoriteTemplateIDs
        )

        guard manager.featureEnabled else {
            // Widgets show their disabled state. Cached snapshot details stay
            // in the file so turning the feature on restores them at once.
            await WFKTimelineManager.shared.publish(snapshot, force: true)
            return
        }

        if let artworkID = track?.artworkID, !artworkID.isEmpty,
           let data = coordinator.artwork.data(for: artworkID, pixelSize: 200), !data.isEmpty {
            _ = WFKSharedSnapshotStore.storeArtwork(data, fileName: WFKSharedArtwork.currentArtworkFileName)
        }

        await WFKTimelineManager.shared.publish(snapshot)
        await WFKTimelineManager.shared.flushPendingReload()
    }

    /// Cheap variant called from the existing widget refresh path. Does
    /// nothing while the feature is off.
    func publishSnapshotFromLocalStateIfNeeded() async {
        guard manager.featureEnabled else { return }
        await publishSnapshotFromLocalState()
    }

    // MARK: Deep links

    /// Called for Listenify watch-face deep links when the feature is on.
    /// Blocked completely while the feature flag is off.
    func handleDeepLink(destination: WFKWatchDestination) {
        guard manager.featureEnabled else { return }
        pendingRoute = WFKWatchRoute(destination: destination)
        NotificationCenter.default.post(name: .wfkOpenWatchFaceDestination, object: nil)
    }

    /// `LWMainView` takes the route to decide what to push. The same route is
    /// kept in `secondaryRoute` for `WFKWatchFaceModeView` to open its sheet.
    func takePendingRoute() -> WFKWatchRoute? {
        guard let route = pendingRoute else { return nil }
        pendingRoute = nil
        secondaryRoute = route
        return route
    }

    func takeSecondaryRoute() -> WFKWatchRoute? {
        defer { secondaryRoute = nil }
        return secondaryRoute
    }
}
