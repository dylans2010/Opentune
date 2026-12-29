import SwiftUI
import WatchKit

@main
struct LWApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var coordinator = LWAppCoordinator.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LWRootView()
                .environmentObject(coordinator)
                .environmentObject(coordinator.playback)
                .environmentObject(coordinator.library)
                .environmentObject(coordinator.connection)
                .task {
                    coordinator.start()
                    LWBackgroundRefresh.scheduleNext()
                    #if DEBUG
                    // Automation hook for the simulator validation runs.
                    if ProcessInfo.processInfo.arguments.contains("-WSEStartStandalone") {
                        coordinator.startListeningStandalone()
                    }
                    // Simulator validation hook: wait for the synced library,
                    // then start real on-watch playback of the first song.
                    if ProcessInfo.processInfo.arguments.contains("-WSEPlayFirstSong") {
                        Task { @MainActor in
                            for _ in 0..<40 {
                                if let first = coordinator.library.tracks.first(where: { $0.track.isAvailableOffline })?.track
                                    ?? coordinator.library.tracks.first?.track {
                                    coordinator.playSong(songID: first.id)
                                    NSLog("WSE_TESTKIT standalonePlay song=%@", first.title)
                                    return
                                }
                                try? await Task.sleep(for: .seconds(1))
                            }
                        }
                    }
                    #endif
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        coordinator.handleAppForeground()
                    }
                }
        }
    }
}
