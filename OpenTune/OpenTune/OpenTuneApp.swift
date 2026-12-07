import CoreSpotlight
import OpenAuthKit
import OpenShare
import OpenTuneCore
import SwiftUI
import UIKit

#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

@main
struct OpenTuneApp: App {
    @UIApplicationDelegateAdaptor(OpenTuneAppDelegate.self) private var appDelegate
    @StateObject private var library: Library
    @StateObject private var player: Player
    @StateObject private var openShare: OpenShareCenter
    @StateObject private var haptics: MusicHapticsManager
    @StateObject private var playlistSuggestions: PlaylistSuggestionStore
    @StateObject private var cacheManager = GlobalCacheManager.shared
    @StateObject private var downloadObserver = DownloadProgressObserver.shared
    @StateObject private var localSync = LocalSyncManager()
    @StateObject private var socialCenter: SocialCenter
    @StateObject private var authManager = OpenAuthManager()
    @StateObject private var cloudServices: CloudAccountServices
    private let playlistSync: CloudPlaylistSync
    private let playbackSync: CloudPlaybackSync
    private let listeningSync: CloudListeningSync
    @Environment(\.scenePhase) private var scenePhase

    init() {
        DownloadManager.registerBackgroundTasks()
        MetricKitSubscriber.shared.start()
        UserDefaults.standard.register(defaults: [
            "appearance.colorScheme": "system",
            "appearance.font": "system",
            "appearance.weight": "regular",
        ])
        let library = Library()
        let player = Player(library: library)
        let suggestions = PlaylistSuggestionStore(library: library)
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: player)
        _openShare = StateObject(wrappedValue: OpenShareCenter(library: library))
        _haptics = StateObject(wrappedValue: MusicHapticsManager(player: player, library: library))
        _playlistSuggestions = StateObject(wrappedValue: suggestions)
        let social = SocialCenter(library: library, player: player)
        _socialCenter = StateObject(wrappedValue: social)
        let cloud = CloudAccountServices(platform: .iOS)
        _cloudServices = StateObject(wrappedValue: cloud)
        playlistSync = CloudPlaylistSync(library: library, services: cloud)
        playbackSync = CloudPlaybackSync(player: player, services: cloud)
        listeningSync = CloudListeningSync(services: cloud)
        OpenTuneAppDelegate.onAPNsDeviceToken = { [weak social] token in
            social?.registerAPNsDeviceToken(token)
        }
        GlobalCacheManager.shared.playlistSuggestionStore = suggestions
        registerLyricsBackgroundRefresh(library: library)
        AppPlaybackBridge.shared.register(player: player, library: library)
        IntelligenceBootstrap.start(library: library, player: player)
        Task { @MainActor in await AudioExperienceService.shared.start() }
        RecommendationsCoordinator.shared.start(library: library)
        AudioBootstrap.start(library: library, player: player)
        ListeningStatisticsManager.shared.start(library: library)
        IntelligentDownloadCoordinator.shared.start(library: library)
        let defaults = UserDefaults.standard
        let lang = defaults.string(forKey: "general.language") ?? Locale.current.language.languageCode?.identifier ?? "en"
        let region = defaults.string(forKey: "general.region") ?? Locale.current.region?.identifier ?? "US"
        Task {
            await Innertube.shared.setLocale(language: lang, region: region)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(AppReadability())
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(player.progress)
                .environmentObject(player.status)
                .environment(\.playerHandle, player)
                .environmentObject(playlistSuggestions)
                .environmentObject(openShare)
                .environmentObject(haptics)
                .environmentObject(cacheManager)
                .environmentObject(downloadObserver)
                .environmentObject(localSync)
                .environmentObject(socialCenter)
                .environmentObject(authManager)
                .environmentObject(cloudServices)
                .modifier(AppAccentTint())
                .onOpenURL { url in
                    if socialCenter.handle(url: url) {
                        return
                    }
                    if url.scheme?.lowercased() == OpenTuneDeepLink.scheme {
                        AppPlaybackBridge.shared.handle(url: url)
                    } else if url.isFileURL {
                        if openShare.open(file: url) { removeIfInInbox(url) }
                    } else if url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" {
                        openShare.present(.link(url.absoluteString))
                    }
                }
                .task {
                    localSync.start(
                        library: library,
                        player: player,
                        haptics: haptics,
                        openShareStorage: openShare.configuration.storage
                    )
                    await openShare.launch()
                    let social = socialCenter
                    // Hooks first: a session restored below must always reach Firebase, and
                    // `socialCenter.start()` is what configures Firebase for the whole app.
                    authManager.onFirebaseTokenExchange = { @MainActor idToken in
                        _ = try await social.ecosystem.authService.signInWithAuth0IDToken(idToken)
                    }
                    authManager.onSignOutCleanup = { @MainActor in
                        await social.ecosystem.handleLogout()
                    }
                    await socialCenter.start(localSync: localSync)
                    await authManager.restoreSession()
                    let cloud = cloudServices
                    let playlistSync = self.playlistSync
                    let playbackSync = self.playbackSync
                    let listeningSync = self.listeningSync
                    cloud.onReady = {
                        playbackSync.start()
                        listeningSync.start()
                    }
                    playbackSync.start()
                    listeningSync.start()
                    await cloud.attach(
                        authManager: authManager,
                        firebaseToken: { try await social.ecosystem.authService.freshIDToken() },
                        applier: PlaylistChangeApplier(library: library),
                        capture: { try await playlistSync.capture() }
                    )
                    await PendingTransferPickup.consumeNext(openShare: openShare)
                    cacheManager.scheduleStartupWarmup(library: library, player: player)
                    SpotlightIndexer.shared.indexLibrary(library)
                }
                .task(priority: .utility) {
                    await playlistSuggestions.prewarm()
                    await cacheManager.performMaintenance()
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        // A background transfer may have finished while the app
                        // was suspended; reconcile the daemon session with the
                        // job records (no-ops when nothing changed).
                        Task { await DownloadManager.primaryInstance()?.reconcileBackgroundSession() }
                        Task { await PendingTransferPickup.consumeNext(openShare: openShare) }
                        Task { await socialCenter.handleForeground() }
                        Task { await cloudServices.handleForeground() }
                        LyricsTranslationManager.shared.resumePendingPreparationIfNeeded()
                    case .background:
                        // Save the live position FIRST: flushPersistence only
                        // writes whatever was last scheduled, which used to
                        // be the position from track-load time.
                        player.saveSession()
                        player.flushListeningSessionIfIdle()
                        library.flushPersistence()
                        IntelligenceBootstrap.handleAppBackground()
                        ListeningStatisticsManager.shared.flush()
                        // Persist the learned RecommendationKit profile
                        // and models in one batched write on background.
                        Task { await UserMusicRecommendationManager.shared.flush() }
                        IntelligentDownloadCoordinator.shared.handleAppBackground()
                        openShare.scheduleBackgroundSync()
                        Task { await socialCenter.handleBackground() }
                        Task { await cloudServices.handleBackground() }
                        DownloadManager.scheduleBackgroundRefresh()
                        scheduleLyricsBackgroundRefresh()
                        if LyricsTranslationManager.shared.preparationSnapshot().pending > 0 {
                            LyricsTranslationManager.shared.scheduleLibraryTranslationBackgroundTask()
                        }
                        // Hand active + queued downloads to the daemon-owned
                        // background session so they keep transferring after
                        // suspension, screen lock, and (for in-flight tasks)
                        // termination. Foreground fetches would stall here.
                        Task { await DownloadManager.primaryInstance()?.handOffActiveDownloadsToBackgroundSession() }
                    default:
                        break
                    }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    SpotlightIndexer.shared.handleUserActivity(activity, player: player, library: library)
                }
                .onContinueUserActivity("com.opentune.ios.playing") { activity in
                    guard let videoId = activity.userInfo?["videoId"] as? String else { return }
                    if player.current?.videoId == videoId {
                        NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
                        return
                    }
                    if let existing = library.allLibrarySongs.first(where: { $0.videoId == videoId }) {
                        player.play([existing], source: .named(String(localized: "Handoff"), icon: "arrow.triangle.2.circlepath"))
                    } else if let title = activity.userInfo?["title"] as? String,
                              let artist = activity.userInfo?["artist"] as? String {
                        player.play([Song(videoId: videoId, title: title, artist: artist)], source: .named(String(localized: "Handoff"), icon: "arrow.triangle.2.circlepath"))
                    }
                    NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
                }
        }
    }
}

