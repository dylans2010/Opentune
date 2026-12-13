import Foundation

/// History deduplication by normalized text with retention of the newest
/// timestamp: "Taylor Swift", "taylor  swift" and "TAYLOR SWIFT" collapse into
/// a single entry whose date is the latest sighting and whose selectionCount
/// is the sum of every collapsed copy.
enum SearchHistoryDeduper {
    /// Identity used to collapse entries: entities by `entity.id`, queries by
    /// their normalized text so cosmetic differences can't fork the record.
    static func dedupKey(for entry: SearchHistoryEntry) -> String {
        switch entry.content {
        case let .entity(entity):
            return "entity:\(entity.id)"
        case let .query(text):
            let key = SearchText.normalizedKey(text)
            return "query:" + (key.isEmpty ? SearchText.exactKey(text) : key)
        }
    }

    /// Collapses duplicates, keeping first-occurrence ordering (the list is
    /// conventionally newest-first) and merging dates/counts into the survivor.
    static func deduplicated(_ entries: [SearchHistoryEntry]) -> [SearchHistoryEntry] {
        var order: [String] = []
        var merged: [String: SearchHistoryEntry] = [:]
        for entry in entries {
            let key = dedupKey(for: entry)
            if var existing = merged[key] {
                existing.date = max(existing.date, entry.date)
                existing.selectionCount = max(1, existing.selectionCount + entry.selectionCount - 1)
                merged[key] = existing
            } else {
                order.append(key)
                merged[key] = entry
            }
        }
        return order.compactMap { merged[$0] }
    }

    /// Keys appearing more than once — diagnostics for a suspect source list.
    static func duplicateKeys(in entries: [SearchHistoryEntry]) -> Set<String> {
        var seen = Set<String>()
        var duplicates = Set<String>()
        for entry in entries {
            let key = dedupKey(for: entry)
            if !seen.insert(key).inserted { duplicates.insert(key) }
        }
        return duplicates
    }
}
