import Foundation

struct SearchQueryVariants: Sendable {
    private static let maximumVariants = 6
    private static let maximumLength = 120
    private static let suffixAlternations: [(suffix: String, replacement: String, minimumLength: Int)] = [
        ("our", "or", 5), ("olor", "olour", 5), ("avor", "avour", 5), ("abor", "abour", 5), ("umor", "umour", 5),
        ("onor", "onour", 5), ("arbor", "arbour", 6), ("ghbor", "ghbour", 7), ("tre", "ter", 5), ("ter", "tre", 6),
        ("ise", "ize", 5), ("ize", "ise", 5), ("z", "s", 4)
    ]

    init() {}

    func variants(for query: SearchAnalyzedQuery) -> [String] {
        let base = query.contentText.isEmpty ? query.normalized : query.contentText
        guard !base.isEmpty, base.count <= Self.maximumLength else { return [] }
        let baseTokens = SearchText.tokens(ofNormalized: base)
        var excluded: Set<String> = [base, query.normalized]
        var result: [String] = []

        func add(_ candidate: String?) {
            guard result.count < Self.maximumVariants, let candidate else { return }
            let value = SearchText.collapseWhitespace(candidate)
            guard !value.isEmpty, excluded.insert(value).inserted else { return }
            result.append(value)
        }

        add(SearchText.collapsingRepeats(base, maxRun: 2))
        add(SearchText.collapsingRepeats(base, maxRun: 1))
        for alternative in conjunctionAlternatives(baseTokens) { add(alternative) }
        add(query.latinized)
        add(digraphAlternative(baseTokens))
        for alternative in suffixAlternatives(baseTokens).prefix(2) { add(alternative) }
        if baseTokens.count > 1 { add(baseTokens.joined()) }
        return result
    }

    private func conjunctionAlternatives(_ tokens: [String]) -> [String] {
        guard tokens.count >= 3 else { return [] }
        var alternatives: [String] = []
        let inner = tokens.indices.dropFirst().dropLast()
        if inner.contains(where: { tokens[$0] == "and" }) {
            let withoutConjunction = tokens.indices.filter { !(inner.contains($0) && tokens[$0] == "and") }.map { tokens[$0] }
            alternatives.append(withoutConjunction.joined(separator: " "))
            alternatives.append(tokens.indices.map { inner.contains($0) && tokens[$0] == "and" ? "n" : tokens[$0] }.joined(separator: " "))
        }
        if inner.contains(where: { tokens[$0] == "n" }) {
            alternatives.append(tokens.indices.map { inner.contains($0) && tokens[$0] == "n" ? "and" : tokens[$0] }.joined(separator: " "))
        }
        return alternatives
    }

    private func digraphAlternative(_ tokens: [String]) -> String? {
        guard tokens.contains(where: { $0.contains("ph") }) else { return nil }
        return tokens.map { $0.replacingOccurrences(of: "ph", with: "f") }.joined(separator: " ")
    }

    private func suffixAlternatives(_ tokens: [String]) -> [String] {
        var alternatives: [String] = []
        for rule in Self.suffixAlternations {
            var changed = false
            let rewritten = tokens.map { token -> String in
                guard token.count >= rule.minimumLength, token.hasSuffix(rule.suffix),
                      token.allSatisfy({ $0.isASCII && $0.isLetter }) else { return token }
                changed = true
                return String(token.dropLast(rule.suffix.count)) + rule.replacement
            }
            if changed { alternatives.append(rewritten.joined(separator: " ")) }
        }
        return alternatives
    }
}
