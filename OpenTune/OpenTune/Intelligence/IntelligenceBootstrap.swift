import Foundation
import OpenTuneCore
import UIKit

#if canImport(BackgroundTasks)
import BackgroundTasks
#endif

@MainActor
enum IntelligenceBootstrap {
    nonisolated static let refreshTaskIdentifier = "com.opentune.intelligence.refresh"

    private static var started = false
    private static var backgroundRegistered = false

    static func start(library: Library, player: Player) {
        guard !started else { return }
        started = true
        MusicMemoryManager.shared.start()
        SmartShuffleController.shared.attach(player: player, library: library)
        RediscoverStore.shared.attach(library: library)
        MoodStationManager.shared.attach(library: library, player: player)
        DJSession.shared.attach(library: library, player: player)
        GlobalCacheManager.shared.register(IntelligenceFeatureCache.shared)
        GlobalCacheManager.shared.register(UserMusicChoicesCache.shared)
        GlobalCacheManager.shared.register(RadioService.shared)
        registerBackgroundRefresh()
        let store = library.intelligenceStore
        let system = AppPerformanceSystem.shared
        system.startup.register("intelligence.music-memory", stage: .deferred, dependsOn: ["cache.warmup"]) {
            await system.intelligence.perform(.musicMemory, key: "migration", kind: .eventDriven) {
                await BackgroundWorkCoordinator.shared.run(lane: .intelligence, priority: .maintenance) {
                    guard !Task.isCancelled else { return false }
                    await MusicMemoryStore.shared.migrateIfNeeded(from: store)
                    return true
                }
            }
        }
        system.startup.register("intelligence.rediscover", stage: .deferred, dependsOn: ["intelligence.music-memory"]) {
            await system.intelligence.perform(.rediscover, key: "startup", kind: .eventDriven) {
                await RediscoverStore.shared.refreshAndWait()
                return true
            }
        }
    }

    static func handleAppBackground() {
        SmartShuffleController.shared.flushPortableState()
        // The expiration handler can run on a different thread than the flush task.
        // The handle ends the task exactly once and always on the main thread, so
        // the background transition cannot race or end a task twice.
        let handle = BackgroundFlushTask(name: "intelligence.flush")
        Task { @MainActor in
            await MusicMemoryStore.shared.flush()
            handle.end()
        }
        scheduleBackgroundRefresh()
    }

    static func refreshCaches() async {
        await RediscoverStore.shared.refreshAndWait()
        await MoodStationManager.shared.refreshPools()
        await IntelligenceFeatureCache.shared.pruneCache()
        await MusicMemoryStore.shared.flush()
    }

    /// Registers the background launch handler synchronously at app launch,
    /// before a scene-phase change can schedule the task. Submitting a request
    /// without a registered handler traps with NSInternalInconsistencyException.
    static func registerBackgroundTasks() {
        registerBackgroundRefresh()
    }

    private static func registerBackgroundRefresh() {
        guard !backgroundRegistered else { return }
        backgroundRegistered = true
        #if canImport(BackgroundTasks)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTaskIdentifier, using: nil) { task in
            let box = RefreshTaskBox(task)
            let work = Task { @MainActor in
                guard BackgroundTaskPolicy.isEnabled else {
                    box.complete(true)
                    return
                }
                await refreshCaches()
                box.complete(!Task.isCancelled)
                scheduleBackgroundRefresh()
            }
            task.expirationHandler = {
                work.cancel()
                box.complete(false)
            }
        }
        #endif
    }

    static func scheduleBackgroundRefresh() {
        registerBackgroundRefresh()
        #if canImport(BackgroundTasks)
        guard BackgroundTaskPolicy.isEnabled,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: refreshTaskIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3_600)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }
}

private final class BackgroundFlushTask: @unchecked Sendable {
    private let lock = NSLock()
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    init(name: String) {
        let id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.end()
        }
        identifier = id
    }

    func end() {
        let id = lock.withLock {
            let current = identifier
            identifier = .invalid
            return current
        }
        guard id != .invalid else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                UIApplication.shared.endBackgroundTask(id)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    UIApplication.shared.endBackgroundTask(id)
                }
            }
        }
    }
}

#if canImport(BackgroundTasks)
private final class RefreshTaskBox: @unchecked Sendable {
    private let task: BGTask
    private let lock = NSLock()
    private var finished = false

    init(_ task: BGTask) { self.task = task }

    func complete(_ success: Bool) {
        let first = lock.withLock {
            defer { finished = true }
            return !finished
        }
        if first { task.setTaskCompleted(success: success) }
    }
}
#endif
