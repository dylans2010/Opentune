import Foundation

/// One trending query with its decayed score.
struct SearchTrendingQuery: Hashable, Sendable {
    var text: String
    var normalizedKey: String
    var score: Double
    var uses: Int
    var lastSeen: Date
}

/// Scores recently issued queries with exponential time-decay so the autocomplete
/// engine can surface "trending for me" completions. Each recorded use contributes
/// `0.5^(age/halfLife)` to the query's score; storage is bounded both in retained
/// timestamps per query and in distinct queries.
actor SearchTrendingScorer {
    private struct Record {
        var text: String
        var timestamps: [Date]
    }

    let halfLife: TimeInterval
    let maximumQueries: Int
    private let maximumTimestamps = 32
    private var records: [String: Record] = [:]

    init(halfLife: TimeInterval = 6 * 3600, maximumQueries: Int = 400) {
        self.halfLife = max(halfLife, 60)
        self.maximumQueries = max(maximumQueries, 16)
    }

    func record(_ query: String, at date: Date = Date()) {
        let text = SearchText.collapseWhitespace(query)
        let key = SearchText.normalizedKey(text)
        guard !key.isEmpty else { return }
        var record = records[key] ?? Record(text: text, timestamps: [])
        record.text = text
        record.timestamps.append(date)
        if record.timestamps.count > maximumTimestamps {
            record.timestamps.removeFirst(record.timestamps.count - maximumTimestamps)
        }
        records[key] = record
        if records.count > maximumQueries {
            evictWeakest(now: date)
        }
    }

    func score(for query: String, now: Date = Date()) -> Double {
        let key = SearchText.normalizedKey(query)
        guard let record = records[key] else { return 0 }
        return decayedScore(record, now: now)
    }

    /// Highest-scoring queries right now.
    func trending(now: Date = Date(), limit: Int = 8) -> [SearchTrendingQuery] {
        records
            .map { key, record in
                SearchTrendingQuery(
                    text: record.text,
                    normalizedKey: key,
                    score: decayedScore(record, now: now),
                    uses: record.timestamps.count,
                    lastSeen: record.timestamps.max() ?? now
                )
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.lastSeen > $1.lastSeen }
            .prefix(max(limit, 0))
            .map { $0 }
    }

    /// Drop queries with no use inside `interval`.
    func prune(olderThan interval: TimeInterval = 30 * 24 * 3600, now: Date = Date()) {
        records = records.filter { _, record in
            record.timestamps.contains { now.timeIntervalSince($0) < interval }
        }
    }

    var trackedQueries: Int { records.count }

    private func decayedScore(_ record: Record, now: Date) -> Double {
        record.timestamps.reduce(0) { $0 + pow(0.5, max(now.timeIntervalSince($1), 0) / halfLife) }
    }

    private func evictWeakest(now: Date) {
        guard let weakest = records.min(by: {
            decayedScore($0.value, now: now) < decayedScore($1.value, now: now)
        }) else { return }
        records.removeValue(forKey: weakest.key)
    }
}
