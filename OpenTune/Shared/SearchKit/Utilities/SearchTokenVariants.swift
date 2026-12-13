import Foundation

/// Generates alternative tokenizations of a normalized query: splits tokens at
/// letter↔digit boundaries ("blink182" → "blink 182") and joins contraction
/// tails ("don t" → "dont") so apostrophe-less typing still finds matches.
struct SearchTokenVariantGenerator: Sendable {
    private static let maximumVariants = 6
    /// Contraction tails that fuse with the preceding token: "don t" → "dont".
    private static let contractionTails: Set<String> = ["t", "ll", "ve", "d", "m", "re", "s"]

    init() {}

    /// Alternative token arrays derived from the input, most likely first.
    func variants(of tokens: [String]) -> [[String]] {
        guard !tokens.isEmpty else { return [] }
        var results: [[String]] = []
        var seen: Set<[String]> = [tokens]

        func add(_ candidate: [String]) {
            guard results.count < Self.maximumVariants,
                  !candidate.isEmpty,
                  candidate != tokens,
                  seen.insert(candidate).inserted else { return }
            results.append(candidate)
        }

        // Split letter↔digit boundaries inside a single token.
        var split = false
        var splitTokens: [String] = []
        for token in tokens {
            let pieces = Self.splitAtDigitBoundaries(token)
            if pieces.count > 1 { split = true }
            splitTokens.append(contentsOf: pieces)
        }
        if split { add(splitTokens) }

        // Fuse contraction tails: "i m" → "im", "don t" → "dont".
        var fused: [String] = []
        var fuse = false
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if index > 0, Self.contractionTails.contains(token), !fused.isEmpty,
               fused.last!.allSatisfy({ $0.isLetter }) {
                fused[fused.count - 1] += token
                fuse = true
            } else {
                fused.append(token)
            }
            index += 1
        }
        if fuse { add(fused) }

        // Join runs of single-letter tokens: "t a t u" → "tatu".
        var acronymRun: [String] = []
        var acronymized: [String] = []
        var hasAcronym = false
        for token in tokens {
            if token.count == 1, token.allSatisfy(\.isLetter) {
                acronymRun.append(token)
            } else {
                if acronymRun.count > 1 { hasAcronym = true; acronymized.append(acronymRun.joined()) }
                else { acronymized.append(contentsOf: acronymRun) }
                acronymRun = []
                acronymized.append(token)
            }
        }
        if acronymRun.count > 1 { hasAcronym = true; acronymized.append(acronymRun.joined()) }
        else { acronymized.append(contentsOf: acronymRun) }
        if hasAcronym { add(acronymized) }

        // Collapse repeated letters inside each token ("lil" → "lil", "missy" → "misy").
        let squashed = tokens.map { SearchText.collapsingRepeats($0, maxRun: 1) }
        if squashed != tokens { add(squashed) }

        return results
    }

    /// Splits a token wherever a letter meets a digit: "sum41" → ["sum", "41"],
    /// "3oh3" → ["3", "oh", "3"].
    static func splitAtDigitBoundaries(_ token: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var currentIsDigit: Bool?
        for character in token {
            let isDigit = character.isNumber
            if let wasDigit = currentIsDigit, wasDigit != isDigit, !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            currentIsDigit = isDigit
            current.append(character)
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}

/// Bridges English number-words and digits so "twenty one pilots" can match a
/// catalogue entry filed as "21 pilots" (and the reverse).
struct SearchNumberWordExpander: Sendable {
    private static let units: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4,
        "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9
    ]
    private static let teens: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90
    ]
    private static let maximumVariants = 4

    init() {}

    /// Alternative token arrays where digit tokens are spelled out and
    /// number-word runs are replaced by digits. Capped at `maximumVariants`.
    func variants(of tokens: [String]) -> [[String]] {
        guard !tokens.isEmpty else { return [] }
        var results: [[String]] = []
        var seen: Set<[String]> = [tokens]

        func add(_ candidate: [String]) {
            guard results.count < Self.maximumVariants,
                  candidate != tokens,
                  seen.insert(candidate).inserted else { return }
            results.append(candidate)
        }

        // Digits → words ("21" → "twenty one"; keeps digits under 1000).
        var digitExpanded: [String] = []
        var changed = false
        for token in tokens {
            if let value = Int(token), (0...999).contains(value), let words = words(for: value) {
                digitExpanded.append(contentsOf: words)
                changed = true
            } else {
                digitExpanded.append(token)
            }
        }
        if changed { add(digitExpanded) }

        // Words → digits ("twenty one" → "21"); also handles lone units.
        var wordExpanded: [String] = []
        var index = 0
        while index < tokens.count {
            if let (value, length) = parseNumber(in: tokens, at: index) {
                wordExpanded.append(String(value))
                index += length
            } else {
                wordExpanded.append(tokens[index])
                index += 1
            }
        }
        if wordExpanded != tokens { add(wordExpanded) }

        // Joined form for runs like "twenty one" → "twentyone".
        var joined = tokens
        var joinedChanged = false
        index = 0
        while index < joined.count {
            if let (_, length) = parseNumber(in: joined, at: index), length > 1 {
                joined[index..<(index + length)] = [joined[index..<(index + length)].joined()]
                joinedChanged = true
            } else {
                index += 1
            }
        }
        if joinedChanged { add(joined) }

        return results
    }

    /// Parses a number-word run at `index`; returns the value and token count.
    private func parseNumber(in tokens: [String], at index: Int) -> (Int, Int)? {
        let token = tokens[index]
        if let value = Self.teens[token] { return (value, 1) }
        if let tens = Self.tens[token] {
            if index + 1 < tokens.count, let unit = Self.units[tokens[index + 1]], unit > 0 {
                return (tens + unit, 2)
            }
            return (tens, 1)
        }
        if let value = Self.units[token] { return (value, 1) }
        return nil
    }

    /// Spells out a 0...999 value as number-word tokens.
    private func words(for value: Int) -> [String]? {
        switch value {
        case 0...9:
            return Self.units.first { $0.value == value }.map { [$0.key] }
        case 10...19:
            return Self.teens.first { $0.value == value }.map { [$0.key] }
        case 20...99:
            let ten = value / 10 * 10
            let unit = value % 10
            guard let tenWord = Self.tens.first(where: { $0.value == ten })?.key else { return nil }
            if unit == 0 { return [tenWord] }
            guard let unitWord = Self.units.first(where: { $0.value == unit })?.key else { return nil }
            return [tenWord, unitWord]
        default:
            let hundreds = value / 100
            let rest = value % 100
            guard let hundredWord = Self.units.first(where: { $0.value == hundreds })?.key else { return nil }
            var result = [hundredWord, "hundred"]
            if rest > 0, let restWords = words(for: rest) { result.append(contentsOf: restWords) }
            return result
        }
    }
}
