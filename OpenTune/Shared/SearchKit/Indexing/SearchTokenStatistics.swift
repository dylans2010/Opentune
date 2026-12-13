import Foundation

/// Document-frequency table over the index's token stream, used for
/// Robertson-style IDF scoring and rare-token selection. Records are added as
/// token sets — a token counts once per document no matter how often it
/// appears inside it.
struct SearchTokenStatistics: Sendable {
    private(set) var documentCount = 0
    private(set) var frequencies: [String: Int] = [:]

    var vocabularySize: Int { frequencies.count }
    var isEmpty: Bool { documentCount == 0 }

    init() {}

    init(documents: [[String]]) {
        for tokens in documents {
            addDocument(tokens)
        }
    }

    mutating func addDocument(_ tokens: [String]) {
        var counted = Set<String>()
        for token in tokens where counted.insert(token).inserted {
            frequencies[token, default: 0] += 1
        }
        documentCount += 1
    }

    mutating func addRecord(_ record: SearchIndexRecord) {
        addDocument(record.tokens)
    }

    mutating func removeAll() {
        frequencies.removeAll()
        documentCount = 0
    }

    func documentFrequency(of token: String) -> Int {
        frequencies[token] ?? 0
    }

    /// Smoothed inverse document frequency: rare tokens approach
    /// `log(N + 1)`, ubiquitous tokens approach 0. Always non-negative.
    func inverseDocumentFrequency(of token: String) -> Double {
        let df = Double(documentFrequency(of: token))
        guard documentCount > 0 else { return 0 }
        return log1p((Double(documentCount) - df + 0.5) / (df + 0.5))
    }

    /// BM25-flavoured term weight combining IDF with saturation over the
    /// in-document term frequency.
    func weight(of token: String, termFrequency: Int, k1: Double = 1.2, b: Double = 0.75, fieldLength: Int, averageFieldLength: Double) -> Double {
        guard termFrequency > 0 else { return 0 }
        let tf = Double(termFrequency)
        let lengthNorm = 1 - b + b * Double(fieldLength) / max(averageFieldLength, 1)
        return inverseDocumentFrequency(of: token) * (tf * (k1 + 1)) / (tf + k1 * lengthNorm)
    }

    /// Query tokens ordered from rarest to most common — the order a search
    /// should consume them when probing for candidates.
    func rarestFirst(_ tokens: [String]) -> [String] {
        tokens.sorted { lhs, rhs in
            let left = documentFrequency(of: lhs)
            let right = documentFrequency(of: rhs)
            return left != right ? left < right : lhs < rhs
        }
    }

    /// The most informative query token: the rarest non-empty one, or nil
    /// when the corpus knows none of them.
    func pivotToken(in tokens: [String]) -> String? {
        let known = rarestFirst(tokens.filter { documentFrequency(of: $0) > 0 })
        return known.first
    }
}
