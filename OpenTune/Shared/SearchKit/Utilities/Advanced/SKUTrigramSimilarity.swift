import Foundation

/// Trigram (Dice) similarity in 0...1. Robust to missing letters anywhere in
/// the word, which edit distance handles poorly for long names.
enum SKUTrigramSimilarity {
    static func grams(_ text: String) -> Set<String> {
        let padded = " " + text.lowercased() + " "
        let characters = Array(padded)
        guard characters.count >= 3 else { return [padded] }
        var grams: Set<String> = []
        for start in 0...(characters.count - 3) {
            grams.insert(String(characters[start..<(start + 3)]))
        }
        return grams
    }

    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let left = grams(lhs)
        let right = grams(rhs)
        guard !left.isEmpty || !right.isEmpty else { return 1 }
        return 2 * Double(left.intersection(right).count) / Double(left.count + right.count)
    }

    /// Ranks a list of candidates by similarity, dropping the weak tail.
    static func ranked(
        query: String,
        candidates: [String],
        minimum: Double = 0.45,
        limit: Int = 8
    ) -> [(candidate: String, score: Double)] {
        candidates
            .map { (candidate: $0, score: similarity(query, $0)) }
            .filter { $0.score >= minimum }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }
}
