import Foundation
import os

/// One sampled query that produced no results.
struct SearchZeroResultEntry: Hashable, Sendable {
    var normalizedKey: String
    var displayText: String
    var occurrences: Int
    var firstSeen: Date
    var lastSeen: Date
    /// How many occurrences went all the way to remote providers.
    var remoteAttemptedCount: Int
    var categories: Set<SearchCategory>
}

/// Bounded sampler of zero-result queries: the top-N texts that failed most
/// often, kept for diagnostics and for feeding query-correction heuristics.
/// Queries are keyed by normalized text so casing/punctuation variants fold
/// together; when full, the least-frequent oldest entry is evicted.
final class SearchZeroResultSampler: Sendable {
    private struct State {
        var entries: [String: SearchZeroResultEntry] = [:]
    }

    let capacity: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(capacity: Int = 50) {
        self.capacity = max(capacity, 4)
    }

    var sampled: Int { state.withLock { $0.entries.count } }

    func record(query: String, category: SearchCategory = .all, remoteAttempted: Bool = false, at date: Date = Date()) {
        let trimmed = SearchText.collapseWhitespace(query)
        guard !trimmed.isEmpty else { return }
        let key = SearchText.normalizedKey(trimmed)
        let storageKey = key.isEmpty ? SearchText.exactKey(trimmed) : key
        guard !storageKey.isEmpty else { return }
        state.withLock { state in
            var entry = state.entries[storageKey] ?? SearchZeroResultEntry(
                normalizedKey: storageKey, displayText: trimmed, occurrences: 0,
                firstSeen: date, lastSeen: date, remoteAttemptedCount: 0, categories: []
            )
            entry.occurrences += 1
            entry.lastSeen = date
            entry.displayText = trimmed
            if remoteAttempted { entry.remoteAttemptedCount += 1 }
            entry.categories.insert(category)
            state.entries[storageKey] = entry
            evictIfNeeded(&state)
        }
    }

    /// Most frequently failing queries, most recent breaking ties.
    func topFailures(limit: Int = 10) -> [SearchZeroResultEntry] {
        state.withLock { state in
            Array(
                state.entries.values
                    .sorted { lhs, rhs in
                        lhs.occurrences != rhs.occurrences
                            ? lhs.occurrences > rhs.occurrences
                            : lhs.lastSeen > rhs.lastSeen
                    }
                    .prefix(max(limit, 0))
            )
        }
    }

    func entry(for query: String) -> SearchZeroResultEntry? {
        let key = SearchText.normalizedKey(query)
        let storageKey = key.isEmpty ? SearchText.exactKey(query) : key
        return state.withLock { $0.entries[storageKey] }
    }

    func reset() {
        state.withLock { $0 = State() }
    }

    private func evictIfNeeded(_ state: inout State) {
        guard state.entries.count > capacity else { return }
        guard let weakest = state.entries.min(by: { lhs, rhs in
            lhs.value.occurrences != rhs.value.occurrences
                ? lhs.value.occurrences < rhs.value.occurrences
                : lhs.value.lastSeen < rhs.value.lastSeen
        }) else { return }
        state.entries.removeValue(forKey: weakest.key)
    }
}
