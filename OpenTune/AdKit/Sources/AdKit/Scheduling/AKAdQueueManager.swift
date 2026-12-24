import Foundation

/// Bounded, expiry-aware preloaded advertisement cache. It never grows without
/// limit and releases expired assets.
public actor AKAdQueueManager {
    private let clock: @Sendable () -> Date
    private var items: [AKAdResponse] = []
    private var maximumCount: Int

    public init(maximumCount: Int = 4, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.maximumCount = max(0, min(maximumCount, 8))
        self.clock = clock
    }

    public func configure(maximumCount: Int) {
        self.maximumCount = max(0, min(maximumCount, 8))
        if items.count > self.maximumCount {
            items = Array(items.prefix(self.maximumCount))
        }
    }

    @discardableResult
    public func enqueue(_ response: AKAdResponse) -> Bool {
        purgeExpired()
        guard maximumCount > 0, items.count < maximumCount else { return false }
        guard !items.contains(where: { $0.placement == response.placement && $0.adType == response.adType }) else {
            return false
        }
        items.append(response)
        return true
    }

    public func dequeue(placement: AKAdPlacement, type: AKAdType, now: Date? = nil) -> AKAdResponse? {
        let current = now ?? clock()
        purgeExpired(now: current)
        guard let index = items.firstIndex(where: { $0.placement == placement && $0.adType == type && !$0.isExpired(at: current) }) else {
            return nil
        }
        return items.remove(at: index)
    }

    public func peekAll(now: Date? = nil) -> [AKAdResponse] {
        let current = now ?? clock()
        purgeExpired(now: current)
        return items
    }

    public func count(now: Date? = nil) -> Int {
        let current = now ?? clock()
        purgeExpired(now: current)
        return items.count
    }

    public func contains(placement: AKAdPlacement, type: AKAdType, now: Date? = nil) -> Bool {
        let current = now ?? clock()
        purgeExpired(now: current)
        return items.contains { $0.placement == placement && $0.adType == type && !$0.isExpired(at: current) }
    }

    public func purgeExpired(now: Date? = nil) {
        let current = now ?? clock()
        items.removeAll { $0.isExpired(at: current) }
    }

    public func removeAll() {
        items.removeAll()
    }
}
