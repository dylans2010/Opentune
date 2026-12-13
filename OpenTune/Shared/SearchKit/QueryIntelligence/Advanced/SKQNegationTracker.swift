import Foundation

/// Collects the negations in a query — both `-word` syntax and plain words
/// ("not", "without") — so excluded terms can be applied as hard filters.
struct SKQNegationTracker: Sendable {
    private struct Negation {
        var term: String
        var isHardSyntax: Bool
    }

    /// Excluded lowercase terms.
    func excludedTerms(in text: String) -> [String] {
        negations(in: text).map(\.term)
    }

    /// Text with the negated terms removed.
    func positiveText(from text: String) -> String {
        let excluded = Set(excludedTerms(in: text))
        return text
            .split(whereSeparator: { $0 == " " })
            .filter { token in
                let key = token.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                return !excluded.contains(key)
            }
            .joined(separator: " ")
    }

    /// True when a candidate title matches an excluded term.
    func isExcluded(_ candidate: String, by text: String) -> Bool {
        let lower = candidate.lowercased()
        return excludedTerms(in: text).contains { lower.contains($0) }
    }

    private func negations(in text: String) -> [Negation] {
        var results: [Negation] = []
        let tokens = text.split(whereSeparator: { $0 == " " }).map(String.init)
        for token in tokens where token.hasPrefix("-") && token.count > 1 {
            let term = token.dropFirst().lowercased()
            if !term.isEmpty { results.append(Negation(term: term, isHardSyntax: true)) }
        }
        let markers: Set<String> = ["not", "no", "without", "except", "excluding", "minus"]
        let words = tokens.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        for (index, word) in words.enumerated() where markers.contains(word) {
            guard index + 1 < words.count else { continue }
            let next = words[index + 1]
            if !next.isEmpty && !markers.contains(next) {
                results.append(Negation(term: next, isHardSyntax: false))
            }
        }
        var seen = Set<String>()
        return results.filter { seen.insert($0.term).inserted }
    }
}
