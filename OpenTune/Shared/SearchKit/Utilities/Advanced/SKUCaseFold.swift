import Foundation

/// Locale-independent lowercasing. Turkish dotless i and German sharp s are
/// folded explicitly so a query behaves the same on every device.
enum SKUCaseFold {
    private static let exceptions: [Character: String] = [
        "ı": "i",
        "İ": "i",
        "ß": "ss",
        "Æ": "ae",
        "æ": "ae",
        "Ø": "o",
        "ø": "o",
        "Ł": "l",
        "ł": "l",
        "Đ": "d",
        "đ": "d"
    ]

    static func fold(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            if let replacement = exceptions[character] {
                result += replacement
            } else {
                result.append(contentsOf: String(character).lowercased())
            }
        }
        return result
    }

    /// Folds and collapses runs of whitespace to one space.
    static func normalized(_ text: String) -> String {
        fold(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func equalsIgnoringCase(_ lhs: String, _ rhs: String) -> Bool {
        fold(lhs) == fold(rhs)
    }
}
