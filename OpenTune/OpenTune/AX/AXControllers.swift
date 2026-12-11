import Foundation
import OpenTuneCore

final class AXPerformanceController: @unchecked Sendable {
    static let shared = AXPerformanceController()

    private init() {}

    var constrainedResources: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: return true
        case .nominal, .fair: return false
        @unknown default: return false
        }
    }

    var prefetchAllowed: Bool {
        if ProcessInfo.processInfo.thermalState == .critical { return false }
        return true
    }
}

@MainActor
final class AXPrivacyController: ObservableObject {
    static let shared = AXPrivacyController()

    static let privateSessionsKey = "dj.privateSessions"

    @Published var isPrivateSessionEnabled: Bool {
        didSet { UserDefaults.standard.set(isPrivateSessionEnabled, forKey: Self.privateSessionsKey) }
    }

    private init() {
        isPrivateSessionEnabled = UserDefaults.standard.bool(forKey: Self.privateSessionsKey)
    }

    var shouldRecordBehavior: Bool { !isPrivateSessionEnabled }
}
