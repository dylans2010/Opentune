import Foundation

/// A closed year interval a query asks for.
struct SKQYearRange: Hashable, Sendable {
    var lower: Int
    var upper: Int

    func contains(_ year: Int) -> Bool { year >= lower && year <= upper }
    var isSingleYear: Bool { lower == upper }
    var decade: Int { (lower / 10) * 10 }
}

/// Parses year expressions: "1996", "1990s", "1990-1999", "since 2010",
/// "before 2005", "between 2000 and 2005".
struct SKQYearRangeParser: Sendable {
    private static let minimumYear = 1900
    private static let maximumYear = 2100

    func parse(_ text: String) -> SKQYearRange? {
        let lower = text.lowercased()
        let numbers = Self.years(in: lower)
        if lower.contains("decade") || lower.contains("s ") || lower.hasSuffix("s") {
            if let decade = Self.decade(in: lower) {
                return SKQYearRange(lower: decade, upper: decade + 9)
            }
        }
        guard let first = numbers.first else { return nil }
        if numbers.count >= 2, lower.contains("-") || lower.contains("to") || lower.contains("and") {
            let second = numbers[1]
            return SKQYearRange(lower: min(first, second), upper: max(first, second))
        }
        if lower.contains("since") || lower.contains("after") || lower.contains("from") {
            return SKQYearRange(lower: first, upper: Self.maximumYear)
        }
        if lower.contains("before") || lower.contains("until") {
            return SKQYearRange(lower: Self.minimumYear, upper: first)
        }
        if let decade = Self.decade(in: lower) {
            return SKQYearRange(lower: decade, upper: decade + 9)
        }
        return SKQYearRange(lower: first, upper: first)
    }

    /// Four-digit years in reading order.
    static func years(in text: String) -> [Int] {
        var result: [Int] = []
        var buffer = ""
        for character in text {
            if character.isNumber {
                buffer.append(character)
            } else {
                if buffer.count == 4, let value = Int(buffer), (minimumYear...maximumYear).contains(value) {
                    result.append(value)
                }
                buffer = ""
            }
        }
        if buffer.count == 4, let value = Int(buffer), (minimumYear...maximumYear).contains(value) {
            result.append(value)
        }
        return result
    }

    /// "90s", "1990s", "nineties" → the decade start year.
    static func decade(in text: String) -> Int? {
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let spelled: [String: Int] = [
            "fifties": 1950, "sixties": 1960, "seventies": 1970, "eighties": 1980,
            "nineties": 1990, "noughties": 2000, "twenties": 2020
        ]
        for word in words {
            if let year = spelled[word] { return year }
            if word.hasSuffix("s") {
                let digits = word.dropLast()
                if digits.count == 2, let value = Int(digits) {
                    return value >= 30 ? 1900 + value : 2000 + value
                }
                if digits.count == 4, let value = Int(digits) {
                    return (value / 10) * 10
                }
            }
        }
        return nil
    }
}
