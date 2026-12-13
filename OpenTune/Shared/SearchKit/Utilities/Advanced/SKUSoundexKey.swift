import Foundation

/// Soundex key: first letter plus three consonant digits. Two spellings that
/// sound alike share a key ("Smith" / "Smyth"), which helps a spoken query.
enum SKUSoundexKey {
    private static let table: [Character: Character] = [
        "b": "1", "f": "1", "p": "1", "v": "1",
        "c": "2", "g": "2", "j": "2", "k": "2", "q": "2", "s": "2", "x": "2", "z": "2",
        "d": "3", "t": "3",
        "l": "4",
        "m": "5", "n": "5",
        "r": "6"
    ]

    static func key(for word: String) -> String {
        let letters = word.lowercased().filter { $0.isLetter }
        guard let first = letters.first else { return "" }
        var key = String(first).uppercased()
        var previous = table[first]
        for character in letters.dropFirst() {
            if character == "h" || character == "w" { continue }
            guard let digit = table[character] else {
                previous = nil
                continue
            }
            if digit != previous { key.append(digit) }
            previous = digit
            if key.count == 4 { break }
        }
        while key.count < 4 { key.append("0") }
        return key
    }

    static func keys(for words: [String]) -> [String] {
        words.map(key(for:)).filter { !$0.isEmpty }
    }

    /// True when the words share a phonetic key of at least three characters.
    static func soundsAlike(_ lhs: String, _ rhs: String) -> Bool {
        let left = key(for: lhs)
        let right = key(for: rhs)
        guard left.count >= 3, right.count >= 3 else { return false }
        return left == right
    }
}
