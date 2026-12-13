import Foundation

/// The script family a scalar belongs to for tokenization purposes.
enum SearchTokenScript: String, Hashable, Sendable, CaseIterable {
    case latin
    case number
    case han
    case kana
    case hangul
    case thai
    case other
}

/// One token produced by `SearchUnicodeTokenizer`. `isBigram` marks the
/// overlapping two-character fragments emitted for unsegmented scripts
/// (Chinese, Thai, …) where words carry no spaces.
struct SearchUnicodeToken: Hashable, Sendable {
    var text: String
    var script: SearchTokenScript
    var isBigram: Bool
}

/// Script-aware tokenizer. Latin-like runs become word tokens; scripts without
/// whitespace segmentation (Han, Thai and friends) additionally emit
/// overlapping bigrams so substring search can still anchor on them.
enum SearchUnicodeTokenizer {
    /// Scripts treated as unsegmented — mirrors the ranges
    /// `SearchIndexFuzzyLookup.isUnsegmented` accepts.
    static let unsegmented: Set<SearchTokenScript> = [.han, .kana, .thai]

    static func script(of scalar: Unicode.Scalar) -> SearchTokenScript {
        if scalar.properties.numericType != nil { return .number }
        guard scalar.properties.isAlphabetic else { return .other }
        switch scalar.value {
        case 0x0E00...0x0E7F, 0x1000...0x109F, 0x1780...0x17FF:
            return .thai
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D:
            return .kana
        case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3134F:
            return .han
        case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF:
            return .hangul
        default:
            return .latin
        }
    }

    /// Segments folded text into tokens. Word boundaries fall on whitespace,
    /// non-alphanumeric scalars, and every script-class change, so "song"
    /// yields the Han run and "song" separately instead of one glued token.
    static func tokens(of text: String) -> [SearchUnicodeToken] {
        let folded = SearchText.folded(text)
        var result: [SearchUnicodeToken] = []
        var current = String.UnicodeScalarView()
        var currentScript: SearchTokenScript?
        func flush() {
            guard let script = currentScript, !current.isEmpty else {
                current.removeAll(keepingCapacity: true)
                return
            }
            let segment = String(current)
            result.append(SearchUnicodeToken(text: segment, script: script, isBigram: false))
            if unsegmented.contains(script), segment.unicodeScalars.count >= 2 {
                let scalars = Array(segment.unicodeScalars)
                for index in 0..<(scalars.count - 1) {
                    var gram = String.UnicodeScalarView()
                    gram.append(scalars[index])
                    gram.append(scalars[index + 1])
                    result.append(SearchUnicodeToken(text: String(gram), script: script, isBigram: true))
                }
            }
            current.removeAll(keepingCapacity: true)
            currentScript = nil
        }
        for scalar in folded.unicodeScalars {
            let script = self.script(of: scalar)
            guard script != .other else {
                flush()
                continue
            }
            if script == .latin, currentScript == .number {
                // Letters glued to digits ("beatles1") split into two tokens.
                flush()
            }
            if currentScript == nil {
                currentScript = script == .number ? .number : script
            } else if currentScript != script, !compatible(currentScript!, script) {
                flush()
                currentScript = script
            }
            current.append(scalar)
        }
        flush()
        return result
    }

    /// Just the token strings — the shape index token columns consume.
    static func normalizedTokens(of text: String) -> [String] {
        tokens(of: text).map(\.text)
    }

    /// Hangul syllables and Kana often mix inside one word with Latin or Han
    /// runs; keep them inside the current segment instead of splitting.
    private static func compatible(_ existing: SearchTokenScript, _ incoming: SearchTokenScript) -> Bool {
        switch (existing, incoming) {
        case (.number, .latin), (.latin, .number):
            return false
        case (.kana, .han), (.han, .kana):
            return true
        default:
            return existing == incoming
        }
    }
}
