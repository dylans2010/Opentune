import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
protocol BackgroundTaskHost: AnyObject {
    func beginTask(named name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> Int?
    func endTask(_ identifier: Int)
}

#if canImport(UIKit) && !os(watchOS)
@MainActor
final class ApplicationBackgroundTaskHost: BackgroundTaskHost {
    func beginTask(named name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> Int? {
        let identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { expiration() }
        }
        return identifier == .invalid ? nil : identifier.rawValue
    }

    func endTask(_ identifier: Int) {
        UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: identifier))
    }
}
#endif

@MainActor
final class BackgroundExecutionManager {
    private struct Entry {
        let name: String
        let hostIdentifier: Int?
        let work: Task<Void, Never>
        let watchdog: Task<Void, Never>
    }

    private let coordinator: PerformanceCoordinator
    private let host: (any BackgroundTaskHost)?
    private var active: [UUID: Entry] = [:]
    private(set) var completedCount = 0
    private(set) var expiredCount = 0
    var onExpiration: (@MainActor (_ name: String) -> Void)?

    init(coordinator: PerformanceCoordinator, host: (any BackgroundTaskHost)?) {
        self.coordinator = coordinator
        self.host = host
    }

    var activeNames: [String] { active.values.map(\.name).sorted() }

    @discardableResult
    func perform(
        _ name: String,
        timeout: TimeInterval = 20,
        operation: @escaping @MainActor @Sendable () async -> Void
    ) -> Task<Void, Never> {
        let id = UUID()
        let hostIdentifier = host?.beginTask(named: name) { [weak self] in self?.expire(id) }
        let work = Task { [weak self] in
            await operation()
            self?.finish(id)
        }
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.expire(id)
        }
        active[id] = Entry(name: name, hostIdentifier: hostIdentifier, work: work, watchdog: watchdog)
        publishPending()
        return work
    }

    func cancelAll() {
        for id in Array(active.keys) { expire(id) }
    }

    private func finish(_ id: UUID) {
        guard let entry = active.removeValue(forKey: id) else { return }
        completedCount += 1
        end(entry)
    }

    private func expire(_ id: UUID) {
        guard let entry = active.removeValue(forKey: id) else { return }
        expiredCount += 1
        entry.work.cancel()
        onExpiration?(entry.name)
        end(entry)
    }

    private func end(_ entry: Entry) {
        entry.watchdog.cancel()
        if let identifier = entry.hostIdentifier { host?.endTask(identifier) }
        publishPending()
    }

    private func publishPending() {
        let count = active.count
        coordinator.update { $0.context.pendingBackgroundOperations = count }
    }
}
