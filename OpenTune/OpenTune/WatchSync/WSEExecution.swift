import Foundation
import Observation
import OSLog
import UIKit

/// Owns the iOS idle timer during active foreground synchronization.
/// Requests are reference-counted so several internal steps can hold it without
/// fighting; the previous system state is always restored and the user can
/// still lock the iPhone manually.
@MainActor
@Observable
final class WSEIdleTimerManager {
    static let shared = WSEIdleTimerManager()

    private(set) var isHoldingIdleTimer = false
    private var requests: Set<String> = []
    private var previousIdleTimerDisabled = false
    private var ownsTimer = false

    private init() {}

    func begin(_ id: String) {
        requests.insert(id)
        apply()
    }

    func end(_ id: String) {
        requests.remove(id)
        apply()
    }

    func releaseAll() {
        requests.removeAll()
        apply()
    }

    private func apply() {
        let app = UIApplication.shared
        let shouldHold = !requests.isEmpty && app.applicationState == .active
        if shouldHold {
            if !ownsTimer {
                previousIdleTimerDisabled = app.isIdleTimerDisabled
                ownsTimer = true
            }
            app.isIdleTimerDisabled = true
            isHoldingIdleTimer = true
        } else if ownsTimer {
            app.isIdleTimerDisabled = previousIdleTimerDisabled
            ownsTimer = false
            isHoldingIdleTimer = false
        }
    }
}

/// Watches app lifecycle transitions without tying sync work to any view.
@MainActor
final class WSELifecycleMonitor {
    private var tokens: [NSObjectProtocol] = []

    func start(
        onBackground: @escaping @MainActor () -> Void,
        onForeground: @escaping @MainActor () -> Void,
        onInactive: @escaping @MainActor () -> Void
    ) {
        let center = NotificationCenter.default
        func add(_ name: Notification.Name, _ handler: @escaping @MainActor () -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler() }
            }
            tokens.append(token)
        }
        add(UIApplication.didEnterBackgroundNotification, onBackground)
        add(UIApplication.willEnterForegroundNotification, onForeground)
        add(UIApplication.willResignActiveNotification, onInactive)
        add(UIApplication.didBecomeActiveNotification, onForeground)
    }

    func stop() {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
    }
}

/// Short background assertion used when the app leaves the foreground in the
/// middle of persisting a checkpoint or finishing a small step. The system
/// transfers queued with WatchConnectivity continue on their own.
@MainActor
final class WSEBackgroundCoordinator {
    private var tasks: [String: UIBackgroundTaskIdentifier] = [:]

    func begin(id: String, name: String = "Watch Sync") -> Bool {
        guard tasks[id] == nil else { return false }
        var identifier: UIBackgroundTaskIdentifier = .invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in self?.end(id: id) }
        }
        guard identifier != .invalid else { return false }
        tasks[id] = identifier
        return true
    }

    func end(id: String) {
        guard let identifier = tasks.removeValue(forKey: id) else { return }
        UIApplication.shared.endBackgroundTask(identifier)
    }

    func endAll() {
        for id in Array(tasks.keys) { end(id: id) }
    }

    var activeCount: Int { tasks.count }
}

/// Reads energy and thermal conditions from AppPerformanceSystem's policy
/// instead of installing a second set of system observers.
@MainActor
@Observable
final class WSEPowerStateMonitor {
    private(set) var isLowPowerMode = false
    private(set) var batteryLevel: Double?
    private(set) var isOnExternalPower = false
    private(set) var isBatteryLow = false

    @ObservationIgnored private var observation: PerformanceObservation?

    func start() {
        guard observation == nil else { return }
        let coordinator = AppPerformanceSystem.shared.coordinator
        observation = coordinator.observe { [weak self] _, state in
            self?.apply(state)
        }
        apply(coordinator.state)
    }

    func stop() {
        observation?.cancel()
        observation = nil
    }

    private func apply(_ state: PerformanceState) {
        isLowPowerMode = state.isLowPowerMode
        batteryLevel = state.battery.level
        isOnExternalPower = state.battery.isOnExternalPower
        isBatteryLow = state.battery.isLow
    }

    /// Optional audio/artwork work should wait while the phone is saving power.
    var shouldDeferOptionalTransfers: Bool {
        isLowPowerMode || isBatteryLow
    }
}

@MainActor
@Observable
final class WSEThermalMonitor {
    private(set) var thermalLevel: ThermalLevel = .nominal

    @ObservationIgnored private var observation: PerformanceObservation?

