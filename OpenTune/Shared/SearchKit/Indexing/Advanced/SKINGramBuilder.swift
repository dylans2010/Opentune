import Foundation

/// Builds character n-grams and word n-grams for fuzzy lookup. Character
/// grams are padded so a short token still produces a stable set.
enum SKINGramBuilder {
    static func characterGrams(_ text: String, size: Int = 3) -> [String] {
        let characters = Array(text.lowercased())
        guard size > 0, characters.count >= size else {
            return characters.isEmpty ? [] : [String(characters)]
        }
        var grams: [String] = []
        grams.reserveCapacity(characters.count - size + 1)
        for start in 0...(characters.count - size) {
            grams.append(String(characters[start..<(start + size)]))
        }
        return grams
    }

    /// Padded grams — "ab" with size 3 becomes "_ab", "ab_".
    static func paddedGrams(_ text: String, size: Int = 3) -> [String] {
        let padded = "_" + text.lowercased() + "_"
        return characterGrams(padded, size: size)
    }

    /// Word n-grams over an already tokenized stream.
    static func wordGrams(_ tokens: [String], size: Int = 2) -> [String] {
        guard size > 0, tokens.count >= size else { return [] }
        var grams: [String] = []
        for start in 0...(tokens.count - size) {
            grams.append(tokens[start..<(start + size)].joined(separator: " "))
        }
        return grams
    }

    /// Jaccard overlap of two gram sets — 1 means identical.
    static func overlap(_ lhs: [String], _ rhs: [String]) -> Double {
        let left = Set(lhs)
        let right = Set(rhs)
        guard !left.isEmpty || !right.isEmpty else { return 1 }
        return Double(left.intersection(right).count) / Double(left.union(right).count)
    }
}
