import Foundation

/// Removes emoji and pictographs from a query so an artist or title typed
/// with decoration still matches, without letting the pictographs pollute
/// index tokens.
struct SKQEmojiStripper: Sendable {
    /// Text with pictographs, variation selectors and joiners removed.
    func strip(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if isDecoration(scalar) { continue }
            scalars.append(scalar)
        }
        // Collapse the gaps the removed glyphs leave behind.
        return String(String(scalars))
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// True when a scalar is a pictograph, variation selector or zero-width
    /// joiner that carries no search meaning.
    func isDecoration(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        switch value {
        case 0xFE00...0xFE0F, 0x200D, 0x20E3, 0xE0020...0xE007F: return true
        default: break
        }
        let properties = scalar.properties
        if properties.isEmojiPresentation { return true }
        if properties.isEmoji && !properties.isAlphabetic && !scalar.isASCII { return true }
        return false
    }

    /// True when the query was decorated, i.e. stripping changed it.
    func hasDecoration(_ text: String) -> Bool {
        text.unicodeScalars.contains { isDecoration($0) }
    }
}
