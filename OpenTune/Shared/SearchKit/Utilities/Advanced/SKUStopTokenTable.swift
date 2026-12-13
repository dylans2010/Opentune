import Foundation

/// Stop tokens for query analysis. The set is deliberately small and English
/// only: dropping "the" helps, dropping "love" would break song titles.
enum SKUStopTokenTable {
    static let tokens: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "for", "from",
        "in", "into", "is", "it", "of", "on", "or", "that", "the", "to",
        "with", "was", "were", "will", "this", "these", "those"
    ]

    /// Words that look like stop tokens but carry meaning in music titles.
    static let protected: Set<String> = [
        "love", "you", "me", "my", "we", "us", "all", "one", "no", "not"
    ]

    static func isStopToken(_ token: String) -> Bool {
        let lowered = token.lowercased()
        return tokens.contains(lowered) && !protected.contains(lowered)
    }

    /// Drops stop tokens unless that would leave nothing to search for.
    static func filtered(_ tokens: [String]) -> [String] {
        let kept = tokens.filter { !isStopToken($0) }
        return kept.isEmpty ? tokens : kept
    }

    /// True when the query is only stop tokens — the engine should not spend a
    /// remote round trip on it.
    static func isTrivial(_ tokens: [String]) -> Bool {
        !tokens.isEmpty && tokens.allSatisfy { isStopToken($0) }
    }
}
