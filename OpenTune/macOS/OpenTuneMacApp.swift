import AppKit
import OpenAuthKit
import OpenTuneCore
import SwiftUI

private let macMainWindowIdentifier = "listenify-main-window"

@MainActor
final class MacQuitConfirmationController: ObservableObject {
    static let shared = MacQuitConfirmationController()

    @Published var isPresented = false

    private var awaitingTerminationReply = false
    private var quitApproved = false
    private var fallbackAlertPresented = false

    func requestConfirmation() {
        guard !quitApproved else { return }
        guard presentSwiftUIConfirmationIfPossible() else {
            presentFallbackAlert()
            return
        }
    }

    func handleApplicationShouldTerminate() -> NSApplication.TerminateReply {
        if quitApproved { return .terminateNow }
        awaitingTerminationReply = true
        requestConfirmation()
        return .terminateLater
    }

    func confirmQuit() {
        quitApproved = true
        isPresented = false
        if awaitingTerminationReply {
            awaitingTerminationReply = false
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        } else {
            NSApplication.shared.terminate(nil)
        }
    }

    func cancelQuit() {
        guard !quitApproved else { return }
        isPresented = false
        if awaitingTerminationReply {
            awaitingTerminationReply = false
            NSApplication.shared.reply(toApplicationShouldTerminate: false)
        }
    }

    @discardableResult
    private func presentSwiftUIConfirmationIfPossible() -> Bool {
        guard let window = NSApplication.shared.windows.first(where: {
            $0.identifier?.rawValue == macMainWindowIdentifier && $0.isVisible
        }) else {
            return false
        }

        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
        isPresented = true
        return true
    }

    private func presentFallbackAlert() {
        guard !fallbackAlertPresented else { return }
        fallbackAlertPresented = true
        NSApplication.shared.activate()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "Quit Listenify?"
            alert.informativeText = "Your music will stop playing, and any active Listenify Connect or sharing sessions will end."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Quit Listenify")
            alert.addButton(withTitle: "Cancel")

            let response = alert.runModal()
            self.fallbackAlertPresented = false
            if response == .alertFirstButtonReturn {
                self.confirmQuit()
            } else {
                self.cancelQuit()
            }
        }
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MacQuitConfirmationController.shared.handleApplicationShouldTerminate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }
}

private struct MacMainWindowConfigurator: NSViewRepresentable {
    final class TrackerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.identifier = NSUserInterfaceItemIdentifier(macMainWindowIdentifier)
        }
    }

    func makeNSView(context: Context) -> TrackerView {
        TrackerView()
    }

    func updateNSView(_ nsView: TrackerView, context: Context) {
        nsView.window?.identifier = NSUserInterfaceItemIdentifier(macMainWindowIdentifier)
    }
}

@main
struct OpenTuneMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate

    @StateObject private var authManager = OpenAuthManager()
    @StateObject private var library: MacLibrary
    @StateObject private var player: MacPlayer
    @StateObject private var settings: MacSettingsStore
    @StateObject private var syncManager: MacLocalSyncManager
    @StateObject private var socialCenter: MacSocialCenter
    @StateObject private var cloudServices: CloudAccountServices
    @StateObject private var quitConfirmation = MacQuitConfirmationController.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @AppStorage(MacHelpTopic.storageKey) private var helpTopic = MacHelpTopic.gettingStarted.rawValue
    private let playlistSync: MacCloudPlaylistSync

    init() {
        FeatureFlags.startRemoteUpdates()
        let settingsStore = MacSettingsStore()
        let libraryStore = MacLibrary()
        MacSearchKitHost.start(library: libraryStore)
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
                    let songworkLibrary = library
                    Task(priority: .utility) { await songworkLibrary.songworkFetchElement() }
                    let social = socialCenter
                    authManager.onFirebaseTokenExchange = { @MainActor idToken in
                        _ = try await social.ecosystem.authService.signInWithAuth0IDToken(idToken)
                    }
                    authManager.onSignOutCleanup = { @MainActor in
                        await social.ecosystem.handleLogout()
                    }
                    await socialCenter.start()
                    await authManager.restoreSession()
                    let cloud = cloudServices
                    let playlistSync = self.playlistSync
                    let libraryStore = self.library
                    cloud.attach(
                        authManager: authManager,
                        firebaseToken: { try await social.ecosystem.authService.freshIDToken() },
                        applier: MacPlaylistChangeApplier(library: libraryStore),
                        capture: { try await playlistSync.capture() }
                    )
                }
                .onOpenURL { url in
                    socialCenter.handleOpenURL(url)
                }
                .background {
                    MacMainWindowConfigurator()
                }
                .alert("Quit Listenify?", isPresented: $quitConfirmation.isPresented) {
                    Button("Quit Listenify") {
                        quitConfirmation.confirmQuit()
                    }
                    Button("Cancel", role: .cancel) {
                        quitConfirmation.cancelQuit()
                    }
                } message: {
                    Text("Your music will stop playing, and any active Listenify Connect or sharing sessions will end.")
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1140, height: 740)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("Quit Listenify") {
                    quitConfirmation.requestConfirmation()
                }
                .keyboardShortcut("q", modifiers: .command)
            }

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

            CommandGroup(before: .windowList) {
                Button("Now Playing") {
                    openWindow(id: "now-playing")
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandGroup(replacing: .help) {
                Button("Listenify Help") {
                    helpTopic = MacHelpTopic.gettingStarted.rawValue
                    openWindow(id: "help")
                }
                .keyboardShortcut("?", modifiers: .command)

                Button("Keyboard Shortcuts") {
                    helpTopic = MacHelpTopic.shortcuts.rawValue
                    openWindow(id: "help")
                }
                .keyboardShortcut("/", modifiers: .command)

                Divider()

                Button("Listenify on GitHub") {
                    openURL(Branding.repositoryURL)
                }
            }
        }

        Window("Now Playing", id: "now-playing") {
            MacPlayerView()
                .environmentObject(authManager)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(settings)
                .environmentObject(syncManager)
                .environmentObject(socialCenter)
                .environmentObject(cloudServices)
                .preferredColorScheme(settings.preferredColorScheme)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .defaultPosition(.center)
        .defaultSize(width: 980, height: 680)
        .defaultLaunchBehavior(.suppressed)

        Window("Listenify Help", id: "help") {
            MacHelpView()
                .preferredColorScheme(settings.preferredColorScheme)
        }
        .defaultPosition(.center)
        .defaultSize(width: 760, height: 540)
        .defaultLaunchBehavior(.suppressed)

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
