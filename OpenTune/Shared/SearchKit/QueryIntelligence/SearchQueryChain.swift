import Foundation

/// How a new query relates to the previous one in a search session.
enum SearchQueryRelation: String, Hashable, Sendable {
    /// Empty or first query.
    case initial
    /// Normalized text unchanged.
    case identical
    /// All previous tokens kept, extras appended (user typed more).
    case narrowing
    /// A strict subset of the previous tokens (user deleted words).
    case broadening
    /// Same length, small edit distance — a typo correction.
    case correction
    /// Shares enough tokens to be the same search rephrased.
    case refinement
    /// Little overlap — a new search.
    case pivot
    /// Completely different.
    case unrelated
}

/// Tracks consecutive queries in a session and classifies each new one as a
/// refinement, correction or pivot of the previous — letting the session keep
/// or drop context without re-parsing history.
struct SearchQueryChainTracker: Sendable {
    private(set) var previousTokens: [String] = []
    private(set) var previousKey = ""
    /// How many consecutive refinements the current chain has accumulated.
    private(set) var chainLength = 0

    init() {}

    /// Records `raw` and reports its relation to the previous query.
    mutating func observe(_ raw: String) -> SearchQueryRelation {
        let tokens = SearchText.tokens(raw)
        let key = tokens.joined(separator: " ")
        defer {
            previousTokens = tokens
            previousKey = key
        }
        guard !tokens.isEmpty, !previousKey.isEmpty else {
            chainLength = tokens.isEmpty ? 0 : 1
            return .initial
        }
        if key == previousKey { return .identical }

        let previous = Set(previousTokens)
        let current = Set(tokens)
        let relation: SearchQueryRelation
        if current.isSuperset(of: previous) {
            relation = .narrowing
        } else if current.isSubset(of: previous) {
            relation = .broadening
        } else {
            let overlap = previous.intersection(current).count
            let share = Double(overlap) / Double(max(previous.count, current.count))
            let distance = SearchEditDistance.distance(previousKey, key, limit: 6)
            if tokens.count == previousTokens.count, let distance, distance <= max(1, key.count / 6) {
                relation = .correction
            } else if share >= 0.5 || tokens.isPrefixedBy(previousTokens) || previousTokens.isPrefixedBy(tokens) {
                relation = .refinement
            } else if share >= 0.25 {
                relation = .pivot
            } else {
                relation = .unrelated
            }
        }
        switch relation {
        case .narrowing, .broadening, .correction, .refinement:
            chainLength += 1
        case .identical:
            break
        case .initial, .pivot, .unrelated:
            chainLength = 1
        }
        return relation
    }

    /// True while the user is still drilling into the same search.
    var isInChain: Bool { chainLength > 1 }

    mutating func reset() {
        previousTokens = []
        previousKey = ""
        chainLength = 0
    }
}

private extension Array where Element == String {
    /// True when `self` begins with every element of `prefix`.
    func isPrefixedBy(_ prefix: [String]) -> Bool {
        count >= prefix.count && Array(self[..<prefix.count]) == prefix
    }
}
