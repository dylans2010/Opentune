import Foundation

/// Classic TF-IDF with a smoothed inverse document frequency. Used as the
/// cheap baseline when BM25 tuning data is not available yet.
enum SKITFIDFScorer {
    static func inverseDocumentFrequency(documentCount: Int, documentFrequency: Int) -> Double {
        guard documentCount > 0, documentFrequency > 0 else { return 0 }
        return log((Double(documentCount) + 1) / (Double(documentFrequency) + 1)) + 1
    }

    /// Sub-linear term frequency keeps a word repeated ten times from
    /// dominating a document that mentions it once.
    static func termFrequency(_ raw: Int) -> Double {
        guard raw > 0 else { return 0 }
        return 1 + log(Double(raw))
    }

    static func score(
        termFrequencies: [String: Int],
        documentFrequencies: [String: Int],
        documentCount: Int
    ) -> Double {
        termFrequencies.reduce(0) { total, pair in
            let idf = inverseDocumentFrequency(
                documentCount: documentCount,
                documentFrequency: documentFrequencies[pair.key] ?? 0
            )
            return total + termFrequency(pair.value) * idf
        }
    }

    /// Cosine normalization so long documents do not win by length alone.
    static func l2Normalized(_ weights: [String: Double]) -> [String: Double] {
        let norm = sqrt(weights.values.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return weights }
        return weights.mapValues { $0 / norm }
    }
}
