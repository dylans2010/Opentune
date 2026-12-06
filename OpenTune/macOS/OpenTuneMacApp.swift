import OpenAuthKit
import OpenTuneCore
import SwiftUI

@main
struct OpenTuneMacApp: App {
    @StateObject private var authManager = OpenAuthManager()
    @StateObject private var library: MacLibrary
    @StateObject private var player: MacPlayer
    @StateObject private var settings: MacSettingsStore
    @StateObject private var syncManager: MacLocalSyncManager
    @StateObject private var socialCenter: MacSocialCenter
    @StateObject private var cloudServices: CloudAccountServices
    private let playlistSync: MacCloudPlaylistSync

    init() {
        let settingsStore = MacSettingsStore()
        let libraryStore = MacLibrary()
        let playerStore = MacPlayer(library: libraryStore, settings: settingsStore)
        let syncStore = MacLocalSyncManager(
            library: libraryStore,
            player: playerStore,
            settings: settingsStore
        )
        let socialStore = MacSocialCenter(
            library: libraryStore,
            player: playerStore,
            syncManager: syncStore
        )

        let cloud = CloudAccountServices(platform: .macOS)
        _cloudServices = StateObject(wrappedValue: cloud)
        playlistSync = MacCloudPlaylistSync(library: libraryStore, services: cloud)
        _settings = StateObject(wrappedValue: settingsStore)
        _library = StateObject(wrappedValue: libraryStore)
        _player = StateObject(wrappedValue: playerStore)
        _syncManager = StateObject(wrappedValue: syncStore)
        _socialCenter = StateObject(wrappedValue: socialStore)
    }

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .frame(minWidth: 960, minHeight: 620)
                .environmentObject(authManager)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(settings)
                .environmentObject(syncManager)
                .environmentObject(socialCenter)
                .environmentObject(cloudServices)
                .preferredColorScheme(settings.preferredColorScheme)
                .onAppear {
                    syncManager.start()
                }
                .task {
                    let social = socialCenter
                    // Install the Auth0 -> Firebase hooks before anything can restore a session,
                    // so a silently restored Auth0 login is always exchanged for a Firebase identity.
                    authManager.onFirebaseTokenExchange = { @MainActor idToken in
                        _ = try await social.ecosystem.authService.signInWithAuth0IDToken(idToken)
                    }
                    authManager.onSignOutCleanup = { @MainActor in
                        await social.ecosystem.handleLogout()
                    }
                    // Firebase is configured inside `start()`; awaiting it guarantees Auth0
                    // token exchange and Firestore never run against an unconfigured app.
                    await socialCenter.start()
                    await authManager.restoreSession()
                    let cloud = cloudServices
                    let playlistSync = self.playlistSync
                    let libraryStore = self.library
                    await cloud.attach(
                        authManager: authManager,
                        firebaseToken: { try await social.ecosystem.authService.freshIDToken() },
                        applier: MacPlaylistChangeApplier(library: libraryStore),
                        capture: { try await playlistSync.capture() }
                    )
                }
                .onOpenURL { url in
                    socialCenter.handleOpenURL(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1140, height: 740)
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Search") {
                    NotificationCenter.default.post(name: .openTuneMacFocusSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
            }

            CommandMenu("Playback") {
                Button(player.isPlaying ? "Pause" : "Play") {
                    player.toggle()
                }
                .keyboardShortcut(.space, modifiers: [])

                Divider()

                Button("Next Track") {
                    player.next()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)

                Button("Previous Track") {
                    player.previous()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)

                Divider()

                Button("Increase Volume") {
                    player.setVolume(min(1.0, player.volume + 0.08))
                }
                .keyboardShortcut(.upArrow, modifiers: .command)

                Button("Decrease Volume") {
                    player.setVolume(max(0.0, player.volume - 0.08))
                }
                .keyboardShortcut(.downArrow, modifiers: .command)
            }
        }

        Settings {
            MacSettingsView()
                .environmentObject(authManager)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(settings)
                .environmentObject(syncManager)
                .environmentObject(socialCenter)
                .environmentObject(cloudServices)
                .preferredColorScheme(settings.preferredColorScheme)
        }
    }
}
