import Foundation

/// Copy of the connection facts for the interface. The session layer never
/// publishes SwiftUI state itself; it reports facts, and this store is the
/// single place the views read.
@MainActor
final class LWConnectionStateStore: ObservableObject {
    @Published private(set) var snapshot = LWConnectionSnapshot()
    @Published private(set) var lastFailure: String?
    @Published private(set) var lastLatencyMilliseconds: Int?

    func update(facts: WSEWatchConnectionFacts) {
        switch facts.activation {
        case .activated: snapshot.activation = .activated
        case .inactive: snapshot.activation = .inactive
        case .notActivated, .unknown: snapshot.activation = .notActivated
        case .unsupported: snapshot.activation = .unsupported
        }
        snapshot.isReachable = facts.isReachable
        snapshot.isCompanionInstalled = facts.isCompanionInstalled
        snapshot.isSystemPaired = true
        switch snapshot.activation {
        case .unsupported:
            snapshot.state = .unsupported
        case .notActivated:
            snapshot.state = .notActivated
        case .inactive, .activated:
            if !snapshot.isCompanionInstalled {
                snapshot.state = .watchNotInstalled
            } else if snapshot.isReachable {
                snapshot.state = .reachable
            } else {
                snapshot.state = .unreachable
            }
        }
    }

    func noteFailure(_ message: String?) {
        lastFailure = message
        snapshot.lastError = message
    }

    var statusText: String {
        switch snapshot.state {
        case .unknown: return "Checking connection"
        case .unsupported: return "Connection not available"
        case .notActivated: return "Not connected yet"
        case .activatedNoWatch: return "No iPhone paired"
        case .watchNotInstalled: return "Listenify is not on your iPhone"
        case .unreachable: return "iPhone not reachable"
        case .reachable: return "Connected to iPhone"
        case .paired: return "Connected to iPhone"
        }
    }

    var statusSymbol: String {
        switch snapshot.state {
        case .reachable, .paired: return "iphone.radiowaves.left.and.right"
        case .unreachable, .notActivated, .unknown: return "iphone.slash"
        case .watchNotInstalled, .unsupported, .activatedNoWatch: return "exclamationmark.triangle"
        }
    }
}
