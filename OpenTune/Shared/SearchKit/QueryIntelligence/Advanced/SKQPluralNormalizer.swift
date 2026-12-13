import Foundation

/// Reduces a plural to the singular form the index most likely stores, but
/// only for words where that is safe ("songs" → "song", "hits" → "hit").
struct SKQPluralNormalizer: Sendable {
    /// Words whose plural form is part of a real title, so it must be kept.
    private static let protected: Set<String> = [
        "blues", "beatles", "stones", "wings", "kinks", "clash", "doors",
        "smiths", "pixies", "carpenters", "eagles", "news", "lens", "series"
    ]

    /// Singular form of a word, or the word unchanged.
    func singular(_ word: String) -> String {
        let lower = word.lowercased()
        if Self.protected.contains(lower) { return word }
        guard lower.count > 3 else { return word }
        if lower.hasSuffix("ies"), lower.count > 4 {
            return String(word.dropLast(3)) + "y"
        }
        if lower.hasSuffix("ses") || lower.hasSuffix("xes") || lower.hasSuffix("ches") || lower.hasSuffix("shes") {
            return String(word.dropLast(2))
        }
        if lower.hasSuffix("s"), !lower.hasSuffix("ss"), !lower.hasSuffix("us"), !lower.hasSuffix("'s") {
            return String(word.dropLast())
        }
        return word
    }

    /// Text with every safe plural singularised.
    func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map { singular(String($0)) }
            .joined(separator: " ")
    }

    /// Both forms for one word, original first.
    func variants(of word: String) -> [String] {
        let single = singular(word)
        return single == word ? [word] : [word, single]
    }
}
