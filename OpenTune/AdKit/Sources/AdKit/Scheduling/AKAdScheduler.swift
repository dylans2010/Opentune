import Foundation

/// Event-driven advertisement scheduler. It keeps at most one sleeping task
/// per placement/format and never polls.
public actor AKAdScheduler {
    public typealias Handler = @Sendable (AKAdPlacement, AKAdType) async -> Void

    private let clock: @Sendable () -> Date
    private var handler: Handler?
    private var tasks: [String: Task<Void, Never>] = [:]
    private var scheduledDates: [String: Date] = [:]

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    public func setHandler(_ handler: @escaping Handler) {
        self.handler = handler
    }

    /// Schedules one preload/display opportunity. Replaces any earlier
    /// opportunity for the same placement and format.
    public func schedule(placement: AKAdPlacement, type: AKAdType, at date: Date) {
        let key = key(placement: placement, type: type)
        tasks[key]?.cancel()
        scheduledDates[key] = date
        let delay = max(0, date.timeIntervalSince(clock()))
        let nanoseconds = UInt64(min(delay, 86_400 * 30) * 1_000_000_000)
        let handler = self.handler
        tasks[key] = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.fire(key: key, placement: placement, type: type, handler: handler)
        }
    }

    public func schedule(placement: AKAdPlacement, type: AKAdType, after delay: TimeInterval) {
        schedule(placement: placement, type: type, at: clock().addingTimeInterval(max(0, delay)))
    }

    private func fire(key: String, placement: AKAdPlacement, type: AKAdType, handler: Handler?) async {
        guard tasks[key] != nil else { return }
        tasks[key] = nil
        scheduledDates[key] = nil
        await handler?(placement, type)
    }

    public func cancel(placement: AKAdPlacement, type: AKAdType) {
        let key = key(placement: placement, type: type)
        tasks[key]?.cancel()
        tasks[key] = nil
        scheduledDates[key] = nil
    }

    public func cancelAll() {
        for (_, task) in tasks {
            task.cancel()
        }
        tasks.removeAll()
        scheduledDates.removeAll()
    }

    public func nextScheduledDate() -> Date? {
        scheduledDates.values.min()
    }

    public func scheduledCount() -> Int {
        tasks.count
    }

    private func key(placement: AKAdPlacement, type: AKAdType) -> String {
        "\(placement.rawValue)|\(type.rawValue)"
    }
}
