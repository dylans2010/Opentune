import Foundation
import OpenTuneCore

struct SearchVocabularyTerm: Hashable, Sendable {
    enum Family: Hashable, Sendable {
        case genre
        case mood
    }

    var label: String
    var family: Family
    var phrases: [[String]]
    var related: [String]

    var paddedPhrases: [String] { phrases.map { " " + $0.joined(separator: " ") + " " } }
    var paddedRelated: [String] { related.map { " " + $0 + " " } }
}

struct SearchVocabularyPhrase: Hashable, Sendable {
    var tokens: [String]
    var label: String
    var family: SearchVocabularyTerm.Family
}

enum SearchQueryVocabulary {
    static let hardTypeWords: [String: SearchEntityKind] = [
        "songs": .song, "tracks": .song, "albums": .album, "eps": .album, "ep": .album,
        "artists": .artist, "bands": .artist, "playlists": .playlist,
        "stations": .radioStation, "radio": .radioStation
    ]

    static let singularTypeWords: [String: SearchEntityKind] = [
        "song": .song, "track": .song, "album": .album, "artist": .artist, "band": .artist,
        "playlist": .playlist, "station": .radioStation
    ]

    static let invertedTypeWords: Set<String> = ["band"]
    static let lyricsWords: Set<String> = ["lyrics", "lyric"]
    static let lyricsLinkWords: Set<String> = ["to", "of", "for"]
    static let featureMarkers: Set<String> = ["feat", "ft", "featuring"]
    static let softFeatureMarker = "with"
    static let connector = "by"
    static let dashSeparators = [" - ", " \u{2013} ", " \u{2014} "]
    static let nameJoiners: Set<String> = ["and", "x"]

    static let musicNouns: Set<String> = [
        "music", "songs", "song", "tracks", "track", "tunes", "hits", "playlist", "playlists", "mix", "mixes",
        "beats", "vibes", "vibe", "anthems", "bangers", "jams", "classics", "stuff", "albums", "album",
        "artists", "bands"
    ]

    static let functionWords: Set<String> = [
        "a", "an", "the", "for", "from", "to", "of", "in", "on", "at", "with", "and", "or", "that", "this",
        "some", "any", "i", "me", "my", "you", "your", "we", "us", "our", "when", "while", "is", "are", "it",
        "its", "im", "good", "best", "top", "great", "new", "old", "more", "most", "very", "really",
        "something", "anything", "play", "find", "show", "give", "want", "need", "listen", "listening", "hear",
        "like", "about", "during", "get", "feel", "feeling", "make", "makes", "popular", "famous", "greatest",
        "his", "her", "their", "by", "as", "be", "so", "but", "not", "no", "all"
    ]

    static let pronouns: Set<String> = [
        "me", "my", "you", "your", "myself", "yourself", "us", "our", "him", "her", "his", "them", "their",
        "it", "its", "we", "i"
    ]

    static let determiners: Set<String> = [
        "the", "a", "an", "my", "your", "his", "her", "our", "their", "this", "that", "its"
    ]

    static let descriptiveOpeners: [[String]] = [
        ["music", "for"], ["music", "to"], ["music", "that"], ["music", "about"], ["music", "from"],
        ["songs", "for"], ["songs", "to"], ["songs", "that"], ["songs", "about"], ["songs", "from"],
        ["tracks", "for"], ["tracks", "to"], ["playlist", "for"], ["playlists", "for"],
        ["something", "to"], ["something", "for"], ["show", "me"], ["give", "me"],
        ["i", "want"], ["i", "need"], ["what", "to"], ["what", "should"]
    ]

    static let similarityMarkers: [[String]] = [
        ["in", "the", "style", "of"], ["similar", "to"], ["sounds", "like"], ["sound", "like"], ["like"]
    ]

    static let similarityLeadWords: Set<String> = [
        "songs", "song", "music", "artists", "bands", "albums", "tracks", "playlists", "something", "anything",
        "stuff", "more", "other", "play", "find", "show", "me", "some", "that"
    ]

