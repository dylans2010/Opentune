import Foundation

/// One quoted exact-phrase segment pulled from a raw query.
struct SearchQuotedSegment: Hashable, Sendable {
    /// The phrase text between the quotes.
    var phrase: String
    /// Its normalized lookup form.
    var normalized: String
    /// `"…"` (true) vs `'…'` (false).
    var isDoubleQuoted: Bool
    /// Range of the whole quoted span (quotes included) in the original.
    var range: Range<String.Index>
}

/// Standalone quoted-phrase extraction for arbitrary strings — supports both
/// double and single quotes and reports the remainder of the query, unlike
/// the parser's internal `quotedPhrases` locking pass.
enum SearchExactPhraseExtractor {
    /// Every quoted segment in `raw`, in order of appearance.
    static func segments(in raw: String) -> [SearchQuotedSegment] {
        var segments: [SearchQuotedSegment] = []
        var open: (quote: Character, quoteIndex: String.Index, innerStart: String.Index)?
        let doubleQuotes: Set<Character> = ["\"", "\u{201C}", "\u{201D}"]
        let singleQuotes: Set<Character> = ["'", "\u{2018}", "\u{2019}"]
        var index = raw.startIndex
        while index < raw.endIndex {
            let character = raw[index]
            if let current = open {
                if character == current.quote {
                    let phrase = String(raw[current.innerStart..<index])
                    if !phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        segments.append(SearchQuotedSegment(
                            phrase: phrase,
                            normalized: SearchText.normalizedKey(phrase),
                            isDoubleQuoted: doubleQuotes.contains(current.quote),
                            range: current.quoteIndex..<raw.index(after: index)
                        ))
                    }
                    open = nil
                }
            } else if doubleQuotes.contains(character) {
                open = (character, index, raw.index(after: index))
            } else if singleQuotes.contains(character) {
                // Only treat ' as a quote opener at a word boundary —
                // mid-word apostrophes are not quoting.
                let precededByBoundary = index == raw.startIndex
                    || raw[raw.index(before: index)].isWhitespace
                if precededByBoundary { open = (character, index, raw.index(after: index)) }
            }
            index = raw.index(after: index)
        }
        return segments
    }

    /// `raw` with all quoted segments (quotes included) removed.
    static func remainder(of raw: String) -> String {
        let found = segments(in: raw)
        guard !found.isEmpty else { return raw }
        var result = ""
        var cursor = raw.startIndex
        for segment in found {
            result += raw[cursor..<segment.range.lowerBound]
            cursor = segment.range.upperBound
        }
        result += raw[cursor...]
        return SearchText.collapseWhitespace(result)
    }
}
