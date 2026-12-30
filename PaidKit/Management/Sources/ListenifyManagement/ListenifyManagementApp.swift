import SwiftUI

@main
struct ListenifyManagementApp: App {
    @State private var auth = AdminAuthManager()
    @State private var model = ManagementModel()

    var body: some Scene {
        WindowGroup("Listenify Management") {
            ManagementRootView()
                .environment(auth)
                .environment(model)
                .frame(minWidth: 1080, minHeight: 680)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1320, height: 840)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh Section") {
                    Task { await model.refreshCurrentSection() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}
