import Foundation

/// Strips emoji and pictographic decoration from queries and expands
/// regional-indicator flag pairs into ISO country codes and names, so
/// "🇯🇵 city pop" can still reach the catalogue.
enum SearchSymbolScrubber {
    /// ISO 3166-1 alpha-2 country codes for every complete flag pair found.
    static func flagCodes(in text: String) -> [String] {
        var codes: [String] = []
        var pending: UInt32?
        for scalar in text.unicodeScalars {
            guard (0x1F1E6...0x1F1FF).contains(scalar.value) else {
                pending = nil
                continue
            }
            if let first = pending {
                var view = String.UnicodeScalarView()
                view.append(Unicode.Scalar(0x41 + (first - 0x1F1E6))!)
                view.append(Unicode.Scalar(0x41 + (scalar.value - 0x1F1E6))!)
                codes.append(String(view))
                pending = nil
            } else {
                pending = scalar.value
            }
        }
        return codes
    }

    /// Localized country names for each flag found, in order.
    static func flagNames(in text: String, locale: Locale = .current) -> [String] {
        flagCodes(in: text).compactMap { locale.localizedString(forRegionCode: $0) }
    }

    /// Text with emoji, pictographs, skin-tone modifiers, ZWJ sequences and
    /// variation selectors removed; flags are removed (extract them first via
    /// `flagCodes`/`flagNames` when they carry meaning).
    static func scrubbed(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if (0x1F1E6...0x1F1FF).contains(scalar.value) {
                // Skip a full flag pair (or the lone trailing indicator).
                index += (index + 1 < scalars.count
                    && (0x1F1E6...0x1F1FF).contains(scalars[index + 1].value)) ? 2 : 1
                continue
            }
            if !isEmojiOrDecoration(scalar) {
                result.unicodeScalars.append(scalar)
            }
            index += 1
        }
        return SearchText.collapseWhitespace(result)
    }

    /// Scrubbed text plus the English-ish flag country names appended, so flag
    /// queries keep their meaning ("🇫🇷 rap" → "rap france").
    static func expanded(_ text: String) -> String {
        let base = scrubbed(text)
        let names = flagNames(in: text).map { SearchText.normalizedKey($0) }.filter { !$0.isEmpty }
        return (base + " " + names.joined(separator: " ")).trimmingCharacters(in: .whitespaces)
    }

    /// Whether the text contains any emoji or flag content at all.
    static func containsEmoji(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            isEmojiOrDecoration($0) || (0x1F1E6...0x1F1FF).contains($0.value)
        }
    }

    private static func isEmojiOrDecoration(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        if scalar.properties.isEmojiPresentation { return true }
        switch value {
        case 0x200D,              // zero-width joiner
             0xFE0F,              // variation selector-16
             0x20E3,              // combining keycap
             0x1F3FB...0x1F3FF,   // skin tones
             0xE0020...0xE007F,   // tag characters
             0x1F000...0x1FAFF,   // pictographic planes
             0x2600...0x27BF,     // misc symbols + dingbats
             0x2190...0x21FF,     // arrows
             0x2B00...0x2BFF:     // supplemental arrows/stars
            return true
        default:
            return false
        }
    }
}
