import Foundation

/// Folds accented letters to their base form ("Beyoncé" → "Beyonce") so a
/// keyboard without the accent still finds the name, and reports whether the
/// query carried marks at all.
struct SKQDiacriticFolder: Sendable {
    /// Lowercased, diacritic-free form used for matching.
    func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil)
    }

    /// Case- and mark-preserving ASCII fold for display variants.
    func foldPreservingCase(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The original query with letters that differ from their fold removed.
    /// Used for the "plain" sibling of a diacritic query.
    func variants(of text: String) -> [String] {
        let folded = fold(text)
        let direct = foldPreservingCase(text)
        var result = [text]
        if direct != text { result.append(direct) }
        if folded != direct.lowercased() { result.append(folded) }
        var seen = Set<String>()
        return result.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// True when the raw query contains at least one combining mark.
    func hasDiacritics(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let properties = scalar.properties
            return properties.isDiacritic || scalar.value == 0x0301 || scalar.value == 0x0308
        }
    }
}
