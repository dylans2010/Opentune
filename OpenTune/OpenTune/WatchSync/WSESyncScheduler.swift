import BackgroundTasks
import Foundation

/// Schedules the Apple Watch sync every 12 hours. iOS chooses the exact wake
/// time, but the request is always a 12-hour interval and is renewed after each
/// run, on pairing, after a manual sync and whenever the app becomes active.
@MainActor
final class WSESyncScheduler {
    static let shared = WSESyncScheduler()
    static let taskIdentifier = "com.opentune.watch.sync.refresh"
    static let interval: TimeInterval = 12 * 60 * 60

    private var registered = false

    private init() {}

    /// Next 12-hour refresh date after `date`.
    static func nextRunDate(from date: Date = Date()) -> Date {
        date.addingTimeInterval(interval)
    }

    func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                WSESyncScheduler.shared.handle(refresh)
            }
        }
        scheduleNextIfNeeded()
    }

    /// Submits the next 12-hour refresh when paired and automatic sync is on.
    func scheduleNextIfNeeded() {
        let engine = WSEEngineCoordinator.shared
        guard engine.isPaired, engine.state.preferences.automatic.automaticEnabled else {
            cancel()
            return
        }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Self.nextRunDate()
        do {
            try BGTaskScheduler.shared.submit(request)
            NSLog("WSE_SCHEDULE submitted=%@ earliest=%.0f", Self.taskIdentifier, request.earliestBeginDate?.timeIntervalSince1970 ?? 0)
        } catch {
            NSLog("WSE_SCHEDULE submitFailed=%@", String(describing: error))
        }
    }

    func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
    }

    private func handle(_ task: BGAppRefreshTask) {
        scheduleNextIfNeeded()
        let work = Task { @MainActor in
            let engine = WSEEngineCoordinator.shared
            if engine.state.preferences.automatic.automaticEnabled {
                engine.syncToAvailableWatches()
                engine.scheduledBackgroundSync()
            }
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }
}
