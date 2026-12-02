import OpenTuneCore
import SwiftUI

@main
struct OpenTuneMacApp: App {
    @StateObject private var library: MacLibrary
    @StateObject private var player: MacPlayer
    @StateObject private var settings: MacSettingsStore
    @StateObject private var syncManager: MacLocalSyncManager

    init() {
        let settingsStore = MacSettingsStore()
        let libraryStore = MacLibrary()
        let playerStore = MacPlayer(library: libraryStore, settings: settingsStore)
        let syncStore = MacLocalSyncManager(
            library: libraryStore,
            player: playerStore,
            settings: settingsStore
        )

        _settings = StateObject(wrappedValue: settingsStore)
        _library = StateObject(wrappedValue: libraryStore)
        _player = StateObject(wrappedValue: playerStore)
        _syncManager = StateObject(wrappedValue: syncStore)
    }

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .frame(minWidth: 960, minHeight: 620)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(settings)
                .environmentObject(syncManager)
                .preferredColorScheme(settings.preferredColorScheme)
                .onAppear {
                    syncManager.start()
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
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(settings)
                .environmentObject(syncManager)
                .preferredColorScheme(settings.preferredColorScheme)
        }
    }
}