    static let scopePhrases: [(tokens: [String], scope: SearchScopeHint)] = [
        (["i", "played", "recently"], .recentlyPlayed), (["i", "recently", "played"], .recentlyPlayed),
        (["recently", "played"], .recentlyPlayed), (["played", "recently"], .recentlyPlayed),
        (["songs", "i", "downloaded"], .downloads), (["in", "my", "downloads"], .downloads),
        (["i", "downloaded"], .downloads), (["my", "downloads"], .downloads),
        (["downloaded"], .downloads), (["downloads"], .downloads), (["offline"], .downloads),
        (["songs", "i", "liked"], .liked), (["in", "my", "favorites"], .liked), (["in", "my", "favourites"], .liked),
        (["i", "liked"], .liked), (["liked", "songs"], .liked), (["my", "favorites"], .liked),
        (["my", "favourites"], .liked), (["my", "likes"], .liked),
        (["liked"], .liked), (["favorites"], .liked), (["favourites"], .liked),
        (["in", "my", "library"], .library), (["from", "my", "library"], .library),
        (["in", "my", "collection"], .library), (["my", "library"], .library), (["my", "songs"], .library),
        (["my", "music"], .library), (["my", "collection"], .library)
    ].sorted { $0.tokens.count > $1.tokens.count }

    static let decadeWords: [String: Int] = [
        "twenties": 1920, "thirties": 1930, "forties": 1940, "fifties": 1950, "sixties": 1960,
        "seventies": 1970, "eighties": 1980, "nineties": 1990, "noughties": 2000, "aughts": 2000
    ]

    static let periodMarkers: Set<String> = ["from", "in", "since", "before", "after", "released", "year", "during"]
    static let decadeMarkers: Set<String> = ["from", "in", "during", "of"]
    static let decadeModifiers: Set<String> = ["early", "mid", "late"]
    static let rangeJoiners: Set<String> = ["to", "through", "until"]
    static let earliestYear = 1900

    private static let additionalGenres: [(name: String, phrases: [String])] = [
        ("Hip-Hop", ["hip hop", "hiphop", "rap"]),
        ("R&B", ["r&b", "rnb", "rhythm and blues"]),
        ("Lo-fi", ["lo-fi", "lofi", "chillhop"]),
        ("Metal", ["heavy metal", "death metal", "black metal", "metalcore"]),
        ("Punk", ["punk rock", "pop punk"]),
        ("Gospel", ["worship"]),
        ("Electronic", ["electro"]),
        ("Soundtrack", ["ost", "movie soundtrack"]),
        ("Classical", ["orchestral", "symphony"]),
        ("Grunge", ["grunge"]),
        ("Emo", ["emo"]),
        ("Hardcore", ["hardcore"]),
        ("Dubstep", ["dubstep"]),
        ("Trance", ["trance"]),
        ("Drill", ["drill"]),
        ("Phonk", ["phonk"]),
        ("Bluegrass", ["bluegrass"]),
        ("Ska", ["ska"]),
        ("New Wave", ["new wave"]),
        ("Shoegaze", ["shoegaze"]),
        ("Post-Punk", ["post punk", "postpunk"]),
        ("Dancehall", ["dancehall"]),
        ("Amapiano", ["amapiano"]),
        ("Bollywood", ["bollywood"]),
        ("Grime", ["grime"]),
        ("Neo Soul", ["neo soul", "neosoul"]),
        ("Trip Hop", ["trip hop", "triphop"]),
        ("Dream Pop", ["dream pop", "dreampop"]),
        ("Synthpop", ["synth pop", "synthpop"]),
        ("City Pop", ["city pop"]),
        ("Vaporwave", ["vaporwave"]),
        ("Hyperpop", ["hyperpop"]),
        ("Hard Rock", ["hard rock"]),
        ("Classic Rock", ["classic rock"]),
        ("Cumbia", ["cumbia"]),
        ("Merengue", ["merengue"]),
        ("Flamenco", ["flamenco"]),
        ("Swing", ["swing"]),
        ("Motown", ["motown"]),
        ("Americana", ["americana"]),
        ("Downtempo", ["downtempo"]),
        ("New Age", ["new age"]),
        ("Piano", ["piano"]),
        ("Big Band", ["big band"])
    ]

