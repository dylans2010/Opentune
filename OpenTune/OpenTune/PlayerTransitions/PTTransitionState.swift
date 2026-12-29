import CoreGraphics
import Foundation
import OpenTuneCore

/// The presentation state machine. `PlayerTransitionCoordinator` remains the
/// single owner of the live progress value; this type names the phases and
/// decides the settlement of a released drag.
///
///     Collapsed <-> Expanding <-> Expanded <-> Collapsing <-> Collapsed
enum PTTransitionPhase: String, Equatable, Sendable {
    case collapsed
    case expanding
    case expanded
    case collapsing
}

enum PTSettleTarget: Equatable, Sendable {
    case collapse
    case expand
}

/// Pure transition state machine. `progress` is 0 when expanded, 1 when
/// collapsed.
struct PTTransitionState: Equatable, Sendable {
    private(set) var phase: PTTransitionPhase = .collapsed
    private(set) var progress: CGFloat = 1

    var isPresented: Bool { phase != .collapsed }
    var isSettled: Bool { phase == .collapsed || phase == .expanded }
    var isInteractive: Bool { phase == .expanded || phase == .collapsing || phase == .expanding }

    mutating func beginExpand() {
        phase = .expanding
    }

    mutating func beginCollapse() {
        phase = .collapsing
    }

    mutating func update(progress value: CGFloat) {
        progress = PTProgress.clamp(value)
    }

    mutating func dragBegan() {
        guard phase == .expanded || phase == .collapsing else { return }
        phase = .collapsing
    }

    mutating func dragCancelled() {
        guard phase == .collapsing else { return }
        phase = .expanded
    }

    mutating func settle(_ target: PTSettleTarget) {
        switch target {
        case .collapse:
            phase = .collapsed
            progress = 1
        case .expand:
            phase = .expanded
            progress = 0
        }
    }

    mutating func dismissImmediately() {
        phase = .collapsed
        progress = 1
    }

    /// Decides whether a released drag closes or springs back. Uses the same
    /// thresholds as the legacy collapse so behavior stays consistent.
    static func settleTarget(progress: CGFloat, velocity: CGFloat) -> PTSettleTarget {
        switch PlayerCollapseSettle.resolve(progress: progress, velocity: velocity) {
        case .collapse: return .collapse
        case .expand: return .expand
        }
    }
}
