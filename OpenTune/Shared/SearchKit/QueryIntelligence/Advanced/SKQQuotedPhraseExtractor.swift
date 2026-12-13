import Foundation

/// Extracts quoted phrases ("dancing in the dark") and returns the rest of
/// the query, so a quoted title is matched exactly instead of fuzzy.
struct SKQQuotedPhraseExtractor: Sendable {
    struct Result: Hashable, Sendable {
        var phrases: [String]
        var remainder: String
    }

    private static let delimiters: Set<Character> = ["\"", "“", "”", "„", "「", "」", "『", "』"]

    func extract(_ text: String) -> Result {
        var phrases: [String] = []
        var remainder = ""
        var buffer = ""
        var inside = false
        for character in text {
            if Self.delimiters.contains(character) {
                if inside {
                    let phrase = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !phrase.isEmpty { phrases.append(phrase) }
                    buffer = ""
                    inside = false
                } else {
                    inside = true
                    remainder.append(" ")
                }
                continue
            }
            if inside {
                buffer.append(character)
            } else {
                remainder.append(character)
            }
        }
        if !buffer.isEmpty {
            remainder.append(buffer)
            remainder.append(" ")
        }
        let cleaned = remainder
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return Result(phrases: phrases, remainder: cleaned)
    }

    /// True when the text contains at least one quoted phrase.
    func hasQuotes(_ text: String) -> Bool {
        !extract(text).phrases.isEmpty
    }

    /// Phrase-only matches boost a candidate for the words inside the quotes.
    func boost(for candidate: String, phrases: [String]) -> Double {
        guard !phrases.isEmpty else { return 1 }
        let lower = candidate.lowercased()
        let hits = phrases.filter { lower.contains($0.lowercased()) }.count
        return 1 + Double(hits) * 0.25
    }
}
