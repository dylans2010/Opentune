import Foundation

/// Abandoned-query detection: a query that was issued but not resolved within
/// `abandonmentAfter` is flagged as abandoned — either results failed the user
/// or they left mid-flow. The log hands the abandoned set back to callers so
/// they can retry, suggest, or measure drop-off.
struct SearchAbandonedQueryLog: Codable, Sendable {
    struct Pending: Codable, Hashable, Sendable {
        var key: String
        var text: String
        var firstAt: Date
        var lastAt: Date
        var issueCount: Int
    }

    var abandonmentAfter: TimeInterval
    var maximumPending: Int
    private(set) var pending: [String: Pending]

    init(
        abandonmentAfter: TimeInterval = 10 * 60,
        maximumPending: Int = 200,
        pending: [String: Pending] = [:]
    ) {
        self.abandonmentAfter = max(abandonmentAfter, 30)
        self.maximumPending = max(maximumPending, 8)
        self.pending = pending
    }

    private enum CodingKeys: String, CodingKey {
        case abandonmentAfter
        case maximumPending
        case pending
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            abandonmentAfter: try container.decodeIfPresent(TimeInterval.self, forKey: .abandonmentAfter) ?? 10 * 60,
            maximumPending: try container.decodeIfPresent(Int.self, forKey: .maximumPending) ?? 200,
            pending: try container.decodeIfPresent([String: Pending].self, forKey: .pending) ?? [:]
        )
    }

    private static func key(for query: String) -> String {
        let normalized = SearchText.normalizedKey(query)
        return normalized.isEmpty ? SearchText.exactKey(query) : normalized
    }

    /// Records an issued (submitted) query awaiting resolution.
    mutating func noteIssued(_ query: String, at now: Date = Date()) {
        let key = Self.key(for: query)
        guard !key.isEmpty else { return }
        if var item = pending[key] {
            item.lastAt = now
            item.issueCount += 1
            pending[key] = item
        } else {
            pending[key] = Pending(key: key, text: query, firstAt: now, lastAt: now, issueCount: 1)
        }
        if pending.count > maximumPending { evictOldest() }
    }

    /// Resolves a pending query after a selection; returns true when a pending
    /// entry existed (i.e. the selection closed an open loop).
    @discardableResult
    mutating func noteResolved(_ query: String) -> Bool {
        pending.removeValue(forKey: Self.key(for: query)) != nil
    }

    /// Pending queries idle longer than `abandonmentAfter`, most-retried first.
    func abandoned(at now: Date = Date()) -> [Pending] {
        let cutoff = now.addingTimeInterval(-abandonmentAfter)
        return pending.values
            .filter { $0.lastAt < cutoff }
            .sorted { $0.issueCount == $1.issueCount ? $0.lastAt < $1.lastAt : $0.issueCount > $1.issueCount }
    }

    /// Removes and returns the abandoned set — call after surfacing them so
    /// they are not flagged twice.
    @discardableResult
    mutating func reap(at now: Date = Date()) -> [Pending] {
        let items = abandoned(at: now)
        for item in items {
            pending.removeValue(forKey: item.key)
        }
        return items
    }

    private mutating func evictOldest() {
        let victims = pending.values
            .sorted { $0.lastAt < $1.lastAt }
            .prefix(pending.count - maximumPending)
        for victim in victims {
            pending.removeValue(forKey: victim.key)
        }
    }
}
