import SwiftUI

@main
struct LWApp: App {
    @StateObject private var coordinator = LWAppCoordinator.shared

    var body: some Scene {
        WindowGroup {
            LWRootView()
                .environmentObject(coordinator)
                .environmentObject(coordinator.playback)
                .environmentObject(coordinator.library)
                .environmentObject(coordinator.sync)
                .environmentObject(coordinator.connection)
                .task {
                    coordinator.start()
                }
        }
    }
}
