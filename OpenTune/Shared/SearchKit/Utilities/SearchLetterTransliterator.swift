import Foundation

/// ASCII fallbacks for Latin letters that the system's diacritic-insensitive
/// fold leaves intact (ß, œ, ø, ł, đ …), plus combining-mark stripping.
enum SearchLetterTransliterator {
    /// Single letters that must expand to two ASCII letters (or a different
    /// base letter) because `.diacriticInsensitive` folding keeps them.
    private static let replacements: [Character: String] = [
        "\u{00DF}": "ss", "\u{1E9E}": "ss",   // sharp s
        "\u{00E6}": "ae", "\u{00C6}": "ae",   // ae ligature
        "\u{0153}": "oe", "\u{0152}": "oe",   // oe ligature
        "\u{00F8}": "o",  "\u{00D8}": "o",    // o stroke
        "\u{0111}": "d",  "\u{0110}": "d",    // d stroke
        "\u{00F0}": "d",  "\u{00D0}": "d",    // eth
        "\u{00FE}": "th", "\u{00DE}": "th",   // thorn
        "\u{0142}": "l",  "\u{0141}": "l",    // l stroke
        "\u{0131}": "i",                      // dotless i
        "\u{014B}": "n",  "\u{014A}": "n",    // eng
        "\u{0133}": "ij", "\u{0132}": "ij",   // ij ligature
        "\u{FB00}": "ff", "\u{FB01}": "fi", "\u{FB02}": "fl",
        "\u{FB03}": "ffi", "\u{FB04}": "ffl",
        "\u{00E7}": "c",  "\u{00C7}": "c"     // cedilla (belt & braces)
    ]

    /// Returns the folded form of `text` with the letters above replaced by
    /// their ASCII equivalents and residual combining marks removed. Non-Latin
    /// scripts (kana, Hangul, Cyrillic …) pass through untouched.
    static func asciiFolded(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            if let replacement = replacements[character] {
                result.append(replacement)
                continue
            }
            result.append(character)
        }
        let folded = result.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        )
        var cleaned = ""
        cleaned.reserveCapacity(folded.count)
        for scalar in folded.unicodeScalars where !isCombiningMark(scalar) {
            cleaned.unicodeScalars.append(scalar)
        }
        return cleaned
    }

    private static func isCombiningMark(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (0x0300...0x036F).contains(value)
            || (0x1AB0...0x1AFF).contains(value)
            || (0x1DC0...0x1DFF).contains(value)
            || (0x20D0...0x20FF).contains(value)
            || (0xFE20...0xFE2F).contains(value)
    }
}

extension SearchText {
    /// Normalized key that first transliterates special Latin letters to
    /// ASCII, so "Bjørk", "Bjork" and "Björk" queries share one key.
    static func asciiNormalizedKey(_ text: String) -> String {
        normalizedKey(SearchLetterTransliterator.asciiFolded(text))
    }

    /// Whether two strings are equal after the aggressive ASCII fold.
    static func asciiEquivalent(_ lhs: String, _ rhs: String) -> Bool {
        asciiNormalizedKey(lhs) == asciiNormalizedKey(rhs)
    }
}
