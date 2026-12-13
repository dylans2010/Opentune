import Foundation

/// Detects look-alike spellings people type on a phone keyboard: 0 for o,
/// 1 for l, rn for m. Returns a canonical form used as an extra lookup key.
enum SKUConfusableDetector {
    private static let pairs: [(String, String)] = [
        ("rn", "m"),
        ("vv", "w"),
        ("cl", "d"),
        ("0", "o"),
        ("1", "l"),
        ("i", "l"),
        ("!", "i"),
        ("$", "s"),
        ("@", "a")
    ]

    static func canonical(_ text: String) -> String {
        var result = text.lowercased()
        for (from, to) in pairs {
            result = result.replacingOccurrences(of: from, with: to)
        }
        return result
    }

    /// Keys worth trying for a query: the original and its canonical form.
    static func lookupKeys(_ text: String) -> [String] {
        let original = text.lowercased()
        let canonicalForm = canonical(text)
        return canonicalForm == original ? [original] : [original, canonicalForm]
    }

    static func looksConfusable(_ lhs: String, _ rhs: String) -> Bool {
        lhs.lowercased() != rhs.lowercased() && canonical(lhs) == canonical(rhs)
    }

    /// True when the text contains any confusable character at all — a cheap
    /// gate before the key build.
    static func containsConfusable(_ text: String) -> Bool {
        text.lowercased().contains { "01i!$@".contains($0) }
    }
}
