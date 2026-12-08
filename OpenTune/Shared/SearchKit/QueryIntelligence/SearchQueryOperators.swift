import Foundation

struct SearchQueryFilters: Hashable, Sendable {
    var artist: String?
    var album: String?
    var genre: String?
    var yearRange: ClosedRange<Int>?
    var kind: SearchEntityKind?
    var requiresLiked = false
    var requiresDownloaded = false
    var requiresLibrary = false
    var explicit: Bool?
    var excludedTerms: [String] = []

    var isEmpty: Bool { self == SearchQueryFilters() }

    var needsLocalScope: Bool { requiresLiked || requiresDownloaded || requiresLibrary }

    var summary: [String] {
        var parts: [String] = []
        if let artist { parts.append("artist: \(artist)") }
        if let album { parts.append("album: \(album)") }
        if let genre { parts.append("genre: \(genre)") }
        if let yearRange {
            parts.append(yearRange.lowerBound == yearRange.upperBound
                ? "year: \(yearRange.lowerBound)" : "year: \(yearRange.lowerBound)–\(yearRange.upperBound)")
        }
        if let kind { parts.append("type: \(kind.rawValue)") }
        if requiresLiked { parts.append("is: liked") }
        if requiresDownloaded { parts.append("is: downloaded") }
        if requiresLibrary { parts.append("is: library") }
        if let explicit { parts.append(explicit ? "is: explicit" : "is: clean") }
        for term in excludedTerms { parts.append("−\(term)") }
        return parts
    }

    func matches(_ result: SearchRankedResult) -> Bool {
        let entity = result.entity
        if let kind, entity.kind != kind { return false }
        if let artist {
            let name = SearchText.normalizedKey(entity.kind == .artist ? entity.title : entity.artistName)
            guard name.contains(artist) else { return false }
        }
        if let album {
            let name = SearchText.normalizedKey(entity.kind == .album ? entity.title : entity.albumName ?? "")
            guard !name.isEmpty, name.contains(album) else { return false }
        }
        if let genre {
            guard let value = entity.genre, SearchText.normalizedKey(value).contains(genre) else { return false }
        }
        if let yearRange {
            guard let year = entity.releaseYear, yearRange.contains(year) else { return false }
        }
        let signals = result.candidate.signals
        if requiresLiked, !signals.isLiked { return false }
        if requiresDownloaded, !signals.isDownloaded { return false }
        if requiresLibrary, !signals.isInLibrary { return false }
        if let explicit, entity.kind == .song || entity.kind == .album, entity.isExplicit != explicit { return false }
        if !excludedTerms.isEmpty {
            let text = SearchText.normalizedKey(entity.title + " " + entity.artistName)
            let tokens = Set(SearchText.tokens(ofNormalized: text))
            for term in excludedTerms where tokens.contains(term) || (term.contains(" ") && text.contains(term)) { return false }
        }
        return true
    }
}

struct SearchParsedOperators: Hashable, Sendable {
    var text: String
    var filters: SearchQueryFilters
}

enum SearchQueryOperators {
    private static let kinds: [String: SearchEntityKind] = [
        "song": .song, "songs": .song, "track": .song, "artist": .artist, "artists": .artist, "album": .album,
        "albums": .album, "playlist": .playlist, "playlists": .playlist, "radio": .radioStation, "station": .radioStation
    ]

    static func parse(_ raw: String) -> SearchParsedOperators {
        var filters = SearchQueryFilters()
        var kept: [String] = []
        for piece in split(raw) {
            if piece.hasPrefix("-"), piece.count > 2, !piece.dropFirst().hasPrefix("-") {
                let term = SearchText.normalizedKey(String(piece.dropFirst()))
                if !term.isEmpty, kept.count + 1 > 0 {
                    filters.excludedTerms.append(term)
                    continue
                }
            }
            guard let colon = piece.firstIndex(of: ":"), colon != piece.startIndex else {
                kept.append(piece)
                continue
            }
            let key = piece[..<colon].lowercased()
            let value = String(piece[piece.index(after: colon)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"“” "))
            let normalized = SearchText.normalizedKey(value)
            guard !normalized.isEmpty else {
                kept.append(piece)
                continue
            }
            switch key {
            case "artist", "by": filters.artist = normalized
            case "album": filters.album = normalized
            case "genre": filters.genre = normalized
            case "year", "from":
                if let range = years(value) { filters.yearRange = range } else { kept.append(piece) }
            case "type", "kind":
                if let kind = kinds[normalized] { filters.kind = kind } else { kept.append(piece) }
            case "is", "in":
                switch normalized {
                case "liked", "favorite", "favourite", "favorites", "favourites": filters.requiresLiked = true
                case "downloaded", "offline", "downloads": filters.requiresDownloaded = true
                case "library", "saved": filters.requiresLibrary = true
                case "explicit": filters.explicit = true
                case "clean": filters.explicit = false
                default: kept.append(piece)
                }
            default:
                kept.append(piece)
            }
        }
        if kept.isEmpty, filters.excludedTerms.count == split(raw).count {
            return SearchParsedOperators(text: raw, filters: SearchQueryFilters())
        }
        var text = kept.joined(separator: " ")
        for extra in [filters.artist, filters.album] {
            if let extra, !SearchText.normalizedKey(text).contains(extra) { text += (text.isEmpty ? "" : " ") + extra }
        }
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            if let genre = filters.genre {
                text = genre
            } else if filters.requiresDownloaded {
                text = "downloaded songs"
            } else if filters.requiresLiked {
                text = "liked songs"
            } else if filters.requiresLibrary {
                text = "songs in my library"
            } else if let range = filters.yearRange {
                text = String(range.lowerBound)
            }
        }
        return SearchParsedOperators(text: text, filters: filters)
    }

    private static func years(_ value: String) -> ClosedRange<Int>? {
        let numbers = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.filter { (1900...2100).contains($0) }
        guard let first = numbers.first else {
            let digits = value.filter(\.isNumber)
            if value.lowercased().hasSuffix("s"), digits.count == 2, let decade = Int(digits) {
                let start = (decade < 30 ? 2000 : 1900) + decade
                return start...(start + 9)
            }
            return nil
        }
        if value.lowercased().hasSuffix("s"), numbers.count == 1, first % 10 == 0 { return first...(first + 9) }
        let last = numbers.count > 1 ? numbers[1] : first
        return min(first, last)...max(first, last)
    }

    private static func split(_ raw: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var quoted = false
        var afterColon = false
        for character in raw {
            if character == "\"" || character == "“" || character == "”" {
                quoted.toggle()
                current.append("\"")
                continue
            }
            if character.isWhitespace, !(quoted && afterColon) {
                if quoted {
                    current.append(character)
                } else if !current.isEmpty {
                    pieces.append(current)
                    current = ""
                    afterColon = false
                }
                continue
            }
            if character == ":", !quoted { afterColon = true }
            current.append(character)
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}
