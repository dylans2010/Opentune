import Foundation

/// Splits text on whitespace and punctuation but keeps hyphenated words whole
/// and also emits their parts. "Twenty-One Pilots" indexes as the full phrase
/// plus "twenty" and "one", so either query hits.
enum SKUHyphenTokenizer {
    static func tokens(_ text: String) -> [String] {
        var results: [String] = []
        var current = ""
        for character in text {
            if character.isLetter || character.isNumber || character == "-" || character == "'" {
                current.append(character)
            } else if !current.isEmpty {
                append(current, into: &results)
                current = ""
            }
        }
        if !current.isEmpty { append(current, into: &results) }
        return results
    }

    private static func append(_ word: String, into results: inout [String]) {
        let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "-'"))
        guard trimmed.count > 1 else { return }
        results.append(trimmed.lowercased())
        guard trimmed.contains("-") else { return }
        for part in trimmed.split(separator: "-") where part.count > 1 {
            results.append(part.lowercased())
        }
    }

    /// Deduplicated tokens, order preserved.
    static func uniqueTokens(_ text: String) -> [String] {
        var seen = Set<String>()
        return tokens(text).filter { seen.insert($0).inserted }
    }
}
