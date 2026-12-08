import Foundation

struct LyricsQueryTerms: Sendable {
    static let tokenLimit = 12

    var tokens: [String]
    var phrases: [[String]]
    var requiresPhrase: Bool
    var isUnsegmented: Bool

    init(query: SearchAnalyzedQuery) {
        let base = query.contentTokens.isEmpty ? query.tokens : query.contentTokens
        let quoted = query.quotedPhrases.map { SearchText.tokens(ofNormalized: $0) }.filter { !$0.isEmpty }
        requiresPhrase = !quoted.isEmpty
        if quoted.isEmpty {
            tokens = Array(base.prefix(Self.tokenLimit))
            phrases = tokens.count > 1 ? [tokens] : []
        } else {
            tokens = Array(quoted.flatMap { $0 }.prefix(Self.tokenLimit))
            phrases = quoted
        }
        isUnsegmented = tokens.contains(where: SearchIndexFuzzyLookup.isUnsegmented)
    }

    var isEmpty: Bool { tokens.isEmpty }

    var longestToken: String {
        tokens.max { $0.count < $1.count } ?? ""
    }

    var phraseExpression: String? {
        phrases.isEmpty ? nil : SearchIndexQueryBuilder.phraseMatch(phrases.map { $0.joined(separator: " ") })
    }

    var prefixExpression: String {
        SearchIndexQueryBuilder.prefixMatch(tokens, matchingAll: true)
    }

    func isSatisfied(byNormalized text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if requiresPhrase {
            let flattened = text.replacingOccurrences(of: "\n", with: " ")
            return phrases.allSatisfy { flattened.contains($0.joined(separator: " ")) }
        }
        return tokens.allSatisfy { text.contains($0) }
    }
}

struct LyricsMatch: Sendable {
    var snippet: String
    var quality: Double
}

struct LyricsPreparedText: Sendable {
    var original: String
    var normalized: String
}

enum LyricsSnippetBuilder {
    static let maximumSnippetLength = 120
    static let maximumLines = 400
    static let maximumCharacters = 24_000

    static func prepared(_ text: String) -> LyricsPreparedText {
        var lines: [String] = []
        var normalized: [String] = []
        var characters = 0
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = SearchText.collapseWhitespace(String(raw))
            guard !line.isEmpty else { continue }
            let key = SearchText.normalizedKey(line)
            guard !key.isEmpty else { continue }
            characters += line.count
            if lines.count >= maximumLines || characters > maximumCharacters { break }
            lines.append(line)
            normalized.append(key)
        }
        return LyricsPreparedText(original: lines.joined(separator: "\n"), normalized: normalized.joined(separator: "\n"))
    }

    static func bestMatch(original: String, translated: String?, terms: LyricsQueryTerms, phraseMatched: Bool) -> LyricsMatch? {
        let primary = bestMatch(in: original, terms: terms, phraseMatched: phraseMatched)
        guard let translated, !translated.isEmpty, (primary?.quality ?? 0) < 1 else { return primary }
        let secondary = bestMatch(in: translated, terms: terms, phraseMatched: phraseMatched)
        guard let secondary else { return primary }
        guard let primary else { return secondary }
        return secondary.quality > primary.quality ? secondary : primary
    }

    static func bestMatch(in text: String, terms: LyricsQueryTerms, phraseMatched: Bool) -> LyricsMatch? {
        guard !terms.isEmpty else { return nil }
        let compactQuery = terms.tokens.joined()
        var best: (line: Substring, quality: Double)?
        for line in text.split(whereSeparator: \.isNewline) {
            let key = SearchText.normalizedKey(String(line))
            guard !key.isEmpty else { continue }
            let lineTokens = SearchText.tokens(ofNormalized: key)
            var quality = 0.0
            if !terms.phrases.isEmpty, terms.phrases.allSatisfy({ SearchText.containsTokenSequence($0, in: lineTokens) }) {
                return LyricsMatch(snippet: trimmed(String(line)), quality: 1)
            }
            if terms.isUnsegmented, key.filter({ $0 != " " }).contains(compactQuery) {
                return LyricsMatch(snippet: trimmed(String(line)), quality: 1)
            }
            if !terms.requiresPhrase, terms.tokens.count > 1, containsSequenceAllowingPrefix(terms.tokens, in: lineTokens) {
                quality = 0.95
            } else {
                let matched = terms.tokens.filter { token in
                    lineTokens.contains { $0 == token || (token.count >= 2 && $0.hasPrefix(token)) }
                }.count
                if matched > 0 {
                    quality = 0.4 + 0.45 * Double(matched) / Double(terms.tokens.count)
                } else if terms.isUnsegmented, terms.tokens.contains(where: { key.contains($0) }) {
                    quality = 0.6
                }
            }
            if quality > (best?.quality ?? 0) { best = (line, quality) }
        }
        guard let best else { return nil }
        let quality = phraseMatched ? max(best.quality, 0.9) : best.quality
        if terms.requiresPhrase, quality < 0.9 { return nil }
        return LyricsMatch(snippet: trimmed(String(best.line)), quality: quality)
    }

    static func trimmed(_ line: String) -> String {
        let collapsed = SearchText.collapseWhitespace(line)
        guard collapsed.count > maximumSnippetLength else { return collapsed }
        var cut = String(collapsed.prefix(maximumSnippetLength - 1))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > maximumSnippetLength / 2 {
            cut = String(cut[..<space])
        }
        return cut + "…"
    }

    private static func containsSequenceAllowingPrefix(_ needle: [String], in haystack: [String]) -> Bool {
        guard let last = needle.last, needle.count <= haystack.count else { return false }
        let head = needle.dropLast()
        for start in 0...(haystack.count - needle.count) {
            let window = haystack[start..<(start + needle.count)]
            if Array(window.dropLast()) == Array(head), let tail = window.last, tail.hasPrefix(last) {
                return true
            }
        }
        return false
    }
}
