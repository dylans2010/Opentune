import Foundation

/// Word-level prefix matching across a phrase: every query word must prefix a
/// word in the candidate, but the words may appear in any order. This is the
/// behaviour people expect from mid-typing search.
enum SKUWordPrefixMatcher {
    static func words(_ text: String) -> [String] {
        SKUCaseFold.normalized(text).split(separator: " ").map(String.init)
    }

    static func matches(query: String, candidate: String) -> Bool {
        let queryWords = words(query).filter { !$0.isEmpty }
        guard !queryWords.isEmpty else { return true }
        let candidateWords = words(candidate)
        guard !candidateWords.isEmpty else { return false }
        return queryWords.allSatisfy { queryWord in
            candidateWords.contains { $0.hasPrefix(queryWord) }
        }
    }

    /// Score in 0...1: share of query words matched, bonus when the match is at
    /// the start of the candidate.
    static func score(query: String, candidate: String) -> Double {
        let queryWords = words(query).filter { !$0.isEmpty }
        guard !queryWords.isEmpty else { return 0 }
        let candidateWords = words(candidate)
        guard !candidateWords.isEmpty else { return 0 }
        let matched = queryWords.filter { queryWord in
            candidateWords.contains { $0.hasPrefix(queryWord) }
        }.count
        guard matched > 0 else { return 0 }
        var score = Double(matched) / Double(queryWords.count)
        if let first = candidateWords.first, let queryFirst = queryWords.first, first.hasPrefix(queryFirst) {
            score = min(1, score + 0.1)
        }
        return score
    }
}
