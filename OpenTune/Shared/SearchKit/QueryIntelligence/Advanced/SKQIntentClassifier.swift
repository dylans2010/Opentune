import Foundation

/// What a query most likely asks for, derived from its leading verb and nouns.
enum SKQIntent: String, Hashable, Sendable, CaseIterable {
    case playSong
    case playArtist
    case playAlbum
    case playPlaylist
    case artistLookup
    case albumLookup
    case lyricLookup
    case discovery
    case browse
    case unknown
}

/// Classifies the request behind a free-text query ("play X by Y", "lyrics …").
struct SKQIntentClassifier: Sendable {
    private static let playVerbs: Set<String> = ["play", "listen", "start", "resume", "put", "queue"]
    private static let lyricWords: Set<String> = ["lyric", "lyrics", "words"]
    private static let artistWords: Set<String> = ["artist", "singer", "band", "rapper", "duo", "group"]
    private static let albumWords: Set<String> = ["album", "ep", "lp", "record"]
    private static let playlistWords: Set<String> = ["playlist", "mix", "station", "radio"]
    private static let discoveryWords: Set<String> = ["new", "similar", "like", "discover", "trending", "recommend"]

    /// Lowercased word tokens with punctuation removed.
    static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    func classify(_ raw: String) -> SKQIntent {
        let words = Self.words(in: raw)
        guard let first = words.first else { return .unknown }
        let set = Set(words)
        if !set.isDisjoint(with: Self.lyricWords) { return .lyricLookup }

        let isPlay = Self.playVerbs.contains(first)
        let mentionsAlbum = !set.isDisjoint(with: Self.albumWords)
        let mentionsPlaylist = !set.isDisjoint(with: Self.playlistWords)
        let mentionsArtist = !set.isDisjoint(with: Self.artistWords)
        let hasBy = set.contains("by")

        if isPlay {
            if mentionsAlbum { return .playAlbum }
            if mentionsPlaylist { return .playPlaylist }
            if mentionsArtist || (hasBy && words.count > 2) { return .playArtist }
            return .playSong
        }
        if mentionsAlbum { return .albumLookup }
        if mentionsArtist { return .artistLookup }
        if mentionsPlaylist { return .browse }
        if !set.isDisjoint(with: Self.discoveryWords) { return .discovery }
        return .unknown
    }
}
