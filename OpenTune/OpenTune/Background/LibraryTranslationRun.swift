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
    @Published private(set) var review: (checked: Int, total: Int)?
    @Published private(set) var unresolved: Int?
    private var requestID: String?
    private var work: Task<Void, Never>?
    /// Holds a `BGContinuedProcessingTask` on iOS 26 and later; always nil earlier.
    private var continued: Any?
    private var observation: AnyCancellable?

    private init() {}

    private func requestBackgroundTime() {
        guard #available(iOS 26.0, *) else { return }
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

    func start(_ tiers: [(priority: LyricsTranslationPriority, songs: [Song])], library: Library) {
        guard work == nil else { return }
        let manager = LyricsTranslationManager.shared
        unresolved = nil
        mode = .foreground
        requestBackgroundTime()
        observation = NotificationCenter.default.publisher(for: LyricsTranslationManager.preparationDidChangeNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateProgress() }
            }
        work = Task {
            guard !Task.isCancelled else { return }
            let songs = library.allLibrarySongs
            let missing = await manager.translateAndVerifyLibrary(tiers, librarySongs: songs) { checked, total in
                guard !Task.isCancelled else { return }
                await self.updateReview(checked: checked, total: total)
            }
            guard !Task.isCancelled else { return }
            let current = Set(library.allLibrarySongs.map(\.videoId))
            let verified = Set(songs.map(\.videoId)).subtracting(missing)
            let remaining = current.subtracting(verified).count
            unresolved = remaining
            let snapshot = manager.preparationSnapshot()
            finish(success: remaining == 0 && snapshot.pending == 0 && !snapshot.isRunning)
        }
    }

    func pause() {
        work?.cancel()
        LyricsTranslationManager.shared.pauseLibraryTranslation()
        finish(success: false)
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        continued = task
        mode = .continued
        task.progress.totalUnitCount = 10_000
        task.progress.completedUnitCount = 0
        let identity = ObjectIdentifier(task)
        task.expirationHandler = { @Sendable in
            Task { @MainActor in
                guard let current = Self.shared.continued as? BGContinuedProcessingTask,
                      ObjectIdentifier(current) == identity else { return }
                Self.shared.pause()
            }
        }
        updateProgress()
    }

    private func updateReview(checked: Int, total: Int) {
        review = total > 0 ? (checked, total) : nil
        updateProgress()
    }

    private func updateProgress() {
        guard #available(iOS 26.0, *), let continued = continued as? BGContinuedProcessingTask else { return }
        guard BackgroundTaskPolicy.isEnabled else {
            endBackgroundTime(success: false)
            mode = .foreground
            return
        }
        let subtitle: String
        let completed: Int64
        if let review {
            completed = 9_000 + Int64(review.checked) * 999 / Int64(review.total)
            subtitle = String(localized: "Verifying \(review.checked) of \(review.total) songs")
        } else {
            let snapshot = LyricsTranslationManager.shared.preparationSnapshot()
            guard snapshot.batchTotal > 0 else { return }
            let units = snapshot.progressUnits
            completed = 9_000 * units.completed / units.total
            subtitle = String(localized: "\(snapshot.batchProcessed) of \(snapshot.batchTotal) songs checked")
        }
        continued.progress.completedUnitCount = max(continued.progress.completedUnitCount, completed)
        if continued.subtitle != subtitle { continued.updateTitle(Self.title, subtitle: subtitle) }
    }

    private func endBackgroundTime(success: Bool) {
        if #available(iOS 26.0, *), let continued = continued as? BGContinuedProcessingTask {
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
        review = nil
        endBackgroundTime(success: success)
        work = nil
        mode = .idle
    }
}
