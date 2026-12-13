import Foundation

/// Recognises compilation wording ("best of", "greatest hits", "anthology")
/// so a query for a collection is not treated as a title match.
struct SKQCollectionWordRecognizer: Sendable {
    private static let strongPhrases: [String] = [
        "best of", "greatest hits", "essential", "anthology", "collection",
        "the singles", "hits", "compilation", "playlist", "mixtape", "box set"
    ]
    private static let weakWords: Set<String> = ["complete", "definitive", "ultimate", "classics"]

    struct Result: Hashable, Sendable {
        /// True when the query names a collection.
        var isCollection = false
        /// 0...1 strength of the signal.
        var score = 0.0
        /// Query text with the collection wording removed.
        var remainder = ""
    }

    func recognize(_ text: String) -> Result {
        let lower = text.lowercased()
        var result = Result()
        var working = lower
        for phrase in Self.strongPhrases where lower.contains(phrase) {
            result.isCollection = true
            result.score = max(result.score, 0.85)
            working = working.replacingOccurrences(of: phrase, with: " ")
        }
        let words = Set(working.split(whereSeparator: { !$0.isLetter }).map(String.init))
        if !words.isDisjoint(with: Self.weakWords) {
            result.isCollection = true
            result.score = max(result.score, 0.5)
            for word in Self.weakWords { working = working.replacingOccurrences(of: word, with: " ") }
        }
        result.remainder = working
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return result
    }
}
