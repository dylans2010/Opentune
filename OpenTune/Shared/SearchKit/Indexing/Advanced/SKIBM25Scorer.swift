import Foundation

/// Okapi BM25 over a small in-memory corpus. The scorer is a value type so
/// callers can snapshot it per query without sharing mutable state.
struct SKIBM25Scorer: Sendable {
    var k1: Double
    var b: Double
    let documentLengths: [Int]
    let averageLength: Double

    init(documentLengths: [Int], k1: Double = 1.2, b: Double = 0.75) {
        self.documentLengths = documentLengths
        self.k1 = k1
        self.b = b
        let total = documentLengths.reduce(0, +)
        self.averageLength = documentLengths.isEmpty ? 0 : Double(total) / Double(documentLengths.count)
    }

    /// `documentFrequency` is the number of documents that contain the term.
    func score(termFrequency: Int, documentFrequency: Int, documentLength: Int) -> Double {
        guard termFrequency > 0, documentFrequency > 0 else { return 0 }
        let documentCount = Double(documentLengths.count)
        let idf = log(1 + (documentCount - Double(documentFrequency) + 0.5) / (Double(documentFrequency) + 0.5))
        let normalization = averageLength > 0
            ? 1 - b + b * (Double(documentLength) / averageLength)
            : 1
        let numerator = Double(termFrequency) * (k1 + 1)
        let denominator = Double(termFrequency) + k1 * normalization
        return idf * (numerator / denominator)
    }

    func corpusScore(termFrequencies: [String: Int], documentIndex: Int, documentFrequencies: [String: Int]) -> Double {
        guard documentLengths.indices.contains(documentIndex) else { return 0 }
        let length = documentLengths[documentIndex]
        return termFrequencies.reduce(0) { total, pair in
            total + score(
                termFrequency: pair.value,
                documentFrequency: documentFrequencies[pair.key] ?? 0,
                documentLength: length
            )
        }
    }
}
