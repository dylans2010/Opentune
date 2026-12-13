import Foundation

/// Detects a language request in a query ("spanish songs", "en español",
/// "k-pop") and returns a BCP-47-ish code for filtering.
struct SKQLanguageHintDetector: Sendable {
    private static let table: [(words: [String], code: String)] = [
        (["spanish", "espanol", "español", "latin", "latino"], "es"),
        (["french", "francais", "français", "chanson"], "fr"),
        (["german", "deutsch"], "de"),
        (["italian", "italiano"], "it"),
        (["portuguese", "portugues", "português", "brasileiro"], "pt"),
        (["japanese", "nihongo", "j-pop", "jpop", "anime"], "ja"),
        (["korean", "hangul", "k-pop", "kpop"], "ko"),
        (["chinese", "mandarin", "cantonese", "c-pop"], "zh"),
        (["hindi", "bollywood", "punjabi", "desi"], "hi"),
        (["arabic", "arabi"], "ar"),
        (["russian", "russkiy"], "ru"),
        (["turkish", "turkce", "türkçe"], "tr"),
        (["swedish", "svenska"], "sv"),
        (["nigerian", "afrobeats", "afropop", "amapiano"], "af")
    ]

    /// Language code named in the query, or nil.
    func languageCode(in text: String) -> String? {
        let lower = text.lowercased()
        let words = Set(lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        for entry in Self.table {
            for word in entry.words {
                if word.contains("-") || word.contains(" ") {
                    if lower.contains(word) { return entry.code }
                } else if words.contains(word) {
                    return entry.code
                }
            }
        }
        return nil
    }

    /// True when the query asks for a non-English language.
    func isNonEnglishRequest(_ text: String) -> Bool {
        guard let code = languageCode(in: text) else { return false }
        return code != "en"
    }

    /// Text with the language wording removed.
    func stripped(_ text: String) -> String {
        guard let code = languageCode(in: text) else { return text }
        var working = text
        for entry in Self.table where entry.code == code {
            for word in entry.words {
                working = working.replacingOccurrences(of: word, with: " ", options: .caseInsensitive)
            }
        }
        return working
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
    }
}
