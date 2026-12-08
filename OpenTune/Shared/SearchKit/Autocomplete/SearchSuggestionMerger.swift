import Foundation

struct SearchSuggestionMerger: Sendable {
    private static let originOrder: [SearchSuggestion.Origin] = [.history, .library, .index, .provider]

    func merge(
        input: String,
        history: [SearchSuggestion],
        local: [SearchSuggestion],
        provider: [String],
        limit: Int
    ) -> [SearchSuggestion] {
        guard limit > 0 else { return [] }
        let inputKey = SearchText.normalizedKey(input)
        let inputExact = SearchText.exactKey(input)
        let remote = provider.map { SearchSuggestion(text: $0, origin: .provider, entity: nil) }
        let pool = history.map { Self.retagged($0, as: .history) } + local + remote
        var seenTexts = Set<String>()
        var seenEntities = Set<String>()
        var merged: [SearchSuggestion] = []
        for origin in Self.originOrder {
            for suggestion in pool where suggestion.origin == origin {
                let text = suggestion.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let normalized = SearchText.normalizedKey(text)
                let key = normalized.isEmpty ? SearchText.exactKey(text) : normalized
                if let entity = suggestion.entity {
                    guard seenEntities.insert(entity.id).inserted else { continue }
                    guard seenTexts.insert(key + "\u{1F}" + entity.kind.rawValue).inserted else { continue }
                } else {
                    if key == inputKey || SearchText.exactKey(text) == inputExact { continue }
                    guard seenTexts.insert(key).inserted else { continue }
                }
                merged.append(suggestion)
                if merged.count == limit { return merged }
            }
        }
        return merged
    }

    private static func retagged(_ suggestion: SearchSuggestion, as origin: SearchSuggestion.Origin) -> SearchSuggestion {
        var copy = suggestion
        copy.origin = origin
        return copy
    }
}
