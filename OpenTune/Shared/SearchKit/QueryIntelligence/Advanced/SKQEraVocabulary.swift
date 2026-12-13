import Foundation

/// An era a query names, expressed as a year interval.
struct SKQEra: Hashable, Sendable {
    var label: String
    var lower: Int
    var upper: Int
}

/// Recognises era wording — "80s", "nineties", "y2k", "oldies" — and turns it
/// into a year interval for filtering.
struct SKQEraVocabulary: Sendable {
    private static let named: [(words: [String], label: String, lower: Int, upper: Int)] = [
        (["oldies", "golden oldies"], "Oldies", 1950, 1969),
        (["y2k", "2000s", "noughties", "00s"], "2000s", 2000, 2009),
        (["2010s", "10s"], "2010s", 2010, 2019),
        (["2020s", "20s"], "2020s", 2020, 2029),
        (["90s", "nineties"], "90s", 1990, 1999),
        (["80s", "eighties"], "80s", 1980, 1989),
        (["70s", "seventies"], "70s", 1970, 1979),
        (["60s", "sixties"], "60s", 1960, 1969),
        (["50s", "fifties"], "50s", 1950, 1959),
        (["modern", "recent"], "Recent", 2020, 2100),
        (["classic", "vintage"], "Classic", 1950, 1999)
    ]

    func era(in text: String) -> SKQEra? {
        let lower = text.lowercased()
        let words = Set(lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        for entry in Self.named {
            for word in entry.words {
                if word.contains(" ") ? lower.contains(word) : words.contains(word) {
                    return SKQEra(label: entry.label, lower: entry.lower, upper: entry.upper)
                }
            }
        }
        return nil
    }

    /// True when a release year falls inside the named era.
    func matches(year: Int?, text: String) -> Bool {
        guard let era = era(in: text) else { return true }
        guard let year else { return false }
        return (era.lower...era.upper).contains(year)
    }

    /// Text with the era wording removed.
    func stripped(_ text: String) -> String {
        guard let era = era(in: text) else { return text }
        var working = text
        for entry in Self.named where entry.label == era.label {
            for word in entry.words {
                working = working.replacingOccurrences(of: word, with: " ", options: .caseInsensitive)
            }
        }
        return working
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
    }
}
