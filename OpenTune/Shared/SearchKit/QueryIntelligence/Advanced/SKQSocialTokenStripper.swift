import Foundation

/// Removes social-media decorations from a query: "@handle" mentions and
/// "#hashtags" are dropped, with the hashtag word kept as an optional term.
struct SKQSocialTokenStripper: Sendable {
    struct Result: Hashable, Sendable {
        /// Query with decorations removed.
        var text: String
        /// Words that came from hashtags, usable as extra terms.
        var tags: [String]
        /// Handles that came from mentions.
        var handles: [String]
    }

    func strip(_ text: String) -> Result {
        var words: [String] = []
        var tags: [String] = []
        var handles: [String] = []
        for token in text.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let value = String(token)
            if value.hasPrefix("#"), value.count > 1 {
                tags.append(String(value.dropFirst()))
            } else if value.hasPrefix("@"), value.count > 1 {
                handles.append(String(value.dropFirst()))
            } else {
                words.append(value)
            }
        }
        return Result(text: words.joined(separator: " "), tags: tags, handles: handles)
    }

    /// True when the query carried any decoration.
    func hasDecorations(_ text: String) -> Bool {
        let result = strip(text)
        return !result.tags.isEmpty || !result.handles.isEmpty
    }

    /// All searchable terms, decorations expanded.
    func terms(_ text: String) -> [String] {
        let result = strip(text)
        var values = result.text.split(separator: " ").map(String.init)
        values.append(contentsOf: result.tags)
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
