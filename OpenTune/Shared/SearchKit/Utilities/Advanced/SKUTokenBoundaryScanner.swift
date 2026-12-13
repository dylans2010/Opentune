import Foundation

/// Finds token boundaries in a string and reports the token that contains a
/// cursor offset. Used to complete the word under the caret rather than the
/// whole query.
enum SKUTokenBoundaryScanner {
    struct Token: Sendable, Equatable {
        var text: String
        var range: Range<Int>
    }

    static func tokens(in text: String) -> [Token] {
        var tokens: [Token] = []
        var start: Int?
        var buffer = ""
        for (offset, character) in text.enumerated() {
            if character.isLetter || character.isNumber || character == "'" {
                if start == nil { start = offset }
                buffer.append(character)
            } else if let tokenStart = start {
                tokens.append(Token(text: buffer, range: tokenStart..<(tokenStart + buffer.count)))
                start = nil
                buffer = ""
            }
        }
        if let tokenStart = start {
            tokens.append(Token(text: buffer, range: tokenStart..<(tokenStart + buffer.count)))
        }
        return tokens
    }

    /// Token that contains `offset`, or the nearest token before it.
    static func token(at offset: Int, in text: String) -> Token? {
        let all = tokens(in: text)
        if let exact = all.first(where: { $0.range.contains(offset) }) { return exact }
        return all.last { $0.range.upperBound <= offset }
    }

    /// Completes the last token — what an autocomplete call should search for.
    static func completionPrefix(in text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let last = trimmed.last, last.isWhitespace { return "" }
        return token(at: trimmed.count, in: trimmed)?.text ?? ""
    }
}
