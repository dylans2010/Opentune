import AppIntents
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
    @StateObject private var localization = ListenifyLocalizationManager.shared
    @State private var showLaunchSplash = true
    private let playlistSync: CloudPlaylistSync
    private let playbackSync: CloudPlaybackSync
    private let listeningSync: CloudListeningSync
    @Environment(\.scenePhase) private var scenePhase

    init() {
        AppCrashController.shared.start()
        // Restore the persisted Sing backend before any Sing manager can run.
        SingEngineIsolationController.shared.restoreAtLaunch()
        ListenifyLocalizationManager.shared.applyStoredPreference()
        FeatureFlags.startRemoteUpdates()
        MusicBrainzRuntime.shared.start()
        AppPerformanceIntegration.bootstrap()
        DownloadManager.registerBackgroundTasks()
        MetricKitSubscriber.shared.start()
        UserDefaults.standard.register(defaults: [
            "appearance.colorScheme": "system",
            "appearance.font": "system",
            "appearance.weight": "regular",
        ])
        AppearanceStore.migrateLegacyThemeMode()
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
        // Background App Intents can execute before SwiftUI ever appears. Restore
        // the persisted queue here so transport shortcuts act on the real session
        // instead of seeing an empty cold-start player.
        player.restoreSession()
        AppPlaybackBridge.shared.register(player: player, library: library)
        AdKitListenifyBridge.shared.start(player: player, library: library)
        LyricsLiveActivityController.shared.attach(player: player)
        let siriManager = SiriManager(player: player, library: library)
        siriManager.social = social
        AppDependencyManager.shared.add(dependency: siriManager)
        SCSystemControlsManager.shared.attach(player: player, library: library, siri: siriManager)
        translateLyricsWithModelV2.configure(library: library, player: player)
        translateLyricsWithModelV2.startTranslating()
        IntelligenceBootstrap.start(library: library, player: player)
        if !AppPerformanceSystem.shared.startup.isSafeMode {
            Task(priority: .utility) { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                await AudioExperienceService.shared.start()
            }
        }
        RecommendationsCoordinator.shared.start(library: library)
        AudioBootstrap.start(library: library, player: player)
        ListeningStatisticsManager.shared.start(library: library)
        IntelligentDownloadCoordinator.shared.start(library: library)
        SearchKitHost.start(library: library, player: player)
        // Subscribes to the listening bus and starts the local intelligence
        // store; heavy work stays deferred through BackgroundWorkCoordinator.
        MusicIntelligenceRuntime.shared.start(library: library, player: player)
        BackgroundTaskManager.shared.start(library: library, player: player)
        UIConversationContextManager.shared.start()
        let defaults = UserDefaults.standard
        let lang = defaults.string(forKey: "general.language") ?? Locale.current.language.languageCode?.identifier ?? "en"
        let region = defaults.string(forKey: "general.region") ?? Locale.current.region?.identifier ?? "US"
        Task {
            await Innertube.shared.setLocale(language: lang, region: region)
        }
        AppPerformanceIntegration.attach(library: library, player: player)
        registerDeferredStartup(library: library, player: player, suggestions: suggestions)
        AppPerformanceSystem.shared.startup.markEssentialComplete()
        #if DEBUG
        // Simulator validation hook: `-WSETestFixture` inserts the fixture
        // playlist through the real library, starts the watch engine and
        // prints a fresh pairing code for the automated run.
        if ProcessInfo.processInfo.arguments.contains("-WSETestFixture") {
            let args = ProcessInfo.processInfo.arguments
            var bigCount: Int?
            if let index = args.firstIndex(of: "-WSEFixtureSongs"), index + 1 < args.count {
                bigCount = Int(args[index + 1])
            }
            Task { @MainActor in
                if args.contains("-WSERealSongs") {
                    let result = await WatchSyncTestKit.insertRealPlaylists(into: library)
                    LCWIntegrationCenter.shared.start(library: library)
                    let code = WSEEngineCoordinator.shared.generatePairingCode()
                    NSLog("WSE_TESTKIT real inserted=\(result.songs) playlists=\(result.playlists) pairingCode=\(code)")
                    if args.contains("-WSEOpenPairing") {
                        SiriNavigator.shared.open(tab: .home, [.settings(.deviceSync)])
                        NotificationCenter.default.post(name: .wseOpenPairing, object: nil)
                    }
                    return
                }
                let inserted: Int
                if let bigCount {
                    inserted = WatchSyncTestKit.insertBigFixture(into: library, songCount: bigCount)
                } else {
                    inserted = WatchSyncTestKit.insertFixture(into: library)
                }
                LCWIntegrationCenter.shared.start(library: library)
                let code = WSEEngineCoordinator.shared.generatePairingCode()
                NSLog("WSE_TESTKIT inserted=\(inserted) pairingCode=\(code)")
                if args.contains("-WSEOpenPairing") {
                    SiriNavigator.shared.open(tab: .home, [.settings(.deviceSync)])
                }
            }
        }
        #endif
    }

    private func registerDeferredStartup(library: Library, player: Player, suggestions: PlaylistSuggestionStore) {
        let system = AppPerformanceSystem.shared
        let startup = system.startup
        startup.register("playlist.suggestions.cache", stage: .firstUsableInterface, optional: false) {
            await suggestions.loadCachedEntries()
        }
        startup.register("cache.warmup", stage: .deferred) {
            GlobalCacheManager.shared.scheduleStartupWarmup(library: library, player: player)
        }
        startup.register("playlist.suggestions", stage: .deferred, dependsOn: ["cache.warmup"]) {
            await suggestions.prewarm()
        }
        startup.register("spotlight.index", stage: .opportunistic) {
            SpotlightIndexer.shared.indexLibrary(library)
        }
        startup.register("cache.maintenance", stage: .opportunistic) {
            await GlobalCacheManager.shared.performMaintenance()
        }
        startup.register("storage.temporary-cleanup", stage: .opportunistic, dependsOn: ["cache.maintenance"]) {
            let result = await system.storage.cleanAbandonedTemporaryFiles()
            if result.removedFiles > 0 {
                system.diagnostics.log(.storage, "removed \(result.removedFiles) abandoned temporary items (\(result.reclaimedBytes / 1_048_576) MB)")
            }
            await system.storage.refresh()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .background(UserInteractionObserver())
                .renderingPolicy(from: AppPerformanceSystem.shared.rendering)
                .onAppear {
                    Task { @MainActor in
                        await Task.yield()
                        AppPerformanceIntegration.firstFrameDidRender()
                    }
                }
                .modifier(AppReadability())
                .environment(\.locale, localization.locale)
                .environment(\.layoutDirection, localization.layoutDirection)
                .environmentObject(localization)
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
                .styleKitEnvironment()
                .onOpenURL { url in
                    if url.scheme == "opentune", url.host == "song-to-note" {
                        if FeatureFlags.isEnabled(FeatureFlags.songToNote) { SiriNavigator.shared.present(.stn) }
                        return
                    }
                    if authManager.isAuthenticated, socialCenter.handle(url: url) {
                        return
                    }
                    if url.scheme?.lowercased() == OpenTuneDeepLink.scheme {
                        AppPlaybackBridge.shared.handle(url: url)
                    } else if url.isFileURL {
                        if url.pathExtension.lowercased() == "listenifystyle",
                           FeatureFlags.isEnabled(FeatureFlags.stylesConfig) {
                            Task { @MainActor in
                                do {
                                    _ = try SKImportExportEngine.shared.importStyle(from: url)
                                    SKHapticsEngine.shared.notification(.success)
                                } catch {
                                    SKHapticsEngine.shared.notification(.error)
                                    OpenTuneLog.ui.error("StyleKit import failed: \(error.localizedDescription)")
                                }
                                removeIfInInbox(url)
                            }
                        } else if openShare.open(file: url) {
                            removeIfInInbox(url)
                        }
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
                    LCWIntegrationCenter.shared.start(library: library)
                    await openShare.launch()
                    let social = socialCenter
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
                    cloud.attach(
                        authManager: authManager,
                        firebaseToken: { try await social.ecosystem.authService.freshIDToken() },
                        applier: PlaylistChangeApplier(library: library),
                        capture: { try await playlistSync.capture() }
                    )
                    await PendingTransferPickup.consumeNext(openShare: openShare)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        Task { await FeatureFlags.refreshRemoteFlags() }
                        Task { await DownloadManager.primaryInstance()?.reconcileBackgroundSession() }
                        Task { await PendingTransferPickup.consumeNext(openShare: openShare) }
                        Task { await socialCenter.handleForeground() }
                        Task { await cloudServices.handleForeground() }
                        LyricsTranslationManager.shared.resumePendingPreparationIfNeeded()
                        // The "Launch Player when Launched" setting is the
                        // single source of truth for automatic presentation —
                        // playback restore never reopens the player on its own.
                        if UserDefaults.standard.object(forKey: "general.launchPlayerOnLaunch") as? Bool ?? true,
                           player.hasPublishedNowPlayingSession,
                           !PlayerTransitionCoordinator.shared.isPresented {
                            NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
                        }
                    case .background:
                        CleanMusicEngine.shared.handleAppBackground()
                        player.saveSession()
                        player.flushListeningSessionIfIdle()
                        library.flushPersistence()
                        IntelligenceBootstrap.handleAppBackground()
                        ListeningStatisticsManager.shared.flush()
                        IntelligentDownloadCoordinator.shared.handleAppBackground()
                        openShare.scheduleBackgroundSync()
                        DownloadManager.scheduleBackgroundRefresh()
                        BackgroundTaskManager.shared.handleAppBackground()
                        scheduleLyricsBackgroundRefresh()
                        if LibraryTranslationRun.shared.mode != .continued,
                           LyricsTranslationManager.shared.preparationSnapshot().pending > 0 {
                            LyricsTranslationManager.shared.scheduleLibraryTranslationBackgroundTask()
                        }
                        let social = socialCenter
                        let cloud = cloudServices
                        AppPerformanceIntegration.applicationDidEnterBackground(isPlaying: player.isPlaying) {
                            await DownloadManager.primaryInstance()?.handOffActiveDownloadsToBackgroundSession()
                            await UserMusicRecommendationManager.shared.flush()
                            await SearchKit.shared.applicationDidEnterBackground()
                            await social.handleBackground()
                            await cloud.handleBackground()
                        }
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
                .overlay {
                    if showLaunchSplash {
                        LaunchSplashView {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                showLaunchSplash = false
                            }
                        }
                        .transition(.opacity)
                    }
                }
        }
    }
}

