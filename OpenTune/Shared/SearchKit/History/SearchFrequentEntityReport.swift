import Foundation

/// Top-tapped-entities report over a rolling window — "what do you actually
/// open from search lately", aggregated from history entries alone.
struct SearchFrequentEntityReport: Sendable {
    struct Row: Sendable, Hashable {
        var entityID: String
        var title: String
        var kind: SearchEntityKind
        var selections: Int
        var lastAt: Date
        /// Recency-weighted score: each selection counts fully at `lastAt`
        /// and halves every `halfLife`.
        var score: Double
    }

    static let defaultWindow: TimeInterval = 30 * 24 * 3600
    static let defaultHalfLife: TimeInterval = 14 * 24 * 3600

    var generatedAt: Date
    var window: TimeInterval
    var rows: [Row]

    static func report(
        entries: [SearchHistoryEntry],
        now: Date = Date(),
        window: TimeInterval = SearchFrequentEntityReport.defaultWindow,
        halfLife: TimeInterval = SearchFrequentEntityReport.defaultHalfLife,
        kinds: Set<SearchEntityKind>? = nil,
        limit: Int = 10
    ) -> SearchFrequentEntityReport {
        let cutoff = now.addingTimeInterval(-window)
        var totals: [String: Row] = [:]
        for entry in entries {
            guard let entity = entry.entity, entry.date >= cutoff else { continue }
            if let kinds, !kinds.contains(entity.kind) { continue }
            var row = totals[entity.id]
                ?? Row(entityID: entity.id, title: entity.title, kind: entity.kind, selections: 0, lastAt: .distantPast, score: 0)
            let weight = Double(max(1, entry.selectionCount))
            row.selections += max(1, entry.selectionCount)
            if entry.date > row.lastAt { row.lastAt = entry.date }
            let age = max(0, now.timeIntervalSince(entry.date))
            row.score += weight * exp(-log(2) * age / max(halfLife, 60))
            totals[entity.id] = row
        }
        let rows = totals.values.sorted {
            $0.score == $1.score ? $0.title < $1.title : $0.score > $1.score
        }
        return SearchFrequentEntityReport(generatedAt: now, window: window, rows: Array(rows.prefix(limit)))
    }

    /// Ranked ids only — the shape ranking code usually wants.
    var rankedEntityIDs: [String] { rows.map(\.entityID) }

    func score(for entityID: String) -> Double {
        rows.first { $0.entityID == entityID }?.score ?? 0
    }
}
