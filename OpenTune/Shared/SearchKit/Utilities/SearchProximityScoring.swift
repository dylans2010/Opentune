import Foundation

/// Token-bigram extraction and adjacency-aware scoring between a query token
/// sequence and a candidate token sequence.
enum SearchBigramProximity {
    /// Adjacent-token pairs rendered as "a b" strings.
    static func bigrams(of tokens: [String]) -> Set<String> {
        guard tokens.count > 1 else { return [] }
        var result = Set<String>()
        result.reserveCapacity(tokens.count - 1)
        for index in 0..<(tokens.count - 1) {
            result.insert(tokens[index] + " " + tokens[index + 1])
        }
        return result
    }

    /// Bigrams shared between the two token arrays.
    static func sharedBigrams(query: [String], candidate: [String]) -> Set<String> {
        bigrams(of: query).intersection(bigrams(of: candidate))
    }

    /// The longest run of consecutive query tokens appearing consecutively
    /// and in order inside the candidate.
    static func longestOrderedRun(query: [String], candidate: [String]) -> Int {
        guard !query.isEmpty, !candidate.isEmpty else { return 0 }
        var best = 0
        var current = Array(repeating: 0, count: candidate.count + 1)
        var previous = current
        for qIndex in query.indices {
            for cIndex in candidate.indices.reversed() {
                current[cIndex + 1] = query[qIndex] == candidate[cIndex] ? previous[cIndex] + 1 : 0
                if current[cIndex + 1] > best { best = current[cIndex + 1] }
            }
            swap(&previous, &current)
            for i in current.indices { current[i] = 0 }
        }
        return best
    }

    /// A 0...1 adjacency-aware score: fraction of query bigrams found in the
    /// candidate plus a bonus for the longest ordered run.
    static func score(queryTokens: [String], candidateTokens: [String]) -> Double {
        guard !queryTokens.isEmpty, !candidateTokens.isEmpty else { return 0 }
        let queryBigrams = bigrams(of: queryTokens)
        guard !queryBigrams.isEmpty else {
            return candidateTokens.contains(queryTokens[0]) ? 1 : 0
        }
        let overlap = Double(sharedBigrams(query: queryTokens, candidate: candidateTokens).count)
        let coverage = overlap / Double(queryBigrams.count)
        let run = longestOrderedRun(query: queryTokens, candidate: candidateTokens)
        let runBonus = min(0.3, 0.1 * Double(run))
        return min(1, coverage + runBonus)
    }
}

/// Position weighting: earlier query tokens carry more weight, decaying
/// exponentially toward a floor so trailing tokens still count.
struct SearchTokenWeights: Sendable {
    /// Multiplicative decay per position (1.0 = flat).
    var decay: Double
    /// Lowest weight any position can reach.
    var floor: Double

    init(decay: Double = 0.85, floor: Double = 0.35) {
        self.decay = decay
        self.floor = floor
    }

    /// Weight for the token at `index`.
    func weight(at index: Int) -> Double {
        max(floor, pow(decay, Double(index)))
    }

    /// Weights for a token array.
    func weights(for tokens: [String]) -> [Double] {
        tokens.indices.map { weight(at: $0) }
    }

    /// Weighted coverage: the share of total query weight whose tokens appear
    /// in `candidateTokens`. Emphasizes matches on leading tokens.
    func coverage(queryTokens: [String], candidateTokens: [String]) -> Double {
        guard !queryTokens.isEmpty else { return 0 }
        let candidate = Set(candidateTokens)
        var matched = 0.0
        var total = 0.0
        for (index, token) in queryTokens.enumerated() {
            let weight = weight(at: index)
            total += weight
            if candidate.contains(token) { matched += weight }
        }
        return total > 0 ? matched / total : 0
    }
}
