import Foundation

/// A contiguous Character-offset range inside a lyric snippet that should be
/// rendered emphasized. Offsets address `String` characters of the snippet the
/// UI displays, so they map straight onto attributed-string runs.
struct LyricsHighlightRange: Hashable, Sendable {
    var start: Int
    var length: Int

    var end: Int { start + length }
}

/// Computes the ranges of a displayed snippet that match query terms, then
/// merges adjacent hits separated only by whitespace so multi-word phrases
/// highlight as one run.
enum LyricsHighlighter {
    /// Ranges in Character offsets, merged when separated by a single space.
    static func ranges(in snippet: String, terms: LyricsQueryTerms) -> [LyricsHighlightRange] {
        ranges(in: snippet, tokens: terms.tokens)
    }

    /// Same computation for a bare token list.
    static func ranges(in snippet: String, tokens: [String]) -> [LyricsHighlightRange] {
        let wanted = Set(tokens.filter { !$0.isEmpty })
        guard !wanted.isEmpty, !snippet.isEmpty else { return [] }
        var words: [(range: Range<String.Index>, token: String)] = []
        var wordStart: String.Index?
        for index in snippet.indices {
            let character = snippet[index]
            let isWord = character.isLetter || character.isNumber
            if isWord, wordStart == nil {
                wordStart = index
            } else if !isWord, let start = wordStart {
                let token = SearchText.normalizedKey(String(snippet[start..<index]))
                if !token.isEmpty { words.append((start..<index, token)) }
                wordStart = nil
            }
        }
        if let start = wordStart {
            let token = SearchText.normalizedKey(String(snippet[start...]))
            if !token.isEmpty { words.append((start..<snippet.endIndex, token)) }
        }
        var ranges: [LyricsHighlightRange] = []
        for word in words {
            let matches = wanted.contains { term in
                word.token == term || (term.count >= 2 && word.token.hasPrefix(term))
            }
            guard matches else { continue }
            let start = snippet.distance(from: snippet.startIndex, to: word.range.lowerBound)
            let length = snippet.distance(from: word.range.lowerBound, to: word.range.upperBound)
            if let last = ranges.last, start - last.end <= 1 {
                ranges[ranges.count - 1].length = start + length - last.start
            } else {
                ranges.append(LyricsHighlightRange(start: start, length: length))
            }
        }
        return ranges
    }

    /// The snippet annotated as (text, isHighlighted) segments in order —
    /// what an attributed-string builder consumes.
    static func segments(in snippet: String, terms: LyricsQueryTerms) -> [(text: Substring, highlighted: Bool)] {
        let ranges = ranges(in: snippet, terms: terms)
        guard !ranges.isEmpty else { return snippet.isEmpty ? [] : [(snippet[...], false)] }
        let characters = Array(snippet)
        var segments: [(text: Substring, highlighted: Bool)] = []
        var cursor = 0
        for range in ranges {
            if range.start > cursor {
                segments.append((Substring(characters[cursor..<range.start]), false))
            }
            segments.append((Substring(characters[range.start..<range.end]), true))
            cursor = range.end
        }
        if cursor < characters.count {
            segments.append((Substring(characters[cursor..<characters.count]), false))
        }
        return segments
    }
}
