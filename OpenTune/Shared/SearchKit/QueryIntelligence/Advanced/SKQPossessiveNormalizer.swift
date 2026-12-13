import Foundation

/// Turns possessives into their base name so "Beyoncé's album" matches the
/// artist "Beyoncé" without a fuzzy edit.
struct SKQPossessiveNormalizer: Sendable {
    /// Text with English and apostrophe-free possessives removed.
    func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map { strip(String($0)) }
            .joined(separator: " ")
    }

    /// One word with its possessive suffix removed.
    func strip(_ word: String) -> String {
        var result = word
        let suffixes = ["'s", "’s", "s'", "s’"]
        for suffix in suffixes where result.lowercased().hasSuffix(suffix) {
            result = String(result.dropLast(suffix.count))
            break
        }
        return result
    }

    /// True when the text contained a possessive.
    func hasPossessive(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("'s") || lower.contains("’s") || lower.contains("s'")
    }

    /// The owner named before a possessive, when it is the whole query's head.
    func owner(in text: String) -> String? {
        guard hasPossessive(text) else { return nil }
        let tokens = text.split(whereSeparator: { $0 == " " }).map(String.init)
        guard let index = tokens.firstIndex(where: { hasPossessive($0) }) else { return nil }
        return strip(tokens[index])
    }
}
