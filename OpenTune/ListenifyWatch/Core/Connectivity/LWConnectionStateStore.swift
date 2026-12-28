import Foundation

/// Copy of the connection facts for the interface. The connectivity layer
/// never publishes SwiftUI state itself: it reports events, and this store is
/// the single place the views read.
@MainActor
final class LWConnectionStateStore: ObservableObject {
    @Published private(set) var snapshot = LWConnectionSnapshot()
    @Published private(set) var lastFailure: String?
    @Published private(set) var lastLatencyMilliseconds: Int?
    @Published private(set) var pendingInteractiveSends = 0

    func apply(_ event: LWConnectivityEvent) {
        switch event {
        case .activation(let state, let isSystemPaired, let isCompanionInstalled, let isReachable):
            snapshot.activation = state
            snapshot.isSystemPaired = isSystemPaired
            snapshot.isCompanionInstalled = isCompanionInstalled
            snapshot.isReachable = isReachable
            snapshot.state = resolvedState()
            if state == .activated { snapshot.lastError = nil }
        case .activationFailed(let message):
            snapshot.activation = .notActivated
            snapshot.state = .notActivated
            snapshot.lastError = message
            lastFailure = message
        case .reachability(let reachable):
            snapshot.isReachable = reachable
            snapshot.state = resolvedState()
        case .companionInstalled(let installed):
            snapshot.isCompanionInstalled = installed
            snapshot.state = resolvedState()
        case .receivedFile:
            break
        case .sendFailed(_, let message):
            lastFailure = message
            pendingInteractiveSends = max(0, pendingInteractiveSends - 1)
        case .acknowledged(let milliseconds):
            lastLatencyMilliseconds = milliseconds
            pendingInteractiveSends = max(0, pendingInteractiveSends - 1)
        }
    }

    func noteSendStarted() {
        pendingInteractiveSends += 1
    }

    private func resolvedState() -> LCWConnectionState {
        let activation: LWActivationState = snapshot.activation
        switch activation {
        case .unsupported:
            return LCWConnectionState.unsupported
        case .notActivated:
            return LCWConnectionState.notActivated
        case .inactive, .activated:
            break
        }
        guard snapshot.isSystemPaired else { return LCWConnectionState.activatedNoWatch }
        guard snapshot.isCompanionInstalled else { return LCWConnectionState.watchNotInstalled }
        return snapshot.isReachable ? LCWConnectionState.reachable : LCWConnectionState.unreachable
    }

    var statusText: String {
        switch snapshot.state {
        case .unknown: return "Checking Connection"
        case .unsupported: return "Watch Connectivity is not available"
        case .notActivated: return "Connecting..."
        case .activatedNoWatch: return "No iPhone Paired"
        case .watchNotInstalled: return "Listenify is not on Your iPhone"
        case .unreachable: return "iPhone Not Reachable"
        case .reachable, .paired: return "Connected to iPhone"
        }
    }

    var statusSymbol: String {
        switch snapshot.state {
        case .reachable, .paired: return "iphone.radiowaves.left.and.right"
        case .unreachable: return "iphone.slash"
        case .watchNotInstalled: return "exclamationmark.arrow.triangle.2.circlepath"
        default: return "iphone"
        }
    }
}
