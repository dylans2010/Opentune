import Foundation

/// Small Metaphone variant: collapses the common English digraphs before
/// encoding, so "Knight" and "Night" agree. Not a full implementation — a
/// bounded, predictable key for fuzzy matching only.
enum SKUMetaphoneKey {
    private static let digraphs: [(String, String)] = [
        ("tch", "X"), ("sch", "SK"), ("ch", "X"), ("sh", "X"), ("ph", "F"),
        ("th", "0"), ("gh", ""), ("ck", "K"), ("wh", "W"), ("qu", "K")
    ]

    static func key(for word: String, maximumLength: Int = 6) -> String {
        var text = word.lowercased().filter { $0.isLetter }
        guard !text.isEmpty else { return "" }
        for (digraph, replacement) in digraphs {
            text = text.replacingOccurrences(of: digraph, with: replacement.lowercased())
        }

        var key = ""
        var previous: Character = "-"
        for (index, character) in text.enumerated() {
            guard key.count < maximumLength else { break }
            let encoded: Character?
            switch character {
            case "a", "e", "i", "o", "u", "y":
                encoded = index == 0 ? character : nil
            case "b", "p": encoded = "P"
            case "f", "v": encoded = "F"
            case "c", "k", "q": encoded = "K"
            case "g", "j": encoded = "J"
            case "s", "z", "x": encoded = "S"
            case "d", "t", "0": encoded = "T"
            case "l": encoded = "L"
            case "m", "n": encoded = "N"
            case "r": encoded = "R"
            case "w", "h": encoded = nil
            default: encoded = character
            }
            if let encoded, encoded != previous {
                key.append(encoded)
                previous = encoded
            }
        }
        return key
    }

    static func shareKey(_ lhs: String, _ rhs: String) -> Bool {
        let left = key(for: lhs)
        let right = key(for: rhs)
        return left.count >= 2 && left == right
    }
}
