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
                    // Simulator validation hook: large library timing run.
                    if ProcessInfo.processInfo.arguments.contains("-WSELargeTiming") {
                        let args = ProcessInfo.processInfo.arguments
                        var wanted = 20
                        if let index = args.firstIndex(of: "-WSELargeTimingCount"), index + 1 < args.count, let value = Int(args[index + 1]) {
                            wanted = max(1, value)
                        }
                        Task { @MainActor in
                            let hookStarted = Date()
                            var firstPageMs: Double?
                            var firstPageCount = 0
                            var firstPageIncomplete = false
                            for _ in 0..<300 {
                                if !coordinator.library.tracks.isEmpty { break }
                                try? await Task.sleep(for: .seconds(0.05))
                            }
                            firstPageMs = Date().timeIntervalSince(hookStarted) * 1000
                            firstPageCount = coordinator.library.tracks.count
                            firstPageIncomplete = coordinator.engine.isPagedSyncIncomplete
                            NSLog("WSE_LARGE firstPage ms=%.0f count=%d incomplete=%d", firstPageMs ?? -1, firstPageCount, firstPageIncomplete ? 1 : 0)
                            var results: [[String: Any]] = []
                            var used = Set<String>()
                            for index in 0..<wanted {
                                let tracks = coordinator.library.tracks
                                guard !tracks.isEmpty else { break }
                                var picked: LCWLibraryTrack?
                                if let fresh = tracks.last(where: { !used.contains($0.track.id) }) {
                                    picked = fresh
                                } else {
                                    picked = tracks[(index * 7) % tracks.count]
                                }
                                guard let song = picked else { break }
                                let songID = song.track.id
                                used.insert(songID)
                                let incompleteAtStart = coordinator.engine.isPagedSyncIncomplete
                                let libraryCountAtStart = tracks.count
                                let ids = tracks.map { $0.track.id }
                                let start = Date()
                                coordinator.playSong(songID: songID, queueIDs: ids)
                                var startMs: Double?
                                var audioMs: Double?
                                var local = false
                                var notice = ""
                                while Date().timeIntervalSince(start) < 4.0 {
                                    if coordinator.playback.engine.currentItem?.songID == songID,
                                       coordinator.playback.engine.isPlaying {
                                        if startMs == nil {
                                            startMs = Date().timeIntervalSince(start) * 1000
                                            if let item = coordinator.playback.engine.currentItem {
                                                if case .file = item.source { local = true }
                                            }
                                        }
                                        if coordinator.playback.engine.position > 0.1 {
                                            audioMs = Date().timeIntervalSince(start) * 1000
                                            break
                                        }
                                    }
                                    if let message = coordinator.playbackNotice { notice = message }
                                    try? await Task.sleep(for: .milliseconds(10))
                                }
                                if audioMs == nil, coordinator.playback.engine.position > 0.1 {
                                    audioMs = Date().timeIntervalSince(start) * 1000
                                }
                                if notice.isEmpty { notice = coordinator.playbackNotice ?? "" }
                                let result: [String: Any] = [
                                    "index": index,
                                    "songID": songID,
                                    "title": song.track.title,
                                    "startMs": startMs ?? -1,
                                    "audioMs": audioMs ?? -1,
                                    "local": local,
                                    "ok": startMs != nil,
                                    "incompleteAtStart": incompleteAtStart,
                                    "libraryCountAtStart": libraryCountAtStart,
                                    "notice": notice,
                                ]
                                results.append(result)
                                NSLog("WSE_LARGE song=%@ startMs=%.0f audioMs=%.0f local=%d ok=%d incomplete=%d count=%d notice=%@",
                                      song.track.title,
                                      startMs ?? -1,
                                      audioMs ?? -1,
                                      local ? 1 : 0,
                                      startMs == nil ? 0 : 1,
                                      incompleteAtStart ? 1 : 0,
                                      libraryCountAtStart,
                                      notice)
                                try? await Task.sleep(for: .milliseconds(700))
                            }
                            var syncCompleteMs: Double?
                            let syncWaitStart = Date()
                            while Date().timeIntervalSince(syncWaitStart) < 120 {
                                if !coordinator.engine.isPagedSyncIncomplete, coordinator.engine.isPaired {
                                    syncCompleteMs = Date().timeIntervalSince(hookStarted) * 1000
                                    break
                                }
                                try? await Task.sleep(for: .milliseconds(100))
                            }
                            let finalIncomplete = coordinator.engine.isPagedSyncIncomplete
                            let finalCount = coordinator.library.tracks.count
                            let payload: [String: Any] = [
                                "firstPageMs": firstPageMs ?? -1,
                                "firstPageCount": firstPageCount,
                                "firstPageIncomplete": firstPageIncomplete,
                                "results": results,
                                "finalSongCount": finalCount,
                                "syncCompleteMs": syncCompleteMs ?? -1,
                                "finalIncomplete": finalIncomplete,
                                "importedSongCount": coordinator.engine.importedSongCount,
                            ]
                            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                               let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                                try? data.write(to: documents.appendingPathComponent("wsLargeTiming.json"), options: .atomic)
                            }
                            NSLog("WSE_LARGE done firstPageMs=%.0f firstCount=%d finalCount=%d syncCompleteMs=%.0f finalIncomplete=%d",
                                  firstPageMs ?? -1, firstPageCount, finalCount, syncCompleteMs ?? -1, finalIncomplete ? 1 : 0)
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
