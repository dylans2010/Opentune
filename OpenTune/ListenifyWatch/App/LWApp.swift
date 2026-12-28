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
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        coordinator.handleAppForeground()
                    }
                }
        }
    }
}
