import Foundation
import OpenTuneCore

// MARK: - Recovery manager
//
// Tracks launch-time StyleKit failures. If the previous run crashed while a
// new style was applying, the store rolls back to last-known-good.

@MainActor
@Observable
final class SKRecoveryManager {
    static let shared = SKRecoveryManager()

    private static let crashCountKey = "stylekit.recovery.crashCount"
    private static let applyingKey = "stylekit.recovery.applying"

    private(set) var recoveredFromCrash = false

    private init() {}

    /// Call before applying a new configuration; clears on success.
    func noteApplyBegan() {
        UserDefaults.standard.set(true, forKey: Self.applyingKey)
    }

    func noteApplySucceeded() {
        UserDefaults.standard.set(false, forKey: Self.applyingKey)
        UserDefaults.standard.set(0, forKey: Self.crashCountKey)
    }

    /// If the app exited mid-apply, increment the counter and report whether
    /// the last-known-good document should be loaded instead.
    func shouldRecover() -> Bool {
        let wasApplying = UserDefaults.standard.bool(forKey: Self.applyingKey)
        guard wasApplying else { return false }
        let count = UserDefaults.standard.integer(forKey: Self.crashCountKey) + 1
        UserDefaults.standard.set(count, forKey: Self.crashCountKey)
        recoveredFromCrash = true
        OpenTuneLog.ui.warning("StyleKit: recovering from crash during style apply (count \(count))")
        return count >= 1
    }
}