/// Minimal app delegate: only the background-URLSession entry point.
///
/// When a daemon-owned download finishes while the app is not running, the
/// system relaunches the app and calls this method *before* the SwiftUI scene
/// is ready. The completion handler is forwarded to `DownloadManager`, which
/// holds it until the session reports its events finished (or a 25s fallback
/// fires) — the handler must be called, or the system throttles future
/// background launches. This delegate does not own launch, URLs, or
/// notifications; those stay in the SwiftUI `App` body.
private final class BackgroundSessionCompletionBox: @unchecked Sendable {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
}

final class OpenTuneAppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var onAPNsDeviceToken: ((Data) -> Void)?

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        let box = BackgroundSessionCompletionBox(completionHandler)
        DownloadManager.handleBackgroundSessionEvents(identifier: identifier) {
            box.handler()
        }
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            Self.onAPNsDeviceToken?(deviceToken)
        }
    }
}

private func removeIfInInbox(_ url: URL) {
    guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
    let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.path
    if url.standardizedFileURL.path.hasPrefix(inbox + "/") { try? FileManager.default.removeItem(at: url) }
}

private final class LyricsBackgroundTaskBox: @unchecked Sendable {
    let task: BGProcessingTask
    init(_ task: BGProcessingTask) { self.task = task }
}

