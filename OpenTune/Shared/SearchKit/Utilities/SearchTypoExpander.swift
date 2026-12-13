import Foundation

/// Generates the bounded Damerau edit-distance-1 neighbourhood of a token
/// (deletions, adjacent transpositions, substitutions, insertions) and
/// intersects it with a corpus vocabulary for typo-tolerant expansion.
struct SearchTypoExpander: Sendable {
    /// Corpus words that expansion may propose, normalized.
    var vocabulary: Set<String>
    /// Query tokens that must never be "corrected" away.
    var protectedTokens: Set<String>

    init(vocabulary: Set<String>, protectedTokens: Set<String> = []) {
        self.vocabulary = vocabulary
        self.protectedTokens = protectedTokens
    }

    init<C: Sequence>(vocabulary: C, protectedTokens: Set<String> = []) where C.Element == String {
        self.init(vocabulary: Set(vocabulary), protectedTokens: protectedTokens)
    }

    /// Corpus words within one edit of `token`, best (lowest distance,
    /// then shortest) first. Empty when the token already is a corpus word
    /// and `includeSelf` is false.
    func neighbors(of token: String, limit: Int = 5) -> [String] {
        guard token.count >= 3, !protectedTokens.contains(token) else { return [] }
        let generated = Self.editOneNeighborhood(of: token)
        var matches = generated.intersection(vocabulary)
        matches.remove(token)
        return matches
            .sorted { lhs, rhs in
                let dl = SearchEditDistance.distance(token, lhs, limit: 2) ?? 9
                let dr = SearchEditDistance.distance(token, rhs, limit: 2) ?? 9
                if dl != dr { return dl < dr }
                if lhs.count != rhs.count { return lhs.count < rhs.count }
                return lhs < rhs
            }
            .prefix(limit)
            .map { $0 }
    }

    /// The best correction for each token that has exactly one plausible
    /// neighbour. Ambiguous tokens are left alone — safer than guessing.
    func corrections(for tokens: [String]) -> [(index: Int, suggestion: String)] {
        var result: [(index: Int, suggestion: String)] = []
        for (index, token) in tokens.enumerated() {
            guard !vocabulary.contains(token) else { continue }
            let found = neighbors(of: token, limit: 2)
            if found.count == 1 { result.append((index, found[0])) }
        }
        return result
    }

    /// The full edit-distance-1 neighbourhood of `token` (Damerau:
    /// deletion, transposition, substitution, insertion). Tokens under
    /// length 3 only get deletions/transpositions — substitutions on tiny
    /// tokens are noise.
    static func editOneNeighborhood(of token: String) -> Set<String> {
        let letters = "abcdefghijklmnopqrstuvwxyz0123456789"
        var result: Set<String> = []
        let chars = Array(token)
        guard chars.count >= 2 else { return [] }

        for index in chars.indices {
            // Deletion.
            var deleted = chars
            deleted.remove(at: index)
            result.insert(String(deleted))
            // Adjacent transposition.
            if index + 1 < chars.count {
                var swapped = chars
                swapped.swapAt(index, index + 1)
                result.insert(String(swapped))
            }
            // Substitution + insertion only for tokens with enough signal.
            guard chars.count >= 3 else { continue }
            for letter in letters {
                if letter != chars[index] {
                    var substituted = chars
                    substituted[index] = letter
                    result.insert(String(substituted))
                }
                var inserted = chars
                inserted.insert(letter, at: index)
                result.insert(String(inserted))
            }
        }
        if chars.count >= 3 {
            for letter in letters {
                result.insert(token + String(letter))
            }
        }
        result.remove(token)
        return result
    }
}
