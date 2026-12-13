import Foundation

/// A single autocorrection proposal with a 0...1 confidence.
struct SearchCorrectionCandidate: Hashable, Sendable {
    var original: String
    var corrected: String
    var distance: Int
    var confidence: Double
}

/// Scores how trustworthy a query-token → corpus-word correction is by
/// combining edit distance with corpus frequency and phonetic agreement.
struct SearchCorrectionScorer: Sendable {
    private var frequencies: [String: Int]
    private var totalCount: Int

    init(frequencies: [String: Int]) {
        self.frequencies = frequencies
        self.totalCount = frequencies.values.reduce(0, +)
    }

    init<C: Sequence>(corpus: C) where C.Element == String {
        var frequencies: [String: Int] = [:]
        for word in corpus { frequencies[word, default: 0] += 1 }
        self.init(frequencies: frequencies)
    }

    /// 0...1 trust score for replacing `original` with `corrected`.
    func confidence(original: String, corrected: String) -> Double {
        guard original != corrected else { return 0 }
        let maxLength = Double(max(original.count, corrected.count))
        guard maxLength > 0 else { return 0 }
        guard let distance = SearchEditDistance.distance(original, corrected, limit: Int(maxLength)) else {
            return 0
        }

        // Correcting toward a frequent corpus word is safer; correcting a word
        // that already exists in the corpus is suspicious.
        let correctedFreq = Double(frequencies[corrected] ?? 0)
        let originalFreq = Double(frequencies[original] ?? 0)
        let frequencyScore = totalCount > 0
            ? min(1, log1p(correctedFreq) / log1p(Double(max(1, totalCount)) / 100 + 1))
            : 0.5

        var score = (1 - Double(distance) / maxLength) * 0.6 + frequencyScore * 0.3
        if SearchPhoneticEncoder.tokenKey(for: original) == SearchPhoneticEncoder.tokenKey(for: corrected) {
            score += 0.1
        }
        if originalFreq > 0, correctedFreq <= originalFreq {
            score *= 0.5 // "weeknd"-style intentional spellings stay put
        }
        return min(0.95, max(0.05, score))
    }

    /// The best-scoring corrections for `token` among `vocabulary`.
    func candidates(for token: String, among vocabulary: [String], limit: Int = 3) -> [SearchCorrectionCandidate] {
        var proposals: [SearchCorrectionCandidate] = []
        for word in vocabulary where word != token {
            let editLimit = SearchEditDistance.allowedEdits(forLength: token.count)
            guard editLimit > 0, let distance = SearchEditDistance.distance(token, word, limit: editLimit) else { continue }
            proposals.append(SearchCorrectionCandidate(
                original: token, corrected: word, distance: distance,
                confidence: confidence(original: token, corrected: word)
            ))
        }
        return proposals
            .sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.distance < $1.distance }
            .prefix(limit)
            .map { $0 }
    }

    /// Corrections for every token above `threshold`, in token order.
    func correctedTokens(_ tokens: [String], among vocabulary: [String], threshold: Double = 0.65) -> [SearchCorrectionCandidate] {
        tokens.flatMap { token in
            candidates(for: token, among: vocabulary, limit: 1)
                .filter { $0.confidence >= threshold }
        }
    }
}

/// Expands common music-query abbreviations and shorthand into full phrases.
enum SearchAbbreviationExpander {
    /// Token → replacement tokens.
    static let map: [String: [String]] = [
        "feat": ["featuring"], "ft": ["featuring"], "f": ["featuring"],
        "prod": ["produced"], "vs": ["versus"], "ost": ["soundtrack"],
        "kpop": ["k", "pop"], "jpop": ["j", "pop"], "cpop": ["c", "pop"],
        "rnb": ["r", "and", "b"], "dnb": ["drum", "and", "bass"],
        "edm": ["electronic", "dance", "music"],
        "xmas": ["christmas"], "bday": ["birthday"], "hbd": ["happy", "birthday"],
        "nye": ["new", "years", "eve"], "spedup": ["sped", "up"],
        "rmx": ["remix"], "vids": ["videos"], "vid": ["video"],
        "yrs": ["years"], "mins": ["minutes"], "lq": ["low", "quality"],
        "hq": ["high", "quality"], "og": ["original"], "bbmas": ["billboard"]
    ]

    /// Token array with each known abbreviation replaced by its expansion.
    static func expand(_ tokens: [String]) -> [String] {
        tokens.flatMap { map[$0] ?? [$0] }
    }

    /// Normalized text of `raw` with abbreviations expanded.
    static func expandedText(of raw: String) -> String {
        expand(SearchText.tokens(raw)).joined(separator: " ")
    }

    /// Alternative token arrays: original plus the expanded form when they
    /// differ (callers typically union both lookups).
    static func expansionVariants(of tokens: [String]) -> [[String]] {
        let expanded = expand(tokens)
        return expanded == tokens ? [tokens] : [tokens, expanded]
    }
}
