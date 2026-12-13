import Foundation

/// Extracts a bounded snippet around the first match so a lyric hit shows the
/// words that matter instead of the start of the song.
enum SKUSnippetWindow {
    struct Snippet: Sendable, Equatable {
        var text: String
        var didTruncateStart: Bool
        var didTruncateEnd: Bool
    }

    static func make(
        _ text: String,
        matchRange: Range<String.Index>?,
        characterBudget: Int = 140
    ) -> Snippet {
        guard characterBudget > 8 else {
            return Snippet(text: text, didTruncateStart: false, didTruncateEnd: false)
        }
        guard let matchRange else {
            if text.count <= characterBudget {
                return Snippet(text: text, didTruncateStart: false, didTruncateEnd: false)
            }
            let end = text.index(text.startIndex, offsetBy: characterBudget)
            return Snippet(text: String(text[..<end]), didTruncateStart: false, didTruncateEnd: true)
        }

        let context = (characterBudget - text.distance(from: matchRange.lowerBound, to: matchRange.upperBound)) / 2
        let leading = max(0, context)
        let startOffset = max(0, text.distance(from: text.startIndex, to: matchRange.lowerBound) - leading)
        let start = text.index(text.startIndex, offsetBy: startOffset)
        let remaining = characterBudget - text.distance(from: start, to: matchRange.lowerBound)
        let tailOffset = min(text.count, text.distance(from: text.startIndex, to: matchRange.upperBound) + max(0, remaining))
        let end = text.index(text.startIndex, offsetBy: tailOffset)

        // Do not cut a word in half at either edge.
        let snippet = text[start..<end]
        return Snippet(
            text: snippet.trimmingCharacters(in: .whitespacesAndNewlines),
            didTruncateStart: startOffset > 0,
            didTruncateEnd: tailOffset < text.count
        )
    }

    /// Word-boundary search used by the caller to build `matchRange`.
    static func firstRange(of needle: String, in haystack: String) -> Range<String.Index>? {
        guard !needle.isEmpty else { return nil }
        return haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive])
    }
}
