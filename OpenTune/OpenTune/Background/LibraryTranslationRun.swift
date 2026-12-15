import ActivityKit
import BackgroundTasks
import Combine
import Foundation
import OpenTuneCore
import UIKit
import os

/// Owns the explicit Settings action, independent of the view's lifetime.
@MainActor
final class LibraryTranslationRun: ObservableObject {
    static let shared = LibraryTranslationRun()
    private static let identifierPrefix = LegacyIdentity.iOSBundleIdentifier + ".lyrics.library."
    private static let title = String(localized: "Translating lyrics")

    enum Mode { case idle, requesting, foreground, continued }
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var activityIssue: String?
    private var requestID: String?
    private var activityID: String?
    private var lastState: TranslationActivityAttributes.ContentState?
    private var work: Task<Void, Never>?
    private var continued: BGContinuedProcessingTask?
    private var observation: AnyCancellable?

    private init() {}

    func endInterruptedActivities() {
        for activity in Activity<TranslationActivityAttributes>.activities {
            let id = activity.id
            Task { await Self.endActivity(id) }
        }
    }

    private func requestBackgroundTime() {
        guard BackgroundTaskPolicy.isEnabled, UIApplication.shared.applicationState == .active,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let id = Self.identifierPrefix + UUID().uuidString
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask,
                      Self.shared.requestID == id, BackgroundTaskPolicy.isEnabled else {
                    if Self.shared.requestID == id { Self.shared.mode = .foreground }
                    task.setTaskCompleted(success: false)
                    return
                }
                Self.shared.attach(task)
            }
        }
        guard registered else {
            OpenTuneLog.background.error("Could not register continued lyrics processing")
            return
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: id, title: Self.title, subtitle: String(localized: "Preparing lyrics")
        )
        // The handler only attaches to the current run; a queued grant never starts another batch.
        request.strategy = .queue
        requestID = id
        mode = .requesting
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            OpenTuneLog.background.error("Lyrics background request failed: \((error as NSError).code)")
            requestID = nil
            mode = .foreground
        }
    }

    func start(_ tiers: [(priority: LyricsTranslationPriority, songs: [Song])]) {
        guard work == nil else { return }
        let manager = LyricsTranslationManager.shared
        mode = .foreground
        showActivity()
        requestBackgroundTime()
        observation = NotificationCenter.default.publisher(for: LyricsTranslationManager.preparationDidChangeNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateProgress() }
            }
        work = Task {
            guard !Task.isCancelled else { return }
            if manager.isUserInitiatedRunActive {
                await manager.waitUntilIdle()
            } else {
                await manager.translateAllLibraryLyrics(tiers)
            }
            guard !Task.isCancelled else { return }
            let snapshot = manager.preparationSnapshot()
            finish(success: snapshot.pending == 0 && !snapshot.isRunning)
        }
    }

    func pause() {
        work?.cancel()
        LyricsTranslationManager.shared.pauseLibraryTranslation()
        finish(success: false)
    }

    private func attach(_ task: BGContinuedProcessingTask) {
        continued = task
        mode = .continued
        task.progress.totalUnitCount = 1_000
        task.progress.completedUnitCount = 0
        let identity = ObjectIdentifier(task)
        task.expirationHandler = { @Sendable in
            Task { @MainActor in
                guard let current = Self.shared.continued, ObjectIdentifier(current) == identity else { return }
                Self.shared.pause()
            }
        }
        updateProgress()
    }

    func becameActive() {
        guard mode != .idle, activityIssue != nil else { return }
        showActivity()
    }

    // A background-time grant doesn't confirm that iOS presented its task UI.
    // Keep the song-level activity alive until the batch finishes or pauses.
    func showActivity() {
        guard activityID == nil, mode != .idle else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            activityIssue = String(localized: "Enable Live Activities for Listenify in iPhone Settings.")
            return
        }
        let state = Self.activityState(LyricsTranslationManager.shared.preparationSnapshot())
        do {
            let activity = try Activity.request(
                attributes: TranslationActivityAttributes(),
                content: Self.content(state),
                pushType: nil
            )
            activityID = activity.id
            lastState = state
            activityIssue = nil
        } catch {
            OpenTuneLog.background.error("Lyrics Live Activity failed: \((error as NSError).code)")
            activityIssue = String(localized: "iOS couldn’t start the Live Activity. Translation is still running.")
        }
    }

    private static func activityState(_ snapshot: TranslationPreparationSnapshot) -> TranslationActivityAttributes.ContentState {
        let song = snapshot.songs.max { $0.completedLines < $1.completedLines }
        let units = snapshot.progressUnits
        let hasBatch = snapshot.batchProcessed < snapshot.batchTotal
        return .init(
            checked: hasBatch ? snapshot.batchProcessed : 0,
            total: hasBatch ? snapshot.batchTotal : 0,
            fraction: hasBatch ? Double(units.completed) / Double(units.total) : 0,
            song: song.map { String($0.title.prefix(100)) },
            lines: song?.completedLines ?? 0, totalLines: song?.totalLines ?? 0
        )
    }

    private static func content(_ state: TranslationActivityAttributes.ContentState) -> ActivityContent<TranslationActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: Date().addingTimeInterval(180), relevanceScore: 100)
    }

    private func dismissActivity() {
        guard let id = activityID else { return }
        activityID = nil
        lastState = nil
        Task { await Self.endActivity(id) }
    }

    nonisolated private static func endActivity(_ id: String) async {
        let activity = Activity<TranslationActivityAttributes>.activities.first { $0.id == id }
        await activity?.end(nil, dismissalPolicy: .immediate)
    }

    nonisolated private static func updateActivity(_ id: String, content: ActivityContent<TranslationActivityAttributes.ContentState>) async {
        let activity = Activity<TranslationActivityAttributes>.activities.first { $0.id == id }
        await activity?.update(content)
    }

    private func updateProgress() {
        let snapshot = LyricsTranslationManager.shared.preparationSnapshot()
        if let id = activityID, snapshot.isRunning {
            let state = Self.activityState(snapshot)
            if state != lastState {
                lastState = state
                Task { await Self.updateActivity(id, content: Self.content(state)) }
            }
        }
        guard let continued else { return }
        guard BackgroundTaskPolicy.isEnabled else {
            endBackgroundTime(success: false)
            mode = .foreground
            return
        }
        guard snapshot.batchProcessed < snapshot.batchTotal else { return }
        let units = snapshot.progressUnits
        continued.progress.totalUnitCount = units.total
        continued.progress.completedUnitCount = max(continued.progress.completedUnitCount, units.completed)
        let subtitle = String(localized: "\(snapshot.batchProcessed) of \(snapshot.batchTotal) songs checked")
        if continued.subtitle != subtitle { continued.updateTitle(Self.title, subtitle: subtitle) }
    }

    private func endBackgroundTime(success: Bool) {
        if let continued {
            continued.expirationHandler = nil
            if success { continued.progress.completedUnitCount = continued.progress.totalUnitCount }
            continued.setTaskCompleted(success: success)
            self.continued = nil
        } else if let requestID {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: requestID)
        }
        requestID = nil
    }

    private func finish(success: Bool) {
        observation = nil
        dismissActivity()
        activityIssue = nil
        endBackgroundTime(success: success)
        work = nil
        mode = .idle
    }
}
