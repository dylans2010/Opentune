import Foundation

/// A small, thread-safe bridge for personalisation learned by the app's local
/// intelligence kit. SearchKit stays Foundation-only: the host pushes a bounded
/// map of affinity values, and ranking reads it synchronously.
///
/// Values are in [-1, 1]. They only break ties inside a relevance tier, so an
/// exact match can never be displaced by personalisation.
final class SearchExternalAffinity: @unchecked Sendable {
    static let shared = SearchExternalAffinity()

    private let lock = NSLock()
    private var values: [String: Double] = [:]

    func replace(_ newValues: [String: Double]) {
        lock.lock()
        values = newValues
        lock.unlock()
    }

    func value(for identifier: String) -> Double {
        guard !identifier.isEmpty else { return 0 }
        lock.lock()
        let value = values[identifier] ?? 0
        lock.unlock()
        return value
    }

    func clear() {
        lock.lock()
        values.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }
}