private final class BackgroundSessionCompletionBox: @unchecked Sendable {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
}

final class OpenTuneAppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var onAPNsDeviceToken: ((Data) -> Void)?

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { OrientationController.mask }
    }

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
            let manager = LyricsTranslationManager.shared
            if !manager.isUserInitiatedRunActive { manager.cancelAllTranslations() }
        }
        Task { @MainActor in
            guard BackgroundTaskPolicy.isEnabled,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled,
                  !LyricsTranslationManager.shared.isUserInitiatedRunActive,
                  LyricsTranslationManager.shared.isAutomaticTranslationEnabled else {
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
            for (song, priority) in songs {
                if Task.isCancelled { break }
                await manager.requestTranslation(for: song, priority: priority)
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
            guard BackgroundTaskPolicy.isEnabled,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled else {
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
            Task { @MainActor in
                if LibraryTranslationRun.shared.mode == .idle {
                    LyricsTranslationManager.shared.cancelAllTranslations()
                }
            }
        }
    }
    scheduleLyricsBackgroundRefresh()
    #endif
}

private func scheduleLyricsBackgroundRefresh() {
    #if canImport(BackgroundTasks)
    guard BackgroundTaskPolicy.isEnabled,
          !ProcessInfo.processInfo.isLowPowerModeEnabled,
          LyricsTranslationManager.shared.isAutomaticTranslationEnabled else { return }
    let request = BGProcessingTaskRequest(identifier: LyricsTranslationManager.backgroundTaskIdentifier)
    request.requiresNetworkConnectivity = true
    request.requiresExternalPower = true
    request.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
    try? BGTaskScheduler.shared.submit(request)
    #endif
}
