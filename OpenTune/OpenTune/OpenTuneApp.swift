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
        AppPerformanceIntegration.bootstrap()
        DownloadManager.registerBackgroundTasks()
        IntelligenceBootstrap.registerBackgroundTasks()
        BackgroundTaskManager.shared.registerBackgroundTasks()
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
        WSESyncScheduler.shared.register()
        WLREBackgroundScheduler.shared.register()
        // Background App Intents can execute before SwiftUI ever appears. Restore
        // the persisted queue here so transport shortcuts act on the real session
        // instead of seeing an empty cold-start player.
        player.restoreSession()
        AppPlaybackBridge.shared.register(player: player, library: library)
        // Activate WatchConnectivity at launch, even when iOS wakes the app in
        // the background to serve a stream request from the paired Watch.
        LCWIntegrationCenter.shared.start(library: library)
        // Create Watch Face rides on the existing WatchConnectivity session.
        WFKAppIntegration.bootstrap(library: library, player: player)
        AdKitListenifyBridge.shared.start(player: player, library: library)
        LyricsLiveActivityController.shared.attach(player: player)
        LockScreenLyricsManager.shared.attach(player: player)
        let siriManager = SiriManager(player: player, library: library)
        siriManager.social = social
        AppDependencyManager.shared.add(dependency: siriManager)
        SCSystemControlsManager.shared.attach(player: player, library: library, siri: siriManager)
        translateLyricsWithModelV2.configure(library: library, player: player)
        translateLyricsWithModelV2.startTranslating()
        if !AppPerformanceSystem.shared.startup.isSafeMode {
            Task(priority: .utility) { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                await AudioExperienceService.shared.start()
            }
        }
        // Keep first launch light: start non-essential services after the first
        // frame so the app never blocks the main thread at startup.
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(450))
            MusicBrainzRuntime.shared.start()
            IntelligenceBootstrap.start(library: library, player: player)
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
        }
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
        // Simulator validation hook: import a local audio file through the
        // real library import path, then ask the watch engine to sync it. Used
        // to test stand-alone playback on the watch.
        let launchArgs = ProcessInfo.processInfo.arguments
        if launchArgs.contains("-LockScreenLyricsDemo"),
           let index = launchArgs.firstIndex(of: "-LockScreenLyricsDemoAudio"),
           index + 1 < launchArgs.count {
            let audioPath = launchArgs[index + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                LockScreenLyricsManager.shared.setEnabled(true)
                if let demo = try? await library.importLocalAudio(from: URL(fileURLWithPath: audioPath)) {
                    let seeded = Lyrics.synced([
                        LyricLine(startMs: 0, endMs: 5_000, text: "Listenify Lock Screen demo"),
                        LyricLine(startMs: 5_000, endMs: 10_000, text: "Lyrics in the system player"),
                        LyricLine(startMs: 10_000, endMs: 15_000, text: "The artist name becomes the line"),
                        LyricLine(startMs: 15_000, endMs: 20_000, text: "And it updates as the song goes"),
                        LyricLine(startMs: 20_000, endMs: 25_000, text: "Line five is playing now"),
                        LyricLine(startMs: 25_000, endMs: 30_000, text: "Line six keeps the lock screen live"),
                        LyricLine(startMs: 30_000, endMs: 35_000, text: "Line seven follows the music"),
                        LyricLine(startMs: 35_000, endMs: 40_000, text: "Line eight ends the demo"),
                    ], source: "Demo")
                    await LyricsCache.shared.set(seeded, for: demo.videoId)
                    player.play([demo], source: .named("Lock Screen Lyrics Demo", icon: "lock"))
                    try? await Task.sleep(for: .seconds(2))
                    NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
                }
            }
        }
        if launchArgs.contains("-OpenAppFeaturesDemo") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                PlayerTransitionCoordinator.shared.dismissImmediately()
                SiriNavigator.shared.open(tab: .home, [.settings(.lyrics)])
            }
        }
        // Simulator validation hook: suppress "What's New" sheets that would
        // otherwise cover the pairing screen during the automated run.
        if launchArgs.contains("-WSESkipWhatsNew") {
            UserDefaults.standard.set([
                "search-rebuilt-2", "now-playing-3", "lyrics-explain-2", "app-icons-2",
                "sound-quality-1", "performance-1", "rewind-2", "library-welcome-1",
                "dj-welcome-1", "sing-welcome-1", "video-sing-1", "radio-welcome-1",
                "social-welcome-1", "automix-welcome-1", "transfer-welcome-1", "settings-welcome-1",
            ], forKey: "whatsNew.seenAnnouncements")
        }
        if launchArgs.contains("-WSEUnpair") {
            WSEEngineCoordinator.shared.unpair()
            NSLog("WSE_TESTKIT unpairRequested")
        }
        if launchArgs.contains("-WSEOpenConnect") {
            Task { @MainActor in
                // Close any restored Now Playing cover so Listenify Connect is
                // visible when the pairing screen finishes.
                try? await Task.sleep(for: .seconds(1.5))
                PlayerTransitionCoordinator.shared.dismissImmediately()
                SiriNavigator.shared.open(tab: .home, [.settings(.deviceSync)])
                try? await Task.sleep(for: .seconds(1.2))
                PlayerTransitionCoordinator.shared.dismissImmediately()
            }
        }
        if let renameIndex = launchArgs.firstIndex(of: "-WSERenamePlaylistDemo"), renameIndex + 1 < launchArgs.count {
            let newName = launchArgs[renameIndex + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                if let playlist = library.playlists.first {
                    library.renamePlaylist(playlist.id, to: newName)
                    NSLog("WSE_TESTKIT iphoneRenamed id=%@ name=%@", playlist.id, newName)
                    try? await Task.sleep(for: .seconds(2))
                    WSEEngineCoordinator.shared.scheduledBackgroundSync()
                }
            }
        }
        if launchArgs.contains("-WSEStreamFromIPhone") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                WSEEngineCoordinator.shared.updatePreferences { preferences in
                    preferences.automatic.downloadNewEligibleMusic = false
                    preferences.playbackMode = .companion
                    preferences.syncedTrackIDs = []
                }
                NSLog("WSE_TESTKIT streamFromIPhone")
            }
        }
        if launchArgs.contains("-WSEStreamOff") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                WSEEngineCoordinator.shared.updatePreferences { preferences in
                    preferences.automatic.downloadNewEligibleMusic = true
                    preferences.playbackMode = .independent
                }
                NSLog("WSE_TESTKIT streamOff")
            }
        }
        if let importIndex = launchArgs.firstIndex(of: "-WSEImportLocalAudio"), importIndex + 1 < launchArgs.count {
            let importPath = launchArgs[importIndex + 1]
            Task { @MainActor in
                do {
                    let song = try await library.importLocalAudio(from: URL(fileURLWithPath: importPath))
                    NSLog("WSE_TESTKIT importedLocal=\(song.videoId) title=\(song.title)")
                    LCWIntegrationCenter.shared.start(library: library)
                    WSEEngineCoordinator.shared.syncNow()
                } catch {
                    NSLog("WSE_TESTKIT importedLocalFailed=%@", error.localizedDescription)
                }
            }
        }
        // Simulator validation hook: import every audio file in a folder
        // through the real import path, then start watch replication.
        if let dirIndex = launchArgs.firstIndex(of: "-WSEImportLocalAudioDir"), dirIndex + 1 < launchArgs.count {
            let importDir = launchArgs[dirIndex + 1]
            Task { @MainActor in
                let dirURL = URL(fileURLWithPath: importDir)
                let urls = (try? FileManager.default.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil)) ?? []
                let audio = urls
                    .filter { ["m4a", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf"].contains($0.pathExtension.lowercased()) }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                var imported = 0
                for url in audio {
                    do {
                        _ = try await library.importLocalAudio(from: url)
                        imported += 1
                    } catch {
                        NSLog("WSE_TESTKIT importDirFailed=%@ error=%@", url.lastPathComponent, error.localizedDescription)
                    }
                }
                NSLog("WSE_TESTKIT importedDir count=%d", imported)
                LCWIntegrationCenter.shared.start(library: library)
                WSEEngineCoordinator.shared.syncNow()
            }
        }
        // Simulator validation hook: turn on Download to Watch through the
        // same preference and replication engine the UI toggle uses.
        if launchArgs.contains("-WSEEnableDownloadToWatch") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                WSEEngineCoordinator.shared.updatePreferences { preferences in
                    preferences.playbackMode = .independent
                    preferences.automatic.downloadFullLibrary = true
                    preferences.automatic.downloadNewEligibleMusic = true
                }
                let watchLibrary = WLRECoordinator.shared
                watchLibrary.start(library: library)
                watchLibrary.setAutomaticDownloadEnabled(true)
                watchLibrary.downloadNow()
                NSLog("WSE_TESTKIT downloadToWatch=1")
            }
        }
        // Simulator validation hook: open Manage Watch to see the live card.
        if launchArgs.contains("-WSEOpenManageWatch") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                PlayerTransitionCoordinator.shared.dismissImmediately()
                SiriNavigator.shared.open(tab: .home, [.settings(.deviceSync)])
                try? await Task.sleep(for: .seconds(2))
                NotificationCenter.default.post(name: .wseOpenManageWatch, object: nil)
            }
        }
        // Simulator validation hook: play a local song and open Now Playing
        // so the Apple Watch playback indicator can be checked on iPhone.
        if launchArgs.contains("-WSEOpenNowPlaying") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                if let song = library.allLibrarySongs.first(where: { $0.isLocalTrack }) ?? library.allLibrarySongs.first {
                    player.play([song], source: .named("Library", icon: "music.note"))
                    // Pause again: phone playback must not take over from music
                    // that is playing on the Apple Watch.
                    try? await Task.sleep(for: .seconds(1))
                    player.pause()
                }
                try? await Task.sleep(for: .seconds(1))
                NotificationCenter.default.post(name: .openTuneShowNowPlaying, object: nil)
            }
        }
        // Simulator validation hook: `-WSEPrepareLibraryTestContent` favorites
        // saved songs and creates a playlist through the real library API so
        // the sync test covers favorites and playlists too.
        if launchArgs.contains("-WSEPrepareLibraryTestContent") {
            Task { @MainActor in
                let songs = library.savedSongs
                for song in songs.prefix(2) where !library.isLiked(song) {
                    library.toggleLike(song)
                }
                if !library.playlists.contains(where: { $0.name == "Search Mix" }), !songs.isEmpty {
                    _ = library.createPlaylist("Search Mix", description: "Songs added from Search", songs: songs)
                }
                NSLog("WSE_TESTKIT prepared liked=%d playlists=%d", library.liked.count, library.playlists.count)
                LCWIntegrationCenter.shared.start(library: library)
                WSEEngineCoordinator.shared.syncNow()
            }
        }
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
        if launchArgs.contains("-WSEPlayBenchmark") {
            let playSongs = ["dQw4w9WgXcQ", "JGwWNGJdvx8", "kJQP7kiw5Fk"]
            Task { @MainActor in
                var rows: [[String: Any]] = []
                for (index, videoId) in playSongs.enumerated() {
                    let song = Song(videoId: videoId, title: "Play Test \(index + 1)", artist: "Test")
                    let start = Date()
                    player.play([song], source: .named("Search", icon: "magnifyingglass"))
                    var startedMs = -1
                    var bufferedMs = -1
                    while Date().timeIntervalSince(start) < 12 {
                        if startedMs < 0, player.current?.videoId == videoId, player.position > 0.05 {
                            startedMs = Int(Date().timeIntervalSince(start) * 1000)
                        }
                        if startedMs >= 0, !player.isBuffering {
                            bufferedMs = Int(Date().timeIntervalSince(start) * 1000)
                            break
                        }
                        if player.error != nil { break }
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                    rows.append([
                        "song": videoId,
                        "startedMs": startedMs,
                        "bufferedMs": bufferedMs,
                        "position": player.position,
                        "error": player.error ?? ""
                    ])
                    NSLog("WSE_PLAYBENCH song=%@ startedMs=%d bufferedMs=%d error=%@", videoId, startedMs, bufferedMs, player.error ?? "-")
                    player.pause()
                    try? await Task.sleep(for: .milliseconds(700))
                }
                let data = (try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8)
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                let url = (docs ?? FileManager.default.temporaryDirectory).appendingPathComponent("playBenchmark.json")
                try? data.write(to: url, options: .atomic)
                NSLog("WSE_PLAYBENCH_DONE count=%d path=%@", rows.count, url.path)
            }
        }
        if launchArgs.contains("-WSEStreamBenchmark") {
            let benchmarkSongs = ["dQw4w9WgXcQ", "JGwWNGJdvx8", "kJQP7kiw5Fk", "OPf0YbXqDm0", "RgKAFK5djSk", "fJ9rUzIMcZQ"]
            Task(priority: .userInitiated) {
                let rows = await Innertube.shared.benchmarkPlayerClients(videoIds: benchmarkSongs)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = (try? encoder.encode(rows)) ?? Data("[]".utf8)
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                let url = (docs ?? FileManager.default.temporaryDirectory).appendingPathComponent("streamBenchmark.json")
                try? data.write(to: url, options: .atomic)
                for row in rows {
                    NSLog("WSE_STREAMBENCH client=%@ song=%@ post=%.0f status=%@ probe=%.0f probeResult=%@ chunk=%.0f total=%.0f error=%@", row.client, row.song, row.postMs ?? -1, row.postStatus ?? "-", row.probeMs ?? -1, row.probeResult.map { $0 ? "true" : "false" } ?? "-", row.firstChunkMs ?? -1, row.totalMs, row.error ?? "-")
                }
                NSLog("WSE_STREAMBENCH_DONE count=%d path=%@", rows.count, url.path)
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
                    // Create Watch Face deep links. When the feature flag is off
                    // this still returns true after blocking entry, so a
                    // watch-face link never opens another Listenify screen.
                    if WFKAppIntegration.handleDeepLink(url) {
                        return
                    }
                    if url.scheme?.lowercased() == "listenify", url.host?.lowercased() == "patreon" {
                        Task { @MainActor in
                            await PKManager.shared.handlePatreonCallback(url: url)
                        }
                        return
                    }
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
                        } else if ["listenifyface", "watchface"].contains(url.pathExtension.lowercased()) {
                            WFKAppIntegration.shared.handleIncomingFile(url)
                            removeIfInInbox(url)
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
                    let songworkLibrary = library
                    Task(priority: .utility) { await songworkLibrary.songworkFetchElement() }
                    await openShare.launch()
                    let social = socialCenter
                    let auth = authManager
                    PKManager.shared.configure(
                        accountIDProvider: { auth.currentUser?.id },
                        tokenProvider: { try await auth.freshIDToken() }
                    )
                    PKManager.shared.start()
                    authManager.onFirebaseTokenExchange = { @MainActor idToken in
                        _ = try await social.ecosystem.authService.signInWithAuth0IDToken(idToken)
                    }
                    authManager.onSignOutCleanup = { @MainActor in
                        PKManager.shared.handleSignOut()
                        await social.ecosystem.handleLogout()
                    }
                    await socialCenter.start(localSync: localSync)
                    await authManager.restoreSession()
                    PKManager.shared.accountDidChange(accountID: authManager.currentUser?.id)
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
                .onChange(of: authManager.currentUser?.id) { _, accountID in
                    PKManager.shared.accountDidChange(accountID: accountID)
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        PKManager.shared.handleForeground()
                        WSESyncScheduler.shared.scheduleNextIfNeeded()
                        WSEEngineCoordinator.shared.syncToAvailableWatches()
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
                        WSESyncScheduler.shared.scheduleNextIfNeeded()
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
