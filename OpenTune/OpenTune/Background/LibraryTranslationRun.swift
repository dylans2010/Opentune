import BackgroundTasks
import Combine
import Foundation
import OpenTuneCore
import UIKit

/// Owns the explicit Settings action, independent of the view's lifetime.
@MainActor
final class LibraryTranslationRun: ObservableObject {
    static let shared = LibraryTranslationRun()
    private static let identifier = LegacyIdentity.iOSBundleIdentifier + ".lyrics.library"
    private static let title = String(localized: "Translating lyrics")

    enum Mode { case idle, requesting, foreground, continued }
    @Published private(set) var mode: Mode = .idle
    private var registered = false
    private var work: Task<Void, Never>?
    private var continued: BGContinuedProcessingTask?
    private var observation: AnyCancellable?

    private init() {}

    func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask,
                      Self.shared.mode == .requesting, BackgroundTaskPolicy.isEnabled else {
                    if Self.shared.mode == .requesting { Self.shared.mode = .foreground }
                    task.setTaskCompleted(success: false)
                    return
                }
                Self.shared.attach(task)
            }
        }
    }

    func start(_ tiers: [(priority: LyricsTranslationPriority, songs: [Song])]) {
        guard work == nil else { return }
        let manager = LyricsTranslationManager.shared
        mode = .foreground
        if registered, BackgroundTaskPolicy.isEnabled, UIApplication.shared.applicationState == .active,
           !ProcessInfo.processInfo.isLowPowerModeEnabled {
            let request = BGContinuedProcessingTaskRequest(
                identifier: Self.identifier, title: Self.title, subtitle: String(localized: "Preparing lyrics")
            )
            // Never enqueue a second copy to run later if iOS declines continued processing.
            request.strategy = .fail
            mode = .requesting
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                mode = .foreground
            }
        }
        work = Task {
            guard !Task.isCancelled else { return }
            await manager.translateAllLibraryLyrics(tiers)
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
        observation = NotificationCenter.default.publisher(for: LyricsTranslationManager.preparationDidChangeNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateProgress() }
            }
        updateProgress()
    }

    private func updateProgress() {
        guard let continued else { return }
        guard BackgroundTaskPolicy.isEnabled else {
            endBackgroundTime(success: false)
            mode = .foreground
            return
        }
        let snapshot = LyricsTranslationManager.shared.preparationSnapshot()
        guard snapshot.batchProcessed < snapshot.batchTotal else { return }
        let units = snapshot.progressUnits
        continued.progress.totalUnitCount = units.total
        continued.progress.completedUnitCount = max(continued.progress.completedUnitCount, units.completed)
        let subtitle = String(localized: "\(snapshot.batchProcessed) of \(snapshot.batchTotal) songs checked")
        if continued.subtitle != subtitle { continued.updateTitle(Self.title, subtitle: subtitle) }
    }

    private func endBackgroundTime(success: Bool) {
        observation = nil
        if let continued {
            continued.expirationHandler = nil
            if success { continued.progress.completedUnitCount = continued.progress.totalUnitCount }
            continued.setTaskCompleted(success: success)
            self.continued = nil
        } else if mode == .requesting {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
        }
    }

    private func finish(success: Bool) {
        endBackgroundTime(success: success)
        work = nil
        mode = .idle
    }
}
