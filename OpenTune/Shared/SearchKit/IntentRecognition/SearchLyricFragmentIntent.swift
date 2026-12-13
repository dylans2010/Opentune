import Foundation

/// Intent to find a song by a remembered lyric fragment
/// ("song that goes 'never gonna give you up'").
struct SearchLyricFragmentIntent: Hashable, Sendable {
    /// How the fragment was signalled.
    enum Trigger: String, Hashable, Sendable {
        /// "song that goes …", "the one that goes like …"
        case goesLike
        /// "lyrics containing …", "lyrics with …"
        case contains
        /// "what song says …", "the one that says …"
        case says
        /// A bare quoted phrase with a lyrics-ish lead-in word.
        case quoted
    }

    /// The normalized lyric fragment to match.
    var fragment: String
    var trigger: Trigger
    /// True when the fragment was quoted verbatim in the query.
    var isQuoted: Bool
}

/// Detects "find the song that says/goes/contains <words>" phrasing and
/// isolates the lyric fragment from the request scaffolding.
struct SearchLyricFragmentDetector: Sendable {
    /// Token patterns whose tail is the lyric fragment.
    private static let triggers: [(tokens: [String], trigger: SearchLyricFragmentIntent.Trigger)] = [
        (["song", "that", "goes"], .goesLike),
        (["one", "that", "goes"], .goesLike),
        (["that", "goes"], .goesLike),
        (["goes", "like"], .goesLike),
        (["goes", "something", "like"], .goesLike),
        (["lyrics", "containing"], .contains),
        (["lyrics", "that", "say"], .contains),
        (["lyrics", "that", "go"], .contains),
        (["lyrics", "with"], .contains),
        (["with", "the", "lyrics"], .contains),
        (["song", "that", "says"], .says),
        (["what", "song", "says"], .says),
        (["one", "that", "says"], .says),
        (["that", "says"], .says),
        (["with", "the", "words"], .contains),
        (["that", "has", "the", "line"], .contains)
    ]
    /// Lead-in words that make a bare quoted phrase a lyric fragment.
    private static let quoteLeadWords: Set<String> = [
        "song", "songs", "lyrics", "lyric", "track", "one", "line", "goes", "says", "sing"
    ]

    init() {}

    func detect(in raw: String) -> SearchLyricFragmentIntent? {
        // Quoted fragments with a lyrics-ish lead-in take precedence.
        let quoted = quotedPhrases(in: raw)
        let tokens = SearchText.tokens(raw)
        if let phrase = quoted.first {
            let lead = tokens.first.flatMap { first in
                Self.quoteLeadWords.contains(first) ? first : nil
            }
            let hasLead = lead != nil
                || tokens.contains("goes") || tokens.contains("says") || tokens.contains("lyrics")
            if hasLead {
                return SearchLyricFragmentIntent(
                    fragment: SearchText.normalizedKey(phrase), trigger: .quoted, isQuoted: true
                )
            }
        }

        // Trigger phrases: the fragment is everything after the trigger.
        for entry in Self.triggers {
            guard entry.tokens.count < tokens.count else { continue }
            for start in 0...(tokens.count - entry.tokens.count)
            where Array(tokens[start..<(start + entry.tokens.count)]) == entry.tokens {
                let fragment = tokens[(start + entry.tokens.count)...].joined(separator: " ")
                guard !fragment.isEmpty else { continue }
                return SearchLyricFragmentIntent(
                    fragment: fragment, trigger: entry.trigger, isQuoted: false
                )
            }
        }
        return nil
    }

    /// All double-quoted spans in the raw string, inner text only.
    private func quotedPhrases(in raw: String) -> [String] {
        var phrases: [String] = []
        var current = ""
        var inside = false
        for character in raw {
            if character == "\"" || character == "\u{201C}" || character == "\u{201D}" {
                if inside, !current.isEmpty { phrases.append(current) }
                current = ""
                inside.toggle()
            } else if inside {
                current.append(character)
            }
        }
        return phrases
    }
}
