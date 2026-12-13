import Foundation

/// Length/structure-aware classification of what kind of search a query is,
/// used to pick a matching strategy (prefix lookup vs. descriptive ranking).
enum SearchQueryShape: String, Hashable, Sendable {
    /// Nothing meaningful after normalization.
    case empty
    /// One token or a very short partial — navigational prefix-style lookup.
    case fragment
    /// A short entity-name query (few tokens, mostly content words).
    case navigational
    /// Superlative/comparative phrasing present.
    case comparative
    /// Dominated by `key:value` operators or `-` exclusions.
    case filterExpression
    /// A longer natural-language or sentence-like query.
    case descriptive
}

/// Classifies queries by shape, looking at token count, operator density,
/// function-word share and quoted phrases.
struct SearchQueryShapeClassifier: Sendable {
    private static let superlativeMarkers: Set<String> = [
        "most", "best", "top", "greatest", "biggest", "finest", "underrated"
    ]

    init() {}

    func classify(_ raw: String) -> SearchQueryShape {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        let tokens = SearchText.tokens(trimmed)
        guard !tokens.isEmpty else { return .empty }

        // Operator-dominated queries.
        let operatorPieces = trimmed.split(separator: " ").filter {
            $0.contains(":") || ($0.hasPrefix("-") && $0.count > 1)
        }
        if !operatorPieces.isEmpty, operatorPieces.count * 2 >= trimmed.split(separator: " ").count {
            return .filterExpression
        }

        if tokens.count == 1 { return .fragment }

        let functionCount = tokens.filter {
            SearchQueryVocabulary.functionWords.contains($0)
                || SearchQueryVocabulary.pronouns.contains($0)
        }.count
        let hasMarker = tokens.contains { Self.superlativeMarkers.contains($0) }
        let hasDescriptiveOpener = SearchQueryVocabulary.descriptiveOpeners.contains {
            $0.count < tokens.count && Array(tokens[..<$0.count]) == $0
        }

        if hasMarker { return .comparative }
        if tokens.count <= 3, functionCount == 0 { return .navigational }
        if hasDescriptiveOpener || functionCount * 3 >= tokens.count || tokens.count >= 6 {
            return .descriptive
        }
        return .navigational
    }

    /// Convenience for `SearchAnalyzedQuery` input.
    func classify(_ query: SearchAnalyzedQuery) -> SearchQueryShape {
        classify(query.raw.isEmpty ? query.normalized : query.raw)
    }
}

/// Removes low-value function words from descriptive queries while
/// guaranteeing at least one content token survives.
struct SearchStopwordStripper: Sendable {
    /// Additional words to drop on top of the shared vocabulary
    /// (e.g. domain terms that carry no signal for this corpus).
    var extraStopwords: Set<String>

    init(extraStopwords: Set<String> = []) {
        self.extraStopwords = extraStopwords
    }

    /// Whether the token is a stopword.
    func isStopword(_ token: String) -> Bool {
        SearchQueryVocabulary.functionWords.contains(token)
            || SearchQueryVocabulary.pronouns.contains(token)
            || SearchQueryVocabulary.determiners.contains(token)
            || extraStopwords.contains(token)
    }

    /// Token array minus stopwords; never returns empty when input is not.
    func strip(from tokens: [String]) -> [String] {
        let kept = tokens.filter { !isStopword($0) }
        return kept.isEmpty ? tokens : kept
    }

    /// Normalized text of `raw` with stopwords removed.
    func strippedText(of raw: String) -> String {
        strip(from: SearchText.tokens(raw)).joined(separator: " ")
    }
}
