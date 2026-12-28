import Foundation
import Observation
import OSLog

/// One place that starts WatchConnectivity and hands the coordinator and the
/// registry to the Listenify Connect screens.
@MainActor
@Observable
final class LCWIntegrationCenter {
    static let shared = LCWIntegrationCenter()

    let coordinator = LCWPairingCoordinator.shared
    let registry = LCWDeviceRegistry.shared
    let connectivity = LCWConnectivityManager.shared

    @ObservationIgnored private var started = false
    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.integration")

    var isWatchFeatureEnabled: Bool {
        FeatureFlags.isEnabled(FeatureFlags.deviceSync)
    }

    func start() {
        guard !started else { return }
        started = true
        guard isWatchFeatureEnabled else { return }
        connectivity.activateIfNeeded()
        connectivity.refreshState()
        logger.info("watch integration started")
    }

    var wantsSetup: Bool {
        guard let watch = registry.watch else { return true }
        return !watch.pairingState.isPaired
    }

    var summaryLine: String {
        guard let watch = registry.watch else { return "Not Set Up" }
        if !coordinator.isReachable && watch.pairingState != .disconnected {
            return "Paired · Not Reachable"
        }
        switch watch.pairingState {
        case .syncing, .verifying: return "Syncing"
        case .disconnected: return "Disconnected"
        case .revoked: return "Removed"
        default: return "Connected"
        }
    }
}
