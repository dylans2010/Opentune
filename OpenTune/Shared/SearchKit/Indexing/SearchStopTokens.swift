import Foundation

/// Tokens excluded from posting and query expansion: the curated connector
/// words of music metadata plus any token the corpus proves ubiquitous.
/// Filtering is conservative — if removing stop tokens would leave nothing,
/// the original tokens are returned untouched.
struct SearchStopTokenList: Sendable {
    static let curated: Set<String> = [
        "a", "an", "and", "as", "at", "by", "de", "del", "di", "e", "el", "en",
        "for", "from", "in", "la", "le", "los", "of", "on", "or", "the", "to",
        "und", "un", "une", "von", "with", "y",
    ]

    static let maximumCorpusFrequencyFraction = 0.65
    static let minimumCorpusDocuments = 50

    private var tokens: Set<String>

    var count: Int { tokens.count }
    var isEmpty: Bool { tokens.isEmpty }

    init(extra: Set<String> = []) {
        tokens = Self.curated.union(extra)
    }

    func contains(_ token: String) -> Bool {
        tokens.contains(token)
    }

    /// Drops stop tokens, preserving order. Falls back to the input when every
    /// token is a stop word — "The The" must still match the band.
    func filtering(_ queryTokens: [String]) -> [String] {
        let kept = queryTokens.filter { !tokens.contains($0) }
        return kept.isEmpty ? queryTokens : kept
    }

    /// Tokens worth indexing for a document: everything except stop words.
    func indexableTokens(_ tokens: [String]) -> [String] {
        tokens.filter { !self.tokens.contains($0) }
    }

    /// Extends the curated list with tokens that appear in more than
    /// `maximumCorpusFrequencyFraction` of the corpus — those add postings
    /// without adding discrimination.
    static func corpusBased(documents: [[String]], fraction: Double = maximumCorpusFrequencyFraction) -> SearchStopTokenList {
        guard documents.count >= minimumCorpusDocuments else { return SearchStopTokenList() }
        var frequencies: [String: Int] = [:]
        for tokens in documents {
            for token in Set(tokens) {
                frequencies[token, default: 0] += 1
            }
        }
        let ceiling = Int((Double(documents.count) * fraction).rounded(.up))
        let ubiquitous = Set(frequencies.filter { $0.value >= ceiling }.map(\.key))
        return SearchStopTokenList(extra: ubiquitous)
    }

    /// Convenience over `SearchIndexRecord.token` streams.
    static func corpusBased(records: [SearchIndexRecord]) -> SearchStopTokenList {
        corpusBased(documents: records.map(\.tokens))
    }
}
