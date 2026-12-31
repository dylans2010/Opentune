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
                    // Simulator validation hook: exercise Server Stream search,
                    // stream resolution and playback on the watch itself.
                    if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-WSEServerStreamCheck"),
                       index + 1 < ProcessInfo.processInfo.arguments.count {
                        let query = ProcessInfo.processInfo.arguments[index + 1]
                        Task { @MainActor in
                            coordinator.startListeningStandalone()
                            NSLog("WSE_STREAM_CHECK state paired=%d mode=%@ server=%d",
                                  coordinator.isPaired ? 1 : 0,
                                  coordinator.playback.playbackMode.rawValue,
                                  coordinator.serverStreamEnabled ? 1 : 0)
                            if coordinator.isPaired {
                                coordinator.resetPairing()
                                NSLog("WSE_STREAM_CHECK resetPairing")
                            }
                            let results = await coordinator.searchServer(term: query)
                            NSLog("WSE_STREAM_CHECK search=%@ results=%d", query, results.count)
                            guard let first = results.first else {
                                NSLog("WSE_STREAM_CHECK noResults")
                                return
                            }
                            let resource = await coordinator.requestStreamResource(songID: first.id)
                            NSLog("WSE_STREAM_CHECK resolve song=%@ id=%@ ok=%d", first.track.title, first.id, resource == nil ? 0 : 1)
                            guard resource != nil else {
                                NSLog("WSE_STREAM_CHECK notice=%@", coordinator.playbackNotice ?? "nil")
                                return
                            }
                            coordinator.playSong(songID: first.id, queueIDs: results.map(\.id))
                            try? await Task.sleep(for: .seconds(8))
                            NSLog("WSE_STREAM_CHECK playing=%@ isPlaying=%d pos=%.1f notice=%@",
                                  coordinator.playback.currentTrack?.title ?? "nil",
                                  coordinator.playback.isPlaying ? 1 : 0,
                                  coordinator.playback.position,
                                  coordinator.playbackNotice ?? "nil")
                        }
                    }
                    // Simulator validation hook: wait for the synced library,
                    // then start real on-watch playback of the first song.
                    if ProcessInfo.processInfo.arguments.contains("-WSEPlayFirstSong") {
                        Task { @MainActor in
                            for _ in 0..<40 {
                                let preferred = coordinator.library.tracks.first(where: { $0.track.isAvailableOffline && $0.track.title.hasPrefix("Long") })?.track
                                if let first = preferred
                                    ?? coordinator.library.tracks.first(where: { $0.track.isAvailableOffline })?.track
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
                .onOpenURL { url in
                    coordinator.handleDeepLink(url)
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        coordinator.handleAppForeground()
                    }
                }
        }
    }
}
