import Foundation

/// A hint about which result kind a query wants.
struct SKQKindHint: Hashable, Sendable {
    var wantsArtist = false
    var wantsAlbum = false
    var wantsTrack = false
    var wantsPlaylist = false
    /// 0...1 confidence that the hint is meaningful.
    var confidence = 0.0

    var preferredCount: Int {
        [wantsArtist, wantsAlbum, wantsTrack, wantsPlaylist].filter { $0 }.count
    }
}

/// Reads kind words ("single", "album", "mixtape") and decides the preferred
/// result kind, or none when the query is plain text.
struct SKQKindDisambiguator: Sendable {
    private static let artistWords: Set<String> = ["artist", "singer", "band", "rapper", "duo", "producer"]
    private static let albumWords: Set<String> = ["album", "lp", "ep", "record", "mixtape"]
    private static let trackWords: Set<String> = ["song", "track", "single", "tune", "hit"]
    private static let playlistWords: Set<String> = ["playlist", "mix", "station", "radio"]

    func hint(for text: String) -> SKQKindHint {
        let words = Set(text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init))
        var hint = SKQKindHint()
        if !words.isDisjoint(with: Self.artistWords) { hint.wantsArtist = true }
        if !words.isDisjoint(with: Self.albumWords) { hint.wantsAlbum = true }
        if !words.isDisjoint(with: Self.trackWords) { hint.wantsTrack = true }
        if !words.isDisjoint(with: Self.playlistWords) { hint.wantsPlaylist = true }
        switch hint.preferredCount {
        case 0: hint.confidence = 0
        case 1: hint.confidence = 0.8
        default: hint.confidence = 0.45
        }
        return hint
    }

    /// A multiplier for a candidate kind's score; 1 when no hint is present.
    func multiplier(forKind kind: String, hint: SKQKindHint) -> Double {
        guard hint.confidence > 0 else { return 1 }
        let wanted: Bool
        switch kind.lowercased() {
        case "artist", "channel": wanted = hint.wantsArtist
        case "album", "ep": wanted = hint.wantsAlbum
        case "song", "track", "video": wanted = hint.wantsTrack
        case "playlist": wanted = hint.wantsPlaylist
        default: return 1
        }
        return wanted ? 1 + hint.confidence : 1 - hint.confidence * 0.5
    }
}
