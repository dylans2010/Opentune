import Foundation

/// The single "Allow Background Tasks" switch. Read by every scheduled-work entry
/// point — both the code that submits `BGTaskScheduler` requests and each task's
/// handler, so a task iOS already queued still no-ops while the switch is off.
public enum BackgroundTaskPolicy {
    public static let enabledKey = "general.backgroundTasks"

    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    public static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }
}
