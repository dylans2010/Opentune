import Foundation
import os
import Testing
@testable import OpenTuneCore

@Suite struct ResourcePolicyTests {
    @Test func suspendedLaneHoldsDeferrableWorkUntilThePolicyRelaxes() async {
        let coordinator = BackgroundWorkCoordinator()
        await coordinator.applyResourcePolicy(BackgroundResourcePolicy(laneLimits: [.intelligence: 0]))
        let (events, signal) = AsyncStream<String>.makeStream()
        var iterator = events.makeAsyncIterator()

        let deferred = Task {
            await coordinator.run(lane: .intelligence, priority: .aiAndTranslation) { _ = signal.yield("deferred") }
        }
        while await coordinator.diagnostics().queuedCount == 0 { await Task.yield() }

        await coordinator.run(lane: .intelligence, priority: .userRequested) { _ = signal.yield("user") }
        #expect(await iterator.next() == "user")
        await coordinator.run(lane: .intelligence, priority: .backgroundRefresh) { _ = signal.yield("refresh") }
        #expect(await iterator.next() == "refresh")
        #expect(await coordinator.diagnostics().queuedCount == 1)

        await coordinator.applyResourcePolicy(.unrestricted)
        #expect(await iterator.next() == "deferred")
        await deferred.value
        #expect(await coordinator.diagnostics().queuedCount == 0)
    }

    @Test func laneLimitsOnlyEverTightenTheBuiltInLimits() async {
        let coordinator = BackgroundWorkCoordinator()
        await coordinator.applyResourcePolicy(BackgroundResourcePolicy(laneLimits: [.maintenance: 50]))
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let first = Task {
            await coordinator.run(lane: .maintenance, priority: .maintenance) {
                started.continuation.yield()
                for await _ in gate.stream { break }
            }
        }
        for await _ in started.stream { break }
        let second = Task { await coordinator.run(lane: .maintenance, priority: .maintenance) {} }
        while await coordinator.diagnostics().queuedCount == 0 { await Task.yield() }
        #expect(await coordinator.diagnostics().activeByLane[.maintenance] == 1)
        gate.continuation.finish()
        await first.value
        await second.value
    }

    @Test func interactionHoldDefersOnlyAIAndMaintenance() async {
        let coordinator = BackgroundWorkCoordinator()
        await coordinator.applyResourcePolicy(BackgroundResourcePolicy(holdsDeferrableWork: true))
        let ran = OSAllocatedUnfairLock(initialState: [String]())
        let held = Task {
            await coordinator.run(lane: .lyrics, priority: .aiAndTranslation) { ran.withLock { $0.append("translation") } }
        }
        while await coordinator.diagnostics().queuedCount == 0 { await Task.yield() }
        await coordinator.run(lane: .artwork, priority: .visibleContent) { ran.withLock { $0.append("artwork") } }
        #expect(ran.withLock { $0 } == ["artwork"])
        await coordinator.applyResourcePolicy(BackgroundResourcePolicy(holdsDeferrableWork: false))
        await held.value
        #expect(ran.withLock { $0 } == ["artwork", "translation"])
    }

    @Test func policyGatesPrefetchAndHeavyBackgroundAI() async {
        let coordinator = BackgroundWorkCoordinator()
        await coordinator.applyResourcePolicy(BackgroundResourcePolicy(allowsAutomaticPrefetch: false, allowsHeavyBackgroundAI: false))
        #expect(await coordinator.shouldAllowAutomaticPrefetch() == false)
        #expect(await coordinator.shouldAllowHeavyBackgroundAI() == false)
        #expect(await coordinator.currentResourcePolicy().allowsAutomaticPrefetch == false)
    }

    @Test func downloadConcurrencyFollowsThePolicyCapButNeverStopsUserDownloads() async {
        var conditions = BackgroundSystemConditions(isLowPowerModeEnabled: false, thermalStateRaw: 0)
        #expect(DownloadScheduler.effectiveConcurrency(base: 3, conditions: conditions) == 3)
        conditions.downloadConcurrencyCap = 2
        #expect(DownloadScheduler.effectiveConcurrency(base: 3, conditions: conditions) == 2)
        conditions.downloadConcurrencyCap = 0
        #expect(DownloadScheduler.effectiveConcurrency(base: 3, conditions: conditions) == 1)
        conditions.downloadConcurrencyCap = 9
        #expect(DownloadScheduler.effectiveConcurrency(base: 3, conditions: conditions) == 3)
        conditions.isMemoryPressured = true
        #expect(DownloadScheduler.effectiveConcurrency(base: 3, conditions: conditions) == 0)

        let coordinator = BackgroundWorkCoordinator()
        await coordinator.applyResourcePolicy(BackgroundResourcePolicy(downloadConcurrencyCap: 1))
        #expect(await coordinator.currentConditions().downloadConcurrencyCap == 1)
    }

    @Test func saveCoalescingGrowsWithWriteCostAndCannotPostponeForever() {
        #expect(SaveCoalescing.delay(lastWriteSeconds: nil, pendingFor: 0) == 0.08)
        #expect(SaveCoalescing.delay(lastWriteSeconds: 0.001, pendingFor: 0) == 0.08)
        #expect(SaveCoalescing.delay(lastWriteSeconds: 0.1, pendingFor: 0) == 0.4)
        #expect(SaveCoalescing.delay(lastWriteSeconds: 5, pendingFor: 0) == 1)
        #expect(SaveCoalescing.delay(lastWriteSeconds: 5, pendingFor: 1.5) == 0.5)
        #expect(SaveCoalescing.delay(lastWriteSeconds: 5, pendingFor: 30) == 0)
        #expect(SaveCoalescing.delay(lastWriteSeconds: .nan, pendingFor: 0) == 0.08)
    }

    @Test func tenThousandSongLibrarySurvivesBurstWritesAndReload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("library-large-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let writes = OSAllocatedUnfairLock(initialState: [PersistenceWriteEvent]())
        CorePerformanceHooks.setPersistenceObserver { event in
            guard event.directory == directory else { return }
            writes.withLock { $0.append(event) }
        }
        defer { CorePerformanceHooks.setPersistenceObserver(nil) }

        let songs = (0..<10_000).map {
            Song(videoId: "video-\($0)", title: "Song \($0)", artist: "Artist \($0 % 400)", albumName: "Album \($0 % 900)")
        }
        let started = Date()
        do {
            let store = LibraryStore(directory: directory)
            let playlist = store.createPlaylist("Everything")
            #expect(store.addToPlaylist(playlist, songs: songs) == 10_000)
            for song in songs.prefix(200) { _ = store.toggleLike(song) }
            store.flushSync()
        }
        let elapsed = Date().timeIntervalSince(started)

        let recorded = writes.withLock { $0 }
        #expect(!recorded.isEmpty)
        #expect(recorded.count <= 12)
        #expect(recorded.allSatisfy { $0.succeeded && $0.store == "library" && $0.bytes > 0 })
        #expect(elapsed < 20)

        let reloaded = LibraryStore(directory: directory)
        #expect(!reloaded.libraryLoadFailed)
        let ids = LibraryStore.persistedSongIDs(forPlaylist: reloaded.snapshot().playlists.first?.id ?? "", in: directory)
        #expect(ids?.count == 10_000)
        #expect(ids?.first == "video-0")
        #expect(ids?.last == "video-9999")
        #expect(reloaded.snapshot().liked.count == 200)
    }
}
