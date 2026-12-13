import Foundation

/// A duration constraint in seconds (`duration:>3min`, `duration:2-4min`).
struct SearchDurationRange: Hashable, Sendable {
    var minimumSeconds: Int?
    var maximumSeconds: Int?

    var isEmpty: Bool { minimumSeconds == nil && maximumSeconds == nil }

    func contains(seconds: Int) -> Bool {
        if let minimumSeconds, seconds < minimumSeconds { return false }
        if let maximumSeconds, seconds > maximumSeconds { return false }
        return true
    }

    func contains(milliseconds: Int64) -> Bool {
        contains(seconds: Int(milliseconds / 1000))
    }
}

/// A typed `key:value` field filter beyond the basic operators.
enum SearchExtendedField: Hashable, Sendable {
    /// `decade:1990s` or `decade:90s` — carried as the decade's start year.
    case decade(Int)
    /// `year:1994`, `year:1990-1999`.
    case yearRange(ClosedRange<Int>)
    /// `duration:>3min`, `duration:<90s`, `duration:2-4min`.
    case duration(SearchDurationRange)
    /// `lang:es` / `language:japanese` — carried as an ISO-639-1 code.
    case language(String)
    /// `explicit:clean` / `explicit:yes`.
    case explicit(Bool)
}

/// The result of stripping extended field filters out of a query string.
struct SearchExtendedFilters: Hashable, Sendable {
    var fields: [SearchExtendedField]
    /// The query text with all recognized field terms removed.
    var remainingText: String

    var decade: Int? { fields.compactMap { if case let .decade(d) = $0 { return d }; return nil }.first }
    var yearRange: ClosedRange<Int>? { fields.compactMap { if case let .yearRange(r) = $0 { return r }; return nil }.first }
    var duration: SearchDurationRange? { fields.compactMap { if case let .duration(d) = $0 { return d }; return nil }.first }
    var language: String? { fields.compactMap { if case let .language(l) = $0 { return l }; return nil }.first }
    var explicit: Bool? { fields.compactMap { if case let .explicit(e) = $0 { return e }; return nil }.first }

    /// Evaluates every field that maps onto a real entity attribute.
    func matches(_ entity: SearchEntity) -> Bool {
        for field in fields {
            switch field {
            case let .decade(start):
                guard let year = entity.releaseYear, (start...start + 9).contains(year) else { return false }
            case let .yearRange(range):
                guard let year = entity.releaseYear, range.contains(year) else { return false }
            case let .duration(range):
                guard entity.durationMs > 0, range.contains(milliseconds: entity.durationMs) else { return false }
            case let .explicit(wanted):
                guard entity.kind == .song || entity.kind == .album else { return false }
                if entity.isExplicit != wanted { return false }
            case .language:
                continue // no language attribute on entities yet
            }
        }
        return true
    }
}

/// Parses `decade:`, `year:`, `duration:`/`length:`, `lang:`/`language:` and
/// `explicit:` field terms, complementing the base `SearchQueryOperators` set.
enum SearchExtendedFieldParser {
    private static let languageNames: [String: String] = [
        "english": "en", "spanish": "es", "french": "fr", "german": "de",
        "italian": "it", "portuguese": "pt", "japanese": "ja", "korean": "ko",
        "chinese": "zh", "mandarin": "zh", "cantonese": "zh", "hindi": "hi",
        "russian": "ru", "arabic": "ar", "turkish": "tr", "dutch": "nl",
        "swedish": "sv", "polish": "pl", "thai": "th", "vietnamese": "vi",
        "indonesian": "id", "ukrainian": "uk", "hebrew": "he", "finnish": "fi"
    ]

