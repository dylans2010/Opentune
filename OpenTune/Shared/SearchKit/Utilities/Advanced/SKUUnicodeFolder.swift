import Foundation

/// Folds accents and width variants so "Beyoncé" matches "Beyonce" and a
/// full-width Latin letter matches its ASCII form.
enum SKUUnicodeFolder {
    static func fold(_ text: String) -> String {
        let decomposed = text.decomposedStringWithCompatibilityMapping
        let stripped = decomposed.unicodeScalars.filter { !$0.properties.isDiacritic }
        return String(String.UnicodeScalarView(stripped))
    }

    /// Fold plus lowercase — the form used for index keys.
    static func key(_ text: String) -> String {
        fold(text).lowercased()
    }

    /// True when the folded forms are equal.
    static func equivalent(_ lhs: String, _ rhs: String) -> Bool {
        key(lhs) == key(rhs)
    }

    /// Folded tokens with empty entries removed.
    static func tokens(_ text: String) -> [String] {
        key(text)
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}
