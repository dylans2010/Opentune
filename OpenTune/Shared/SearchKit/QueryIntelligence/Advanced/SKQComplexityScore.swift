import Foundation

/// A rough structural difficulty for a query, used to budget how much work a
/// search may spend on it.
struct SKQComplexity: Hashable, Sendable {
    /// 0 (a single plain word) ... 1 (long, mixed-script, operator-laden).
    var score: Double
    var tokenCount: Int
    var hasOperators: Bool
    var hasQuotes: Bool
    var hasMixedScript: Bool

    /// Suggestions per section this query should get.
    var suggestedSectionSize: Int {
        switch score {
        case ..<0.2: return 6
        case ..<0.5: return 5
        case ..<0.8: return 4
        default: return 3
        }
    }
}

/// Scores query complexity without a model.
struct SKQComplexityScore: Sendable {
    func measure(_ text: String) -> SKQComplexity {
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        let hasOperators = text.contains(":") || tokens.contains { $0.hasPrefix("-") }
        let hasQuotes = text.contains("\"") || text.contains("“")
        let scripts = Set(text.unicodeScalars.compactMap { scalar -> String? in
            guard scalar.properties.isAlphabetic else { return nil }
            return scalar.value < 0x0250 ? "latin" : (scalar.value >= 0x4E00 ? "han" : "other")
        })
        let hasMixedScript = scripts.count > 1
        let lengthScore = min(1, Double(tokens.count) / 8)
        let modifierScore = (hasOperators ? 0.2 : 0) + (hasQuotes ? 0.15 : 0) + (hasMixedScript ? 0.15 : 0)
        let score = min(1, lengthScore * 0.7 + modifierScore)
        return SKQComplexity(
            score: score,
            tokenCount: tokens.count,
            hasOperators: hasOperators,
            hasQuotes: hasQuotes,
            hasMixedScript: hasMixedScript
        )
    }

    /// Number of fuzzy candidates to evaluate for this query.
    func candidateBudget(for text: String) -> Int {
        let complexity = measure(text)
        switch complexity.score {
        case ..<0.2: return 40
        case ..<0.5: return 80
        case ..<0.8: return 140
        default: return 200
        }
    }
}
