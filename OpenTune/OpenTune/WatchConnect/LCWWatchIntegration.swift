import Foundation
import Observation
import OSLog

/// Entry point for the Listenify Connect Apple Watch section. The actual work
/// lives in `WSEEngineCoordinator` (WatchSyncEngine). Kept under the existing
/// name so the rest of the app does not need to change.
@MainActor
@Observable
final class LCWIntegrationCenter {
    static let shared = LCWIntegrationCenter()

    let engine = WSEEngineCoordinator.shared

    @ObservationIgnored private var logger = Logger(subsystem: "com.opentune.ios", category: "watch.integration")

    var isWatchFeatureEnabled: Bool {
        FeatureFlags.isEnabled(FeatureFlags.deviceSync)
    }

    var wantsSetup: Bool {
        !engine.isPaired
    }

    var summaryLine: String {
        guard engine.isPaired else { return "Not Set Up" }
        if !engine.session.isReachable {
            switch engine.syncState {
            case .synchronized, .paired: return "Paired · Not Reachable"
            default: break
            }
        }
        return engine.syncState.title
    }

    /// Starts WatchSyncEngine using the real library. Cheap and idempotent.
    func start(library: Library? = nil) {
        guard isWatchFeatureEnabled else { return }
        if let library {
            engine.start(library: library)
            WLRECoordinator.shared.start(library: library)
        } else if let current = AppPlaybackBridge.shared.library {
            engine.start(library: current)
            WLRECoordinator.shared.start(library: current)
        }
        logger.info("watch integration started")
    }
}
