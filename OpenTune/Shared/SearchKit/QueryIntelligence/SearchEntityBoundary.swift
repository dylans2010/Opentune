import Foundation

/// A candidate split of a query into an artist side and a title side.
struct SearchEntityBoundary: Hashable, Sendable {
    /// How the boundary was found.
    enum Connector: String, Hashable, Sendable {
        /// "title by artist" — the shared vocabulary connector word.
        case byWord
        /// "artist - title" / "title - artist" dash separators.
        case dash
        /// A known-artist token run at the query's edge.
        case knownArtist
        /// Positional guess, low confidence.
        case guessed
    }

    var artistText: String
    var titleText: String
    /// Token index where the right-hand side begins.
    var splitIndex: Int
    var connector: Connector
    /// 0...1 trust score.
    var confidence: Double
}

/// Detects "artist - title" / "title by artist" boundaries using connector
/// words, dash separators and an optional set of known artist names.
struct SearchEntityBoundaryDetector: Sendable {
    /// Normalized keys of artists the caller already knows.
    var knownArtistKeys: Set<String>

    init(knownArtistKeys: Set<String> = []) {
        self.knownArtistKeys = knownArtistKeys
    }

    init<S: Sequence>(knownArtists: S) where S.Element == String {
        self.init(knownArtistKeys: Set(knownArtists.map(SearchText.normalizedKey)))
    }

    func detect(in raw: String) -> SearchEntityBoundary? {
        let tokens = SearchText.tokens(raw)
        guard tokens.count >= 3 else { return nil }

        // "X - Y": decide sides via known artists, else prefer left as artist
        // for short queries ("artist - title" is the common catalogue order).
        for separator in SearchQueryVocabulary.dashSeparators {
            guard let range = raw.range(of: separator) else { continue }
            let leading = SearchText.tokens(String(raw[..<range.lowerBound]))
            let trailing = SearchText.tokens(String(raw[range.upperBound...]))
            guard !leading.isEmpty, !trailing.isEmpty,
                  leading + trailing == tokens else { continue }
            let leftKey = leading.joined(separator: " ")
            let rightKey = trailing.joined(separator: " ")
            let leftIsArtist = knownArtistKeys.contains(leftKey)
            let rightIsArtist = knownArtistKeys.contains(rightKey)
            if rightIsArtist, !leftIsArtist {
                return SearchEntityBoundary(
                    artistText: rightKey, titleText: leftKey,
                    splitIndex: leading.count, connector: .dash, confidence: 0.85
                )
            }
            return SearchEntityBoundary(
                artistText: leftKey, titleText: rightKey,
                splitIndex: leading.count, connector: .dash,
                confidence: leftIsArtist ? 0.85 : 0.55
            )
        }

        // "title by artist" — the last "by" marks the artist side.
        if let byIndex = tokens.lastIndex(of: SearchQueryVocabulary.connector),
           byIndex > 0, byIndex < tokens.count - 1 {
            let title = tokens[..<byIndex].joined(separator: " ")
            let artist = tokens[(byIndex + 1)...].joined(separator: " ")
            let known = knownArtistKeys.contains(artist)
            return SearchEntityBoundary(
                artistText: artist, titleText: title,
                splitIndex: byIndex + 1, connector: .byWord,
                confidence: known ? 0.9 : 0.7
            )
        }

        // No separator: look for a known artist at either edge.
        for length in stride(from: min(4, tokens.count - 1), through: 1, by: -1) {
            let prefix = tokens[..<length].joined(separator: " ")
            if knownArtistKeys.contains(prefix) {
                return SearchEntityBoundary(
                    artistText: prefix, titleText: tokens[length...].joined(separator: " "),
                    splitIndex: length, connector: .knownArtist, confidence: 0.75
                )
            }
            let suffix = tokens[(tokens.count - length)...].joined(separator: " ")
            if knownArtistKeys.contains(suffix) {
                return SearchEntityBoundary(
                    artistText: suffix, titleText: tokens[..<(tokens.count - length)].joined(separator: " "),
                    splitIndex: tokens.count - length, connector: .knownArtist, confidence: 0.7
                )
            }
        }

        return nil
    }
}
