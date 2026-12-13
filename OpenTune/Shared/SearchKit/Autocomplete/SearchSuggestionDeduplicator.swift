import Foundation

/// Drops duplicate suggestions gathered across history, index, and provider feeds.
/// Three duplicate classes lose to whichever suggestion arrived first — callers
/// must feed candidates in priority order:
///   1. same entity (any kind),
///   2. identical normalized or compact text (spacing/punctuation variants),
///   3. near-identical text within `maximumEditDistance` for longer keys
///      ("taylorswift" vs "taylor swift" style typos in history).
struct SearchSuggestionDeduplicator: Sendable {
    var maximumEditDistance: Int
    var minimumFuzzyLength: Int

    init(maximumEditDistance: Int = 1, minimumFuzzyLength: Int = 5) {
        self.maximumEditDistance = max(maximumEditDistance, 0)
        self.minimumFuzzyLength = max(minimumFuzzyLength, 2)
    }

    func deduplicate(_ suggestions: [SearchSuggestion]) -> [SearchSuggestion] {
        var accepted: [SearchSuggestion] = []
        accepted.reserveCapacity(suggestions.count)
        var acceptedKeys: [String] = []
        var seenKeys = Set<String>()
        var seenEntities = Set<String>()
        for suggestion in suggestions {
            let text = suggestion.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let entity = suggestion.entity, !seenEntities.insert(entity.id).inserted {
                continue
            }
            let key = effectiveKey(for: text)
            guard !key.isEmpty else { continue }
            let compact = key.filter { $0 != " " }
            if seenKeys.contains(key) || seenKeys.contains(compact) { continue }
            if isNearDuplicate(key, of: acceptedKeys) { continue }
            accepted.append(suggestion)
            acceptedKeys.append(key)
            seenKeys.insert(key)
            seenKeys.insert(compact)
        }
        return accepted
    }

    /// Normalized key, falling back to the exact key for symbol-only text.
    private func effectiveKey(for text: String) -> String {
        let normalized = SearchText.normalizedKey(text)
        return normalized.isEmpty ? SearchText.exactKey(text) : normalized
    }

    private func isNearDuplicate(_ key: String, of acceptedKeys: [String]) -> Bool {
        guard maximumEditDistance > 0, key.count >= minimumFuzzyLength else { return false }
        for existing in acceptedKeys {
            guard existing != key, existing.count >= minimumFuzzyLength else { continue }
            guard abs(existing.count - key.count) <= maximumEditDistance else { continue }
            if SearchEditDistance.distance(existing, key, limit: maximumEditDistance) != nil {
                return true
            }
        }
        return false
    }
}
