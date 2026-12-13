import Foundation

/// Frequency histogram over a token stream. Used for vocabulary pruning and
/// for spotting a tokenizer that emits junk.
struct SKITokenHistogram: Sendable {
    private(set) var counts: [String: Int] = [:]
    private(set) var total = 0

    init() {}

    init(tokens: [String]) {
        for token in tokens { add(token) }
    }

    mutating func add(_ token: String) {
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        counts[key, default: 0] += 1
        total += 1
    }

    var distinctCount: Int { counts.count }

    /// Most frequent tokens first, ties broken alphabetically for stability.
    func mostFrequent(limit: Int = 20) -> [(token: String, count: Int)] {
        counts
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .prefix(limit)
            .map { (token: $0.key, count: $0.value) }
    }

    /// Tokens that appear exactly once — often typos or one-off names.
    func singletons(limit: Int = 50) -> [String] {
        counts.filter { $0.value == 1 }.keys.sorted().prefix(limit).map { $0 }
    }

    /// Share of the stream taken by the top `limit` tokens.
    func concentration(limit: Int = 10) -> Double {
        guard total > 0 else { return 0 }
        let top = mostFrequent(limit: limit).reduce(0) { $0 + $1.count }
        return Double(top) / Double(total)
    }
}
