import Foundation

/// Decides how many typing errors a token may absorb before it stops being a
/// plausible match — short words get almost none, long words get more.
struct SKQTypoBudget: Sendable {
    /// Allowed edit distance for a token of this length.
    func edits(for token: String) -> Int {
        switch token.count {
        case ..<3: return 0
        case 3...4: return 1
        case 5...7: return 1
        case 8...11: return 2
        default: return 3
        }
    }

    /// Allowed edits scaled down when the query mixes scripts, where one
    /// extra edit changes the meaning.
    func edits(for token: String, mixedScript: Bool) -> Int {
        let base = edits(for: token)
        return mixedScript ? max(0, base - 1) : base
    }

    /// True when a token is long enough to attempt fuzzy matching at all.
    func allowsFuzzy(_ token: String) -> Bool {
        edits(for: token) > 0
    }

    /// Levenshtein distance, capped at `limit` for early exit.
    func distance(_ first: String, _ second: String, limit: Int = 3) -> Int {
        let a = Array(first)
        let b = Array(second)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMinimum = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowMinimum = min(rowMinimum, current[j])
            }
            if rowMinimum > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