    private static let moodDefinitions: [(label: String, phrases: [String], related: [String])] = [
        ("sad", ["sad", "sadness", "melancholy", "melancholic", "heartbreak", "heartbroken", "breakup", "crying", "depressing"], []),
        ("happy", ["happy", "feel good", "feelgood", "cheerful", "joyful", "uplifting"], []),
        ("chill", ["chill", "chilled", "chillout", "chill out", "mellow", "laid back", "easygoing", "lounge"], ["lo fi", "lofi", "downtempo", "chillhop"]),
        ("relaxing", ["relaxing", "relax", "relaxed", "calm", "calming", "peaceful", "soothing", "unwind", "wind down", "meditation", "meditative"], ["ambient", "new age", "easy listening"]),
        ("energetic", ["energetic", "high energy", "upbeat", "hype", "pump up", "pumped", "lively"], []),
        ("workout", ["workout", "work out", "gym", "running", "cardio", "exercise", "training"], []),
        ("focus", ["focus", "focused", "study", "studying", "concentration", "concentrate", "deep work", "coding", "reading", "homework"], []),
        ("sleep", ["sleep", "sleeping", "sleepy", "bedtime", "lullaby", "lullabies"], []),
        ("party", ["party", "partying", "club", "clubbing", "pregame"], []),
        ("driving", ["driving", "road trip", "roadtrip", "car ride", "commute"], []),
        ("late night", ["late night", "latenight", "midnight", "after hours", "night time", "nighttime"], []),
        ("romantic", ["romantic", "romance", "love songs", "love song", "date night"], []),
        ("angry", ["angry", "rage", "aggressive"], []),
        ("nostalgic", ["nostalgic", "nostalgia", "throwback", "throwbacks", "oldies"], []),
        ("dark", ["dark", "moody", "brooding"], [])
    ]

    static let genres: [SearchVocabularyTerm] = {
        var order: [String] = []
        var phrasesByLabel: [String: [[String]]] = [:]
        for entry in DJIntentParser.genres + additionalGenres {
            let label = entry.name.lowercased()
            if phrasesByLabel[label] == nil { order.append(label) }
            var phrases = phrasesByLabel[label] ?? []
            for phrase in [entry.name] + entry.phrases {
                let tokens = SearchText.tokens(phrase)
                if !tokens.isEmpty, !phrases.contains(tokens) { phrases.append(tokens) }
            }
            phrasesByLabel[label] = phrases
        }
        return order.map { SearchVocabularyTerm(label: $0, family: .genre, phrases: phrasesByLabel[$0] ?? [], related: []) }
    }()

    static let moods: [SearchVocabularyTerm] = moodDefinitions.map { definition in
        var phrases: [[String]] = []
        for phrase in [definition.label] + definition.phrases {
            let tokens = SearchText.tokens(phrase)
            if !tokens.isEmpty, !phrases.contains(tokens) { phrases.append(tokens) }
        }
        return SearchVocabularyTerm(
            label: definition.label, family: .mood, phrases: phrases,
            related: definition.related.map(SearchText.normalizedKey)
        )
    }

    private static let genresByLabel: [String: SearchVocabularyTerm] = Dictionary(
        genres.map { ($0.label, $0) }, uniquingKeysWith: { first, _ in first }
    )

    private static let moodsByLabel: [String: SearchVocabularyTerm] = Dictionary(
        moods.map { ($0.label, $0) }, uniquingKeysWith: { first, _ in first }
    )

    static let phrasesByFirstToken: [String: [SearchVocabularyPhrase]] = {
        var result: [String: [SearchVocabularyPhrase]] = [:]
        for term in moods + genres {
            for tokens in term.phrases {
                guard let first = tokens.first else { continue }
                let phrase = SearchVocabularyPhrase(tokens: tokens, label: term.label, family: term.family)
                if result[first]?.contains(where: { $0.tokens == tokens }) == true { continue }
                result[first, default: []].append(phrase)
            }
        }
        return result.mapValues { $0.sorted { $0.tokens.count > $1.tokens.count } }
    }()

    static func genre(_ label: String) -> SearchVocabularyTerm? { genresByLabel[label] }
    static func mood(_ label: String) -> SearchVocabularyTerm? { moodsByLabel[label] }

    static func decadeStart(for token: String) -> Int? {
        if let word = decadeWords[token] { return word }
        guard token.count == 3 || token.count == 5, token.hasSuffix("s"), let number = Int(token.dropLast()) else { return nil }
        guard number % 10 == 0 else { return nil }
        if token.count == 5 { return (earliestYear...2090).contains(number) ? number : nil }
        return number >= 30 ? 1900 + number : 2000 + number
    }

    static func year(for token: String, latest: Int) -> Int? {
        guard token.count == 4, let value = Int(token), (earliestYear...latest).contains(value) else { return nil }
        return value
    }

    static func periodLabel(for range: ClosedRange<Int>) -> String {
        if range.lowerBound == range.upperBound { return String(range.lowerBound) }
        if range.lowerBound % 10 == 0, range.upperBound == range.lowerBound + 9 { return "\(range.lowerBound)s" }
        return "\(range.lowerBound)-\(range.upperBound)"
    }
}
