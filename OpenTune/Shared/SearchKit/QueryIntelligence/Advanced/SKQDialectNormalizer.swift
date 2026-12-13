import Foundation

/// Rewrites regional spellings and common shorthand to one canonical form so
/// "favourite colour" and "favorite color" reach the same index terms.
struct SKQDialectNormalizer: Sendable {
    private static let replacements: [String: String] = [
        "colour": "color", "colours": "colors", "coloured": "colored",
        "favourite": "favorite", "favourites": "favorites",
        "theatre": "theater", "centre": "center", "metre": "meter",
        "grey": "gray", "realise": "realize", "realised": "realized",
        "organise": "organize", "organised": "organized",
        "recognise": "recognize", "apologise": "apologize",
        "aluminium": "aluminum", "jewellery": "jewelry", "defence": "defense",
        "catalogue": "catalog", "programme": "program", "analyse": "analyze",
        "travelling": "traveling", "cancelled": "canceled",
        "ft": "feat", "ft.": "feat", "f/": "feat"
    ]

    /// Word-replaced text; separators and capitalisation of the first word
    /// are preserved well enough for matching.
    func normalize(_ text: String) -> String {
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
        return tokens.map { token -> String in
            let key = token.lowercased()
            let stripped = key.trimmingCharacters(in: CharacterSet.punctuationCharacters)
            guard let replacement = Self.replacements[stripped] else { return String(token) }
            var result = String(token)
            if let range = result.range(of: stripped, options: .caseInsensitive) {
                result.replaceSubrange(range, with: replacement)
            }
            return result
        }
        .joined(separator: " ")
    }

    /// True when the text contained at least one rewritten token.
    func changes(_ text: String) -> Bool {
        normalize(text).lowercased() != text.lowercased()
    }
}
