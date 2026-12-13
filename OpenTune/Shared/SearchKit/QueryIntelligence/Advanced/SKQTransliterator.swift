import Foundation

/// Latinises non-Latin text for cross-keyboard matching: Cyrillic and Greek
/// letters are transliterated, accented Latin is folded, the rest is kept.
struct SKQTransliterator: Sendable {
    private static let cyrillic: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
        "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
        "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
        "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
    ]
    private static let greek: [Character: String] = [
        "α": "a", "β": "v", "γ": "g", "δ": "d", "ε": "e", "ζ": "z", "η": "i",
        "θ": "th", "ι": "i", "κ": "k", "λ": "l", "μ": "m", "ν": "n", "ξ": "x",
        "ο": "o", "π": "p", "ρ": "r", "σ": "s", "ς": "s", "τ": "t", "υ": "y",
        "φ": "f", "χ": "ch", "ψ": "ps", "ω": "o"
    ]

    /// Latin form of the text, or nil when it adds nothing.
    func latinize(_ text: String) -> String? {
        var result = ""
        for character in text.lowercased() {
            if let mapped = Self.cyrillic[character] ?? Self.greek[character] {
                result.append(mapped)
            } else {
                result.append(character)
            }
        }
        let folded = result.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        let trimmed = folded.replacingOccurrences(of: "  ", with: " ")
        return trimmed == text.lowercased() ? nil : trimmed
    }

    /// Both the input and its Latin form, de-duplicated.
    func variants(of text: String) -> [String] {
        guard let latin = latinize(text), !latin.isEmpty else { return [text] }
        return latin == text ? [text] : [text, latin]
    }

    /// True when the text contains non-Latin letters that get transliterated.
    func needsTransliteration(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let value = scalar.value
            return (0x0400...0x04FF).contains(value) || (0x0370...0x03FF).contains(value)
        }
    }
}
