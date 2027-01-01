import Combine
import Foundation
import OpenTuneCore
import SwiftUI
import UIKit

@MainActor
enum AppPerformanceIntegration {
    private static var bridge: CoreResourcePolicyBridge?
    private static var cancellables: Set<AnyCancellable> = []
    private static var observation: PerformanceObservation?
    private static var lastBudgets: CacheBudgets?
    private static var firstFrameReported = false
    private static var launchedInBackground = false
    private static var lastThermal: ThermalLevel = .nominal

    static func bootstrap() {
        guard bridge == nil else { return }
        let system = AppPerformanceSystem.shared
        system.start()
        if UIApplication.shared.applicationState == .background {
            launchedInBackground = true
            system.coordinator.update { $0.phase = .background }
        }
        let bridge = CoreResourcePolicyBridge(system: system)
        bridge.start()
        self.bridge = bridge
    }

    static func attach(library: Library, player: Player) {
        let system = AppPerformanceSystem.shared
        player.status.$isPlaying
            .removeDuplicates()
            .sink { playing in system.audio.playbackStateChanged(isPlaying: playing) }
            .store(in: &cancellables)

        registerMemoryParticipants(system)
        registerRenderingResources(system)

        observation = system.coordinator.observe { _, state in
            applyBudgets(system)
            let escalated = state.thermal >= .serious && state.thermal > lastThermal
            lastThermal = state.thermal
            if escalated, state.memoryPressure == .normal {
                Task { await CacheWarmupCoordinator.shared.cancel() }
                system.memoryResources.reclaim(
                    through: state.thermal == .critical ? .inactiveModels : .decodedMedia,
                    from: .decodedMedia
                )
            }
            // CPU safeguard: stop speculative warmup and shrink caches when the
            // app stays hot, so iOS never has to kill it for high CPU use.
            let cpuGuard = state.context.cpuProtection
            if cpuGuard >= .protected {
                Task { await CacheWarmupCoordinator.shared.cancel() }
                _ = system.memoryResources.reclaim(
                    through: cpuGuard >= .emergency ? .derivedData : .speculativeWork,
                    from: .speculativeWork
                )
            }
        }
        system.storage.onLevelChange = { level, bytes in
            let megabytes = bytes.map { "\($0 / 1_048_576) MB" } ?? "unavailable"
            system.diagnostics.log(.storage, "storage \(level), available \(megabytes)")
            applyBudgets(system)
        }
        applyBudgets(system)
    }

    static func firstFrameDidRender() {
        guard !firstFrameReported else { return }
        let system = AppPerformanceSystem.shared
        guard UIApplication.shared.applicationState != .background else {
            launchedInBackground = true
            system.lifecycle.onPhaseChange = { phase in
                guard phase != .background else { return }
                system.lifecycle.onPhaseChange = nil
                firstFrameDidRender()
            }
            return
        }
        firstFrameReported = true
        system.firstFrameDidRender(measuresLaunch: !launchedInBackground)
    }

    static func applicationDidEnterBackground(isPlaying: Bool, work: @escaping @MainActor @Sendable () async -> Void) {
        let system = AppPerformanceSystem.shared
        system.background.perform("app.background.flush", timeout: 20) {
            await work()
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) { _ = system.diagnostics.persistIfNeeded() }.value
            guard !isPlaying, !Task.isCancelled else { return }
            await system.memoryResources.reclaim(through: .decodedMedia, from: .decodedMedia).value
        }
    }

    private static func applyBudgets(_ system: AppPerformanceSystem) {
        let budgets = system.cacheBudgets
        guard budgets != lastBudgets else { return }
        lastBudgets = budgets
        GlobalCacheManager.shared.applyBudgets(budgets)
    }

    /// True while the CPU safeguard asks optional work, animations and
    /// background prefetch to stay quiet.
    static var isCPUGuarded: Bool {
        AppPerformanceSystem.shared.coordinator.state.context.cpuProtection >= .protected
    }

    private static func registerMemoryParticipants(_ system: AppPerformanceSystem) {
        let caches = GlobalCacheManager.shared
        system.memoryResources.register("speculative-work", tier: .speculativeWork) {
            await caches.releaseSpeculativeWork()
        }
        system.memoryResources.register("decoded-media", tier: .decodedMedia) {
            await caches.releaseDecodedMedia()
        }
        system.memoryResources.register("derived-caches", tier: .derivedData) {
            await caches.releaseDerivedData()
        }
        system.memoryResources.register("inactive-resources", tier: .inactiveModels) {
            caches.releaseInactiveResources()
        }
    }

    private static func registerRenderingResources(_ system: AppPerformanceSystem) {
        system.gpu.register("blurred-backdrops", kind: .blurredBackdrop) {
            BlurredArtworkCache.shared.purgeMemory()
        }
    }
}
