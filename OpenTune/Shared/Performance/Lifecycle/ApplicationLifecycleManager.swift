import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class ApplicationLifecycleManager {
    private let coordinator: PerformanceCoordinator
    private let clock: any PerformanceClock
    private var observers: [NSObjectProtocol] = []
    private var lastInteraction: TimeInterval
    private var idleTask: Task<Void, Never>?
    private var interactionTask: Task<Void, Never>?
    private var backgroundedAt: TimeInterval?
    private var foregroundingAt: TimeInterval?
    private var launchCompleted = false
    private(set) var foregroundTransitions = 0
    private(set) var backgroundTransitions = 0

    var onDidEnterBackground: (@MainActor (_ wasPlaying: Bool) -> Void)?
    var onWillEnterForeground: (@MainActor (_ secondsInBackground: TimeInterval?) -> Void)?
    var onPhaseChange: (@MainActor (_ phase: ApplicationPhase) -> Void)?
    var onResumeMeasured: (@MainActor (_ milliseconds: Double) -> Void)?

    init(coordinator: PerformanceCoordinator, clock: any PerformanceClock = SystemPerformanceClock()) {
        self.coordinator = coordinator
        self.clock = clock
        lastInteraction = clock.now
    }

    func start() {
        #if canImport(UIKit) && !os(watchOS)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (ApplicationLifecycleManager) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    handler(self)
                }
            })
        }
        observe(UIApplication.didBecomeActiveNotification) { $0.applicationDidBecomeActive() }
        observe(UIApplication.willResignActiveNotification) { $0.applicationWillResignActive() }
        observe(UIApplication.didEnterBackgroundNotification) { $0.applicationDidEnterBackground() }
        observe(UIApplication.willEnterForegroundNotification) { $0.applicationWillEnterForeground() }
        observe(UIApplication.protectedDataWillBecomeUnavailableNotification) { $0.setScreenLocked(true) }
        observe(UIApplication.protectedDataDidBecomeAvailableNotification) { $0.setScreenLocked(false) }
        #endif
    }

    func markLaunchCompleted() {
        guard !launchCompleted else { return }
        launchCompleted = true
        if coordinator.state.phase == .launching { setPhase(.active) }
        lastInteraction = clock.now
        scheduleIdleCheck()
    }

    func applicationDidBecomeActive() {
        guard launchCompleted else { return }
        if let started = foregroundingAt {
            foregroundingAt = nil
            onResumeMeasured?((clock.now - started) * 1_000)
        }
        setPhase(.active)
        setScreenLocked(false)
        lastInteraction = clock.now
        scheduleIdleCheck()
    }

    func applicationWillResignActive() {
        guard launchCompleted, coordinator.state.phase == .active else { return }
        setPhase(.inactive)
    }

    func applicationDidEnterBackground() {
        backgroundTransitions += 1
        backgroundedAt = clock.now
        foregroundingAt = nil
        idleTask?.cancel()
        idleTask = nil
        interactionTask?.cancel()
        interactionTask = nil
        launchCompleted = true
        let wasPlaying = coordinator.state.isPlaying
        coordinator.update {
            $0.phase = .background
            $0.isUserIdle = false
            $0.context.isUserInteracting = false
            $0.context.visibleSurfaces = []
        }
        onPhaseChange?(.background)
        onDidEnterBackground?(wasPlaying)
    }

    func applicationWillEnterForeground() {
        foregroundTransitions += 1
        let away = backgroundedAt.map { clock.now - $0 }
        backgroundedAt = nil
        foregroundingAt = clock.now
        setPhase(.inactive)
        onWillEnterForeground?(away)
    }

    func setScreenLocked(_ locked: Bool) {
        guard coordinator.state.isScreenLocked != locked else { return }
        coordinator.update { $0.isScreenLocked = locked }
    }

    func noteUserInteraction() {
        lastInteraction = clock.now
        let state = coordinator.state
        guard state.phase == .active else { return }
        if state.isUserIdle || !state.context.isUserInteracting {
            coordinator.update {
                $0.isUserIdle = false
                $0.context.isUserInteracting = true
            }
        }
        if interactionTask == nil { scheduleInteractionRelease() }
        if idleTask == nil { scheduleIdleCheck() }
    }

    func setSurface(_ surface: String, visible: Bool) {
        let contains = coordinator.state.context.visibleSurfaces.contains(surface)
        guard contains != visible else { return }
        coordinator.update {
            if visible { $0.context.visibleSurfaces.insert(surface) } else { $0.context.visibleSurfaces.remove(surface) }
        }
    }

    func evaluateIdle() {
        guard coordinator.state.phase == .active else { return }
        let idle = clock.now - lastInteraction >= coordinator.configuration.userIdleInterval
        if coordinator.state.isUserIdle != idle { coordinator.update { $0.isUserIdle = idle } }
    }

    func evaluateInteractionRelease() {
        guard coordinator.state.context.isUserInteracting,
              clock.now - lastInteraction >= coordinator.configuration.interactionHold else { return }
        coordinator.update { $0.context.isUserInteracting = false }
    }

    private func setPhase(_ phase: ApplicationPhase) {
        guard coordinator.state.phase != phase else { return }
        coordinator.update { $0.phase = phase }
        onPhaseChange?(phase)
    }

    private func scheduleInteractionRelease() {
        let hold = coordinator.configuration.interactionHold
        interactionTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                let remaining = hold - (self.clock.now - self.lastInteraction)
                if remaining <= 0 {
                    self.evaluateInteractionRelease()
                    break
                }
                try? await Task.sleep(for: .seconds(remaining))
            }
            guard !Task.isCancelled else { return }
            self?.interactionTask = nil
        }
    }

    private func scheduleIdleCheck() {
        idleTask?.cancel()
        let interval = coordinator.configuration.userIdleInterval
        idleTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                let remaining = interval - (self.clock.now - self.lastInteraction)
                if remaining <= 0 {
                    self.evaluateIdle()
                    break
                }
                try? await Task.sleep(for: .seconds(remaining), tolerance: .seconds(max(1, interval / 10)))
            }
            guard !Task.isCancelled else { return }
            self?.idleTask = nil
        }
    }
}