private func registerLyricsBackgroundRefresh(library: Library) {
    #if canImport(BackgroundTasks)
    BGTaskScheduler.shared.register(forTaskWithIdentifier: LyricsTranslationManager.backgroundTaskIdentifier, using: nil) { task in
        guard let processingTask = task as? BGProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        let box = LyricsBackgroundTaskBox(processingTask)
        processingTask.expirationHandler = {
            Task { LyricsTranslationManager.shared.cancelAllTranslations() }
        }
        Task { @MainActor in
            guard !ProcessInfo.processInfo.isLowPowerModeEnabled else {
                box.task.setTaskCompleted(success: true)
                return
            }
            var seen: Set<String> = []
            var songs: [(Song, LyricsTranslationPriority)] = []
            for downloaded in library.downloads.prefix(10) {
                seen.insert(downloaded.song.videoId)
                songs.append((downloaded.song, .downloaded))
            }
            for record in library.history.prefix(10) where !seen.contains(record.song.videoId) {
                songs.append((record.song, .recent))
            }
            let manager = LyricsTranslationManager.shared
            let target = manager.effectiveTargetLanguage()
            for (song, priority) in songs {
                if Task.isCancelled { break }
                await manager.requestTranslation(for: song, target: target, priority: priority)
            }
            box.task.setTaskCompleted(success: true)
            scheduleLyricsBackgroundRefresh()
        }
    }
    BGTaskScheduler.shared.register(forTaskWithIdentifier: LyricsTranslationManager.libraryTranslateBackgroundTaskIdentifier, using: nil) { task in
        guard let processingTask = task as? BGProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        let box = LyricsBackgroundTaskBox(processingTask)
        let workTask = Task { @MainActor in
            guard !ProcessInfo.processInfo.isLowPowerModeEnabled else {
                box.task.setTaskCompleted(success: true)
                return
            }
            let tiers = GlobalCacheManager.translationTiers(
                library: library,
                includeAllLibrarySongs: true
            )
            let manager = LyricsTranslationManager.shared
            await manager.runBackgroundLibraryTranslation(tiers)
            let cancelled = Task.isCancelled
            if manager.preparationSnapshot().pending > 0 {
                manager.scheduleLibraryTranslationBackgroundTask()
            }
            box.task.setTaskCompleted(success: !cancelled)
        }
        processingTask.expirationHandler = {
            workTask.cancel()
            Task { LyricsTranslationManager.shared.cancelAllTranslations() }
        }
    }
    scheduleLyricsBackgroundRefresh()
    #endif
}

private func scheduleLyricsBackgroundRefresh() {
    #if canImport(BackgroundTasks)
    guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
    let request = BGProcessingTaskRequest(identifier: LyricsTranslationManager.backgroundTaskIdentifier)
    request.requiresNetworkConnectivity = true
    request.requiresExternalPower = false
    request.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
    try? BGTaskScheduler.shared.submit(request)
    #endif
}
