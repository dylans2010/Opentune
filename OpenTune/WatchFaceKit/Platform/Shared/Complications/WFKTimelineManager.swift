import Foundation
import WatchFaceKitCore
import WidgetKit

/// Coordinates App Group snapshot publishing and WidgetKit timeline reloads.
///
/// Rules:
/// - Reloads are requested only when rendered content changed.
/// - Requests for the same content are coalesced for `minimumReloadGap`.
/// - A reload request never guarantees immediate rendering; timeline entries
///   themselves stay valid until `refreshAfter`, so widgets keep showing the
///   last known state while the system decides when to refresh.
/// - No timer loops exist here. The host app calls `publish` when state
///   changes and `flushPendingReload` when it becomes active.
public actor WFKTimelineManager {
    public static let shared = WFKTimelineManager()

    private var lastReloadedSignature: String?
    private var lastReloadAt: Date?
    private var pendingSignature: String?

    public init() {}

    /// Saves the snapshot to the App Group and requests a reload when needed.
    /// Returns true when reload requests were sent.
    @discardableResult
    public func publish(_ snapshot: WFKSharedSnapshot, force: Bool = false, now: Date = Date()) -> Bool {
        var copy = snapshot
        copy.updatedAt = now
        let previous = WFKSharedSnapshotStore.load()
        let previousSignature = previous.updatedAt == Date(timeIntervalSince1970: 0) && !previous.featureEnabled
            ? nil
            : WFKTimelinePlanner.snapshotSignature(previous)
        let saved = WFKSharedSnapshotStore.save(copy)
        guard saved else { return false }
        let signature = WFKTimelinePlanner.snapshotSignature(copy)
        let baseline = lastReloadedSignature ?? previousSignature
        guard force || signature != baseline else {
            pendingSignature = nil
            return false
        }
        if !force, let lastReloadAt, now.timeIntervalSince(lastReloadAt) < WFKTimelinePlanner.minimumReloadGap {
            pendingSignature = signature
            return false
        }
        sendReload(signature: signature, at: now)
        return true
    }

    /// Sends a deferred reload once the coalescing window has passed.
    @discardableResult
    public func flushPendingReload(now: Date = Date()) -> Bool {
        guard let pendingSignature else { return false }
        if let lastReloadAt, now.timeIntervalSince(lastReloadAt) < WFKTimelinePlanner.minimumReloadGap {
            return false
        }
        self.pendingSignature = nil
        guard pendingSignature != lastReloadedSignature else { return false }
        sendReload(signature: pendingSignature, at: now)
        return true
    }

    private func sendReload(signature: String, at date: Date) {
        lastReloadedSignature = signature
        lastReloadAt = date
        WFKTimelineManager.reloadAll()
    }

    /// Resets coalescing state. Used by tests.
    public func resetForTesting() {
        lastReloadedSignature = nil
        lastReloadAt = nil
        pendingSignature = nil
    }

    public func currentSnapshot() -> WFKSharedSnapshot {
        WFKSharedSnapshotStore.load()
    }

    /// Asks WidgetKit to reload both Listenify watch-face widget kinds. The
    /// system decides when the new timelines are actually rendered.
    public nonisolated static func reloadAll() {
        for kind in WFKConstants.WidgetKind.all {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    public nonisolated static func reload(kind: String) {
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
