import Foundation

/// Hit-rate@k over many queries.
///
/// The simplest useful quality signal: did the right answer appear in the
/// visible part of the list. The type reports the rate, the confidence
/// interval half-width for the sample size, and the dictionary of misses so a
/// failing query can be inspected.
enum SKRHitRateEvaluator {
    struct Result: Equatable, Sendable {
        var rate: Double
        var hits: Int
        var queries: Int
        var k: Int
        var misses: [String]

        /// 95% half-width using the normal approximation; 0 for no sample.
        var margin: Double {
            guard queries > 0 else { return 0 }
            let p = rate
            return 1.96 * sqrt(max(0, p * (1 - p)) / Double(queries))
        }
    }

    /// `expected` maps each query string to its set of acceptable ids.
    static func evaluate(
        rankings: [(query: String, ranking: [String])],
        expected: [String: Set<String>],
        k: Int
    ) -> Result {
        var hits = 0
        var counted = 0
        var misses: [String] = []
        for sample in rankings {
            guard let relevant = expected[sample.query], !relevant.isEmpty else { continue }
            counted += 1
            if sample.ranking.prefix(max(0, k)).contains(where: { relevant.contains($0) }) {
                hits += 1
            } else {
                misses.append(sample.query)
            }
        }
        let rate = counted > 0 ? Double(hits) / Double(counted) : 0
        return Result(rate: rate, hits: hits, queries: counted, k: k, misses: misses)
    }

    /// True when the sample is too small to trust the rate.
    static func isUnderpowered(_ result: Result, minimumQueries: Int = 30) -> Bool {
        result.margin > 0.15 || result.queries < minimumQueries
    }

    /// One-line summary for the diagnostics report.
    static func summary(_ result: Result) -> String {
        let percent = Int((result.rate * 100).rounded())
        return "\(percent)% hit rate at \(result.k) over \(result.queries) queries"
    }
}
