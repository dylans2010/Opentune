import Foundation

/// Component-wise score for one prefix-completion candidate.
struct SearchPrefixCompletionScore: Hashable, Sendable {
    /// Weighted total, roughly 0...1 — higher completes better.
    var total: Double
    /// Fraction of the completion the input already covers.
    var coverage: Double
    /// Bonus for the input ending on a token boundary.
    var boundary: Double
    /// Caller-supplied popularity, clamped to 0...1.
    var popularity: Double
    /// Exponential recency decay, 1 when unknown.
    var recency: Double
}

/// Scores "does `completion` finish `input`" candidates using prefix coverage,
/// token-boundary alignment, popularity, and how recently the completion was
/// used. Returns nil for candidates that do not extend the input at all.
struct SearchPrefixCompletionScorer: Sendable {
    var coverageWeight = 0.45
    var popularityWeight = 0.25
    var recencyWeight = 0.2
    var boundaryWeight = 0.1
    var recencyHalfLifeDays = 30.0

    init() {}

    /// Score `completion` as a prefix completion of `input`; nil when it does not extend it.
    func score(
        input: String,
        completion: String,
        popularity: Double = 0,
        daysSinceUse: Double? = nil
    ) -> SearchPrefixCompletionScore? {
        let inputKey = SearchText.normalizedKey(input)
        let completionKey = SearchText.normalizedKey(completion)
        guard !inputKey.isEmpty,
              completionKey.hasPrefix(inputKey),
              completionKey.count > inputKey.count
        else { return nil }
        let coverage = Double(inputKey.count) / Double(completionKey.count)
        let endsOnBoundary = completionKey.hasPrefix(inputKey + " ") || inputKey.hasSuffix(" ")
        let boundary = endsOnBoundary ? 1.0 : 0.5
        let popularityScore = min(max(popularity, 0), 1)
        let recency: Double
        if let daysSinceUse {
            recency = pow(0.5, max(daysSinceUse, 0) / max(recencyHalfLifeDays, 1))
        } else {
            recency = 1
        }
        let total = coverageWeight * coverage
            + popularityWeight * popularityScore
            + recencyWeight * recency
            + boundaryWeight * boundary
        return SearchPrefixCompletionScore(
            total: total, coverage: coverage, boundary: boundary,
            popularity: popularityScore, recency: recency
        )
    }

    /// Keep only real extensions of `input`, best score first.
    func rank(_ completions: [String], input: String, popularity: [String: Double] = [:]) -> [String] {
        completions
            .compactMap { text -> (String, Double)? in
                score(input: input, completion: text, popularity: popularity[text] ?? 0)
                    .map { (text, $0.total) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .map(\.0)
    }
}
