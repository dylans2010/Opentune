import Foundation

/// Query-length-adaptive fuzziness budget.
///
/// A 3-character query must not tolerate the same edit distance as a
/// 20-character one: each edit is a larger relative deviation. The budget
/// translates normalized query length into a minimum fuzzy-quality floor
/// and a maximum edit count.
enum SearchFuzzinessBudget {
    /// Minimum fuzzy quality per query length. Below ~4 chars a fuzzy
    /// match is effectively required to be exact.
    static func floor(normalizedLength: Int) -> Double {
        switch normalizedLength {
        case ..<4: return 0.99
        case 4..<8: return 0.9
        case 8..<16: return 0.82
        case 16..<24: return 0.75
        default: return 0.68
        }
    }

    /// Maximum tolerated edit count for a query of this length.
    static func maxEdits(normalizedLength: Int) -> Int {
        normalizedLength < 8 ? 1 : (normalizedLength < 16 ? 2 : 3)
    }

    /// Whether a fuzzy match of `quality` may stand for this query.
    static func allows(quality: Double, normalized: String) -> Bool {
        quality >= floor(normalizedLength: normalized.count)
    }

    /// Demotes fuzzy results whose quality does not clear the floor the
    /// query's length demands.
    static func enforce(on ranked: [SearchRankedResult], normalized: String) -> [SearchRankedResult] {
        let floor = Self.floor(normalizedLength: normalized.count)
        return ranked.map { result in
            var result = result
            if result.tier == .fuzzy, result.relevance < floor {
                result.tier = .weak
                result.relevance = min(result.relevance, floor * 0.5)
            }
            return result
        }
    }
}
