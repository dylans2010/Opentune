import Foundation

/// A comparative or superlative intent ("most popular", "best of X",
/// "top tracks by X") detected in a query.
struct SearchSuperlativeIntent: Hashable, Sendable {
    enum Ranking: String, Hashable, Sendable {
        /// most popular, top, biggest hits
        case popularity
        /// best rated, greatest albums, finest
        case quality
        /// underrated, deep cuts, least known, hidden gems
        case obscurity
        /// "essential", "must hear" canon requests
        case canonical
    }

    /// What axis the superlative ranks on.
    var ranking: Ranking
    /// The entity kind the ranking applies to, if stated.
    var entityKind: SearchEntityKind?
    /// Remaining content once markers and type words are removed
    /// (e.g. the artist in "top tracks by kendrick").
    var subject: String
    /// True when the ranking is scoped to a subject ("top songs by X")
    /// rather than global ("top songs").
    var isScopedToSubject: Bool

    /// How strongly the intent should steer result ordering.
    var confidence: Double { isScopedToSubject ? 0.9 : 0.7 }
}

/// Detects superlative phrasing and separates the ranking markers from the
/// entity they rank.
struct SearchSuperlativeIntentDetector: Sendable {
    /// Single tokens that signal a popularity/quality ranking.
    private static let markers: [String: SearchSuperlativeIntent.Ranking] = [
        "most": .popularity, "top": .popularity, "best": .quality,
        "greatest": .quality, "biggest": .popularity, "finest": .quality,
        "hottest": .popularity, "famous": .popularity, "iconic": .canonical,
        "essential": .canonical, "legendary": .canonical,
        "underrated": .obscurity, "unpopular": .obscurity, "obscure": .obscurity
    ]
    private static let markerPhrases: [([String], SearchSuperlativeIntent.Ranking)] = [
        (["deep", "cuts"], .obscurity),
        (["hidden", "gems"], .obscurity),
        (["least", "known"], .obscurity),
        (["fan", "favorites"], .popularity),
        (["greatest", "hits"], .popularity),
        (["all", "time"], .popularity),
        (["must", "hear"], .canonical),
        (["must", "listen"], .canonical)
    ]
    private static let fillerAfterMarker: Set<String> = [
        "songs", "tracks", "albums", "artists", "bands", "music", "hits",
        "song", "track", "album", "artist", "band", "of", "the", "all"
    ]

    init() {}

    func detect(in raw: String) -> SearchSuperlativeIntent? {
        let tokens = SearchText.tokens(raw)
        guard !tokens.isEmpty else { return nil }
        var removed = [Bool](repeating: false, count: tokens.count)
        var rankings: [SearchSuperlativeIntent.Ranking] = []

        // Multi-token markers first (longest match wins implicitly by order).
        for (phrase, ranking) in Self.markerPhrases {
            guard phrase.count <= tokens.count else { continue }
            for start in 0...(tokens.count - phrase.count)
            where !removed[start] && Array(tokens[start..<(start + phrase.count)]) == phrase {
                for offset in phrase.indices { removed[start + offset] = true }
                rankings.append(ranking)
            }
        }
        // Single-token markers.
        for (index, token) in tokens.enumerated() where !removed[index] {
            guard let ranking = Self.markers[token] else { continue }
            // "of" and "the" are only fillers when adjacent to a real marker.
            removed[index] = true
            rankings.append(ranking)
        }
        guard !rankings.isEmpty else { return nil }

        // Absorb filler words adjacent to a marker ("top songs", "best of").
        for index in tokens.indices where !removed[index] && Self.fillerAfterMarker.contains(tokens[index]) {
            let adjacentToRemoved = (index > 0 && removed[index - 1])
                || (index + 1 < tokens.count && removed[index + 1])
            if adjacentToRemoved { removed[index] = true }
        }

        let entityKind = tokens.indices
            .filter { removed[$0] }
            .compactMap { SearchQueryVocabulary.hardTypeWords[tokens[$0]] ?? SearchQueryVocabulary.singularTypeWords[tokens[$0]] }
            .first

        // "top tracks by kendrick" → subject = "kendrick".
        var subject = tokens.indices.filter { !removed[$0] }.map { tokens[$0] }
        var isScoped = false
        if let byIndex = subject.firstIndex(of: SearchQueryVocabulary.connector), byIndex + 1 < subject.count {
            subject = Array(subject[(byIndex + 1)...])
            isScoped = true
        } else if !subject.isEmpty {
            isScoped = subject.count <= 4
        }

        let ranking: SearchSuperlativeIntent.Ranking = rankings.contains(.obscurity) ? .obscurity
            : (rankings.contains(.quality) ? .quality
            : (rankings.contains(.canonical) ? .canonical : .popularity))

        return SearchSuperlativeIntent(
            ranking: ranking,
            entityKind: entityKind,
            subject: subject.joined(separator: " "),
            isScopedToSubject: isScoped
        )
    }
}