    func start() {
        guard observation == nil else { return }
        let coordinator = AppPerformanceSystem.shared.coordinator
        observation = coordinator.observe { [weak self] _, state in
            self?.thermalLevel = state.thermal
        }
        thermalLevel = coordinator.state.thermal
    }

    func stop() {
        observation?.cancel()
        observation = nil
    }

    /// Nonessential media transfers are deferred under serious thermal pressure.
    var shouldDeferOptionalTransfers: Bool {
        thermalLevel >= .serious
    }

    var label: String {
        switch thermalLevel {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        }
    }
}

/// Central authority for synchronization execution opportunities on iOS.
/// Coordinates lifecycle, idle timer, background assertion, power/thermal
/// posture and persisted checkpoints. It never ties work to a SwiftUI view.
@MainActor
@Observable
final class WSEExecutionCoordinator {
    static let shared = WSEExecutionCoordinator()

    enum Phase: String, Sendable {
        case idle
        case foregroundActive
        case background
    }

    private(set) var phase: Phase = .idle
    private(set) var isForegroundSyncActive = false
    private(set) var lastBackgroundAt: Date?
    private(set) var lastForegroundAt: Date?

    let idleTimer = WSEIdleTimerManager.shared
    let background = WSEBackgroundCoordinator()
    let power = WSEPowerStateMonitor()
    let thermal = WSEThermalMonitor()
    @ObservationIgnored let lifecycle = WSELifecycleMonitor()

    @ObservationIgnored var onCheckpointBeforeBackground: (@MainActor () -> Void)?
    @ObservationIgnored var onForegroundOpportunity: (@MainActor () -> Void)?
    @ObservationIgnored var onBackgroundTransition: (@MainActor () -> Void)?
    @ObservationIgnored var onInactiveTransition: (@MainActor () -> Void)?

    private var started = false
    private var foregroundSyncIDs: Set<String> = []

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        power.start()
        thermal.start()
        let app = UIApplication.shared
        phase = app.applicationState == .background ? .background : .idle
        lifecycle.start(
            onBackground: { [weak self] in self?.handleBackground() },
            onForeground: { [weak self] in self?.handleForeground() },
            onInactive: { [weak self] in self?.handleInactive() }
        )
    }

    func stop() {
        lifecycle.stop()
        power.stop()
        thermal.stop()
        idleTimer.releaseAll()
        background.endAll()
        started = false
    }

    /// Keeps the screen awake while a foreground initial sync / transfer step
    /// is logically active. Multiple internal requests do not conflict.
    func retainForegroundSync(id: String) {
        foregroundSyncIDs.insert(id)
        isForegroundSyncActive = !foregroundSyncIDs.isEmpty
        idleTimer.begin("sync-\(id)")
    }

    func releaseForegroundSync(id: String) {
        foregroundSyncIDs.remove(id)
        isForegroundSyncActive = !foregroundSyncIDs.isEmpty
        idleTimer.end("sync-\(id)")
    }

    func releaseAllForegroundSync() {
        for id in foregroundSyncIDs {
            idleTimer.end("sync-\(id)")
        }
        foregroundSyncIDs.removeAll()
        isForegroundSyncActive = false
    }

    /// Requests a short system background assertion for finishing a bounded step.
    @discardableResult
    func beginBoundedBackgroundWork(id: String) -> Bool {
        background.begin(id: id)
    }

    func endBoundedBackgroundWork(id: String) {
        background.end(id: id)
    }

    var canRunOptionalTransfers: Bool {
        phase != .background && !power.shouldDeferOptionalTransfers && !thermal.shouldDeferOptionalTransfers
    }

    var allowsArtworkTransfersNow: Bool {
        phase != .background && thermal.thermalLevel < .serious
    }

    var allowsAudioTransfersNow: Bool {
        canRunOptionalTransfers
    }

    private func handleBackground() {
        phase = .background
        lastBackgroundAt = Date()
        onCheckpointBeforeBackground?()
        // Never keep the idle timer disabled outside the foreground.
        idleTimer.releaseAll()
        _ = background.begin(id: "background-transition")
        // Persisting the checkpoint is cheap; the assertion ends right after.
        background.end(id: "background-transition")
        onBackgroundTransition?()
    }

    private func handleForeground() {
        let wasBackground = phase == .background
        phase = .idle
        lastForegroundAt = Date()
        if wasBackground || !started {
            onForegroundOpportunity?()
        }
    }

    private func handleInactive() {
        idleTimer.releaseAll()
        onInactiveTransition?()
    }
}