    static func parse(_ raw: String) -> SearchExtendedFilters {
        var fields: [SearchExtendedField] = []
        var kept: [String] = []
        for piece in split(raw) {
            guard let colon = piece.firstIndex(of: ":"), colon != piece.startIndex else {
                kept.append(piece)
                continue
            }
            let key = piece[..<colon].lowercased()
            let rawValue = String(piece[piece.index(after: colon)...])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"\u{201C}\u{201D} "))
            guard let field = field(key: key, rawValue: rawValue) else {
                kept.append(piece)
                continue
            }
            fields.append(field)
        }
        return SearchExtendedFilters(
            fields: fields,
            remainingText: SearchText.collapseWhitespace(kept.joined(separator: " "))
        )
    }

    private static func field(key: String, rawValue: String) -> SearchExtendedField? {
        let value = SearchText.normalizedKey(rawValue)
        guard !value.isEmpty else { return nil }
        switch key {
        case "decade", "era":
            guard let start = decadeStart(value) else { return nil }
            return .decade(start)
        case "year":
            guard let range = yearRange(value) else { return nil }
            return .yearRange(range)
        case "duration", "length", "len":
            guard let range = durationRange(rawValue) else { return nil }
            return .duration(range)
        case "lang", "language":
            return languageCode(value).map { .language($0) }
        case "explicit", "rating":
            switch value {
            case "clean", "no", "false", "off", "safe": return .explicit(false)
            case "explicit", "yes", "true", "on", "dirty": return .explicit(true)
            default: return nil
            }
        default:
            return nil
        }
    }

    /// "1990s", "90s", "eighties" → decade start year.
    private static func decadeStart(_ value: String) -> Int? {
        let digits = value.filter(\.isNumber)
        if value.hasSuffix("s") {
            if digits.count == 4, let decade = Int(digits), decade % 10 == 0 {
                return (1900...2090).contains(decade) ? decade : nil
            }
            if digits.count == 2, let short = Int(digits) {
                return short < 30 ? 2000 + short : 1900 + short
            }
        }
        if digits.isEmpty, let word = value.split(separator: " ").first {
            return SearchQueryVocabulary.decadeWords[String(word)]
        }
        return nil
    }

    /// "1994", "1990-1999", "90s", "1990s" → year range.
    private static func yearRange(_ value: String) -> ClosedRange<Int>? {
        if let decade = decadeStart(value) { return decade...(decade + 9) }
        let numbers = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let first = numbers.first, (1900...2100).contains(first) else { return nil }
        let last = numbers.count > 1 && (1900...2100).contains(numbers[1]) ? numbers[1] : first
        return min(first, last)...max(first, last)
    }

    /// ">3min", "<90s", ">=4m", "2-4min", "3:30", "short", "long" → seconds range.
    private static func durationRange(_ rawValue: String) -> SearchDurationRange? {
        var text = rawValue.lowercased().trimmingCharacters(in: .whitespaces)
        if text == "short" { return SearchDurationRange(minimumSeconds: nil, maximumSeconds: 180) }
        if text == "long" { return SearchDurationRange(minimumSeconds: 360, maximumSeconds: nil) }

        var comparator: String?
        for prefix in [">=", "<=", ">", "<", "at least", "at most", "under", "over"] {
            if text.hasPrefix(prefix) {
                comparator = prefix
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        // Range form "2-4min" / "120-240".
        if comparator == nil, let dash = text.firstIndex(of: "-") {
            let low = seconds(String(text[..<dash]))
            let high = seconds(String(text[text.index(after: dash)...]))
            if let low, let high { return SearchDurationRange(minimumSeconds: min(low, high), maximumSeconds: max(low, high)) }
        }

        guard let value = seconds(text) else { return nil }
        switch comparator {
        case ">", ">=": return SearchDurationRange(minimumSeconds: value, maximumSeconds: nil)
        case "<", "<=", "at most", "under": return SearchDurationRange(minimumSeconds: nil, maximumSeconds: value)
        case "at least", "over": return SearchDurationRange(minimumSeconds: value, maximumSeconds: nil)
        default:
            // Bare duration means "about this long" — a ±20% window.
            return SearchDurationRange(
                minimumSeconds: Int(Double(value) * 0.8),
                maximumSeconds: Int(Double(value) * 1.2)
            )
        }
    }

    /// Seconds for "3min", "90s", "4m", "3:30" or a bare number (seconds).
    private static func seconds(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let colon = text.firstIndex(of: ":") {
            guard let minutes = Int(text[..<colon]),
                  let secs = Int(text[text.index(after: colon)...]), (0..<60).contains(secs) else { return nil }
            return minutes * 60 + secs
        }
        for (suffix, multiplier) in [("minutes", 60), ("minute", 60), ("mins", 60), ("min", 60), ("m", 60),
                                     ("seconds", 1), ("secs", 1), ("sec", 1), ("s", 1)] {
            if text.hasSuffix(suffix), let value = Int(text.dropLast(suffix.count)) { return value * multiplier }
        }
        return Int(text)
    }

    private static func languageCode(_ value: String) -> String? {
        if let code = languageNames[value] { return code }
        if value.count == 2, value.allSatisfy({ $0.isLetter && $0.isASCII }) { return value }
        return nil
    }

    /// Quote-aware piece splitter (keeps `key:"quoted value"` together).
    private static func split(_ raw: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var quoted = false
        var afterColon = false
        for character in raw {
            if character == "\"" || character == "\u{201C}" || character == "\u{201D}" {
                quoted.toggle()
                current.append("\"")
                continue
            }
            if character.isWhitespace, !(quoted && afterColon) {
                if quoted {
                    current.append(character)
                } else if !current.isEmpty {
                    pieces.append(current)
                    current = ""
                    afterColon = false
                }
                continue
            }
            if character == ":", !quoted { afterColon = true }
            current.append(character)
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}

/// Extracts natural-language negations from a query: "-phrase", "NOT x",
/// "without x", "except x", "anything but x", "other than x".
struct SearchNegationExtractor: Sendable {
    /// The query minus its negations, plus every excluded phrase.
    struct Result: Hashable, Sendable {
        var text: String
        var excludedTerms: [String]
    }

    private static let markerWords: Set<String> = ["without", "except", "excluding", "minus", "nor"]
    private static let markerBigrams: [[String]] = [["but", "not"], ["anything", "but"], ["other", "than"], ["not", "by"]]
    private static let boundaryWords: Set<String> = ["or", "and", "but", "with", "from", "in"]
    private static let maximumExcludedTokens = 4

    init() {}

    func extract(from raw: String) -> Result {
        var remaining = raw
        var excluded: [String] = []

        // Dash-prefixed pieces: -word or -"quoted phrase".
        for piece in dashPrefixedPieces(in: remaining) {
            let term = SearchText.normalizedKey(piece)
            if !term.isEmpty {
                excluded.append(term)
                // Quoted form first (more specific), then the bare dash form.
                remaining = remaining.replacingOccurrences(of: "-\"" + piece + "\"", with: " ")
                remaining = remaining.replacingOccurrences(of: "-" + piece, with: " ")
            }
        }

        // Marker-word negation on normalized tokens.
        let tokens = SearchText.tokens(remaining)
        var removed = [Bool](repeating: false, count: tokens.count)
        var index = 0
        while index < tokens.count {
            // markerEnd is the first token AFTER the negation marker phrase.
            var markerEnd: Int?
            if Self.markerWords.contains(tokens[index]) {
                markerEnd = index + 1
            } else {
                for bigram in Self.markerBigrams
                where index + bigram.count <= tokens.count
                    && Array(tokens[index..<(index + bigram.count)]) == bigram {
                    markerEnd = index + bigram.count
                    break
                }
            }
            guard let markerEnd, markerEnd <= tokens.count else {
                index += 1
                continue
            }
            for position in index..<markerEnd { removed[position] = true }
            var captured: [String] = []
            var cursor = markerEnd
            while cursor < tokens.count, captured.count < Self.maximumExcludedTokens,
                  !Self.boundaryWords.contains(tokens[cursor]), !removed[cursor] {
                captured.append(tokens[cursor])
                removed[cursor] = true
                cursor += 1
            }
            if captured.isEmpty {
                // Nothing followed the marker — leave it in place.
                for position in index..<markerEnd { removed[position] = false }
                index += 1
            } else {
                excluded.append(captured.joined(separator: " "))
                index = cursor
            }
        }

        let kept = tokens.indices.filter { !removed[$0] }.map { tokens[$0] }
        // If negation consumed the whole query, keep the original text —
        // an all-excluded search is useless.
        if kept.isEmpty, !tokens.isEmpty {
            return Result(text: SearchText.normalizedKey(raw), excludedTerms: [])
        }
        return Result(text: kept.joined(separator: " "), excludedTerms: excluded)
    }

    /// `-word` and `-"quoted phrase"` pieces in the raw text.
    private func dashPrefixedPieces(in raw: String) -> [String] {
        var pieces: [String] = []
        let scalars = Array(raw)
        var index = 0
        while index < scalars.count {
            let isDash = scalars[index] == "-"
            let precededByBoundary = index == 0 || scalars[index - 1].isWhitespace
            guard isDash, precededByBoundary else {
                index += 1
                continue
            }
            var cursor = index + 1
            if cursor < scalars.count, scalars[cursor] == "\"" {
                cursor += 1
                let start = cursor
                while cursor < scalars.count, scalars[cursor] != "\"" { cursor += 1 }
                if cursor > start { pieces.append(String(scalars[start..<cursor])) }
            } else {
                let start = cursor
                while cursor < scalars.count, !scalars[cursor].isWhitespace { cursor += 1 }
                if cursor > start { pieces.append(String(scalars[start..<cursor])) }
            }
            index = max(cursor, index + 1)
        }
        return pieces
    }
}
