import Foundation

/// Version/edition intent detected in a query (remix, live, sped up,
/// deluxe, radio edit …), kept distinct from `SearchVersionParser`, which
/// signatures indexed titles rather than query text.
struct SearchEditionIntent: Hashable, Sendable {
    /// Canonical edition tags requested by the query.
    var tags: Set<String>
    /// Query text with the edition keywords removed.
    var cleanedText: String
    /// "original version" / "studio version" explicitly asked for the
    /// unmodified recording.
    var wantsOriginal: Bool
}

/// Recognizes version/edition keywords inside a free-text query.
enum SearchEditionIntentDetector {
    /// Multi-token phrases first so "sped up" wins over "up".
    private static let tagPhrases: [(tokens: [String], tag: String)] = [
        (["sped", "up"], "spedup"), (["speed", "up"], "spedup"),
        (["slowed", "and", "reverb"], "slowed"), (["slowed", "reverb"], "slowed"),
        (["radio", "edit"], "radioedit"), (["radio", "version"], "radioedit"),
        (["extended", "mix"], "extended"), (["extended", "version"], "extended"),
        (["club", "mix"], "clubmix"), (["bass", "boosted"], "bassboosted"),
        (["8", "d"], "8d"), (["a", "cappella"], "acapella"),
        (["deluxe", "edition"], "deluxe"), (["deluxe", "version"], "deluxe"),
        (["single", "version"], "single"), (["album", "version"], "original"),
        (["original", "version"], "original"), (["original", "mix"], "original"),
        (["studio", "version"], "original"), (["re", "recorded"], "rerecorded"),
        (["taylors", "version"], "rerecorded"),
        (["acoustic", "version"], "acoustic"), (["live", "version"], "live"),
        (["piano", "version"], "piano"), (["orchestral", "version"], "orchestral"),
        (["karaoke", "version"], "karaoke"), (["instrumental", "version"], "instrumental"),
        (["cover", "version"], "cover"), (["demo", "version"], "demo"),
        (["clean", "version"], "clean"), (["explicit", "version"], "explicit")
    ]
    private static let tagWords: [String: String] = [
        "remix": "remix", "rmx": "remix", "remixed": "remix",
        "live": "live", "acoustic": "acoustic", "unplugged": "acoustic",
        "stripped": "acoustic", "remaster": "remaster", "remastered": "remaster",
        "instrumental": "instrumental", "karaoke": "karaoke", "demo": "demo",
        "clean": "clean", "explicit": "explicit", "slowed": "slowed",
        "nightcore": "nightcore", "daycore": "daycore", "edit": "edit",
        "extended": "extended", "deluxe": "deluxe", "anniversary": "anniversary",
        "cover": "cover", "orchestral": "orchestral", "acapella": "acapella",
        "mono": "mono", "stereo": "stereo", "rerecorded": "rerecorded",
        "reverb": "reverb", "chipmunk": "spedup", "vaporwave": "slowed"
    ]
    private static let originalWords: Set<String> = ["original", "studio"]

    /// Returns the detected edition intent, or nil when no edition keyword is
    /// present. Never consumes the last remaining content token.
    static func detect(in raw: String) -> SearchEditionIntent? {
        let tokens = SearchText.tokens(raw)
        guard !tokens.isEmpty else { return nil }
        var removed = [Bool](repeating: false, count: tokens.count)
        var tags = Set<String>()

        for entry in tagPhrases {
            guard entry.tokens.count <= tokens.count else { continue }
            for start in 0...(tokens.count - entry.tokens.count)
            where !removed[start] && Array(tokens[start..<(start + entry.tokens.count)]) == entry.tokens {
                // Do not remove a trailing "version"/"mix" twice.
                for offset in entry.tokens.indices where !removed[start + offset] {
                    removed[start + offset] = true
                }
                tags.insert(entry.tag)
            }
        }
        for (index, token) in tokens.enumerated() where !removed[index] {
            guard let tag = tagWords[token] else { continue }
            removed[index] = true
            tags.insert(tag)
        }
        guard !tags.isEmpty else { return nil }

        let wantsOriginal = tags.contains("original")
            || zip(tokens, removed).contains { originalWords.contains($0.0) && $0.1 }
            || tokens.contains("original")
        tags.remove("original")

        var kept = tokens.indices.filter { !removed[$0] }.map { tokens[$0] }
        if kept.isEmpty { kept = tokens } // never consume the entire query
        return SearchEditionIntent(
            tags: tags,
            cleanedText: kept.joined(separator: " "),
            wantsOriginal: wantsOriginal
        )
    }
}
