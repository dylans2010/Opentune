import Foundation
import OpenTuneCore

struct SearchIndexFlags: OptionSet, Hashable, Sendable {
    let rawValue: Int64

    static let inLibrary = SearchIndexFlags(rawValue: 1)
    static let liked = SearchIndexFlags(rawValue: 2)
    static let downloaded = SearchIndexFlags(rawValue: 4)
    static let catalogCached = SearchIndexFlags(rawValue: 8)
    static let recent = SearchIndexFlags(rawValue: 16)
    static let libraryMask: SearchIndexFlags = [.inLibrary, .liked, .downloaded, .recent]

    static func scope(_ scope: SearchScopeHint) -> SearchIndexFlags {
        switch scope {
        case .everything: return []
        case .library: return .inLibrary
        case .downloads: return .downloaded
        case .liked: return .liked
        case .recentlyPlayed: return .recent
        }
    }

    var source: SearchSourceID {
        if contains(.downloaded) { return .downloads }
        if contains(.inLibrary) { return .library }
        return .localIndex
    }

    func signals(playCount: Int, lastPlayed: Date?) -> SearchPersonalSignals {
        SearchPersonalSignals(
            isInLibrary: contains(.inLibrary),
            isLiked: contains(.liked),
            isDownloaded: contains(.downloaded),
            playCount: playCount,
            lastPlayedAt: lastPlayed,
            historySelections: 0
        )
    }

    func candidate(for entity: SearchEntity, playCount: Int, lastPlayed: Date?) -> SearchCandidate {
        SearchCandidate(entity: entity, source: source, signals: signals(playCount: playCount, lastPlayed: lastPlayed))
    }
}

extension SearchEntityKind {
    var indexCode: Int64 {
        switch self {
        case .song: return 0
        case .artist: return 1
        case .album: return 2
        case .playlist: return 3
        case .radioStation: return 4
        case .musicMetadata: return 5
        }
    }

    static func indexMask(_ kinds: Set<SearchEntityKind>?) -> Int64 {
        guard let kinds else { return 63 }
        return kinds.reduce(into: Int64(0)) { $0 |= 1 << $1.indexCode }
    }
}

struct SearchStableHasher {
    private var value: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func combine(_ text: String?) {
        if let text {
            for byte in text.utf8 { mix(byte) }
        }
        mix(0xFF)
    }

    mutating func combine(_ number: Int64) {
        var remaining = UInt64(bitPattern: number)
        for _ in 0..<8 {
            mix(UInt8(truncatingIfNeeded: remaining))
            remaining >>= 8
        }
    }

    var digest: String { String(value, radix: 16) }

    private mutating func mix(_ byte: UInt8) {
        value ^= UInt64(byte)
        value &*= 0x1000_0000_01b3
    }
}

struct SearchIndexDraft: Sendable {
    var entity: SearchEntity
    var flags: SearchIndexFlags
    var sourceRank: Int
    var playCount: Int
    var lastPlayed: Date?
    var contentHash: String

    init(entity: SearchEntity, flags: SearchIndexFlags, sourceRank: Int = 0, playCount: Int = 0, lastPlayed: Date? = nil) {
        self.entity = entity
        self.flags = flags
        self.sourceRank = sourceRank
        self.playCount = playCount
        self.lastPlayed = lastPlayed
        self.contentHash = Self.hash(entity: entity, flags: flags, playCount: playCount, lastPlayed: lastPlayed)
    }

    var candidate: SearchCandidate {
        flags.candidate(for: entity, playCount: playCount, lastPlayed: lastPlayed)
    }

    private static func hash(entity: SearchEntity, flags: SearchIndexFlags, playCount: Int, lastPlayed: Date?) -> String {
        var hasher = SearchStableHasher()
        hasher.combine(entity.id)
        hasher.combine(entity.title)
        hasher.combine(entity.artistName)
        hasher.combine(entity.albumName)
        hasher.combine(entity.subtitle)
        hasher.combine(entity.artworkURL)
        hasher.combine(entity.genre)
        hasher.combine(entity.isExplicit ? 1 : 0)
        hasher.combine(entity.durationMs)
        hasher.combine(Int64(entity.releaseYear ?? 0))
        switch entity.payload {
        case let .song(song):
            hasher.combine(song.localFileName)
            hasher.combine(song.artistId)
            hasher.combine(song.albumId)
            hasher.combine(song.durationText)
            hasher.combine(song.isVideo ? 1 : 0)
        case let .localPlaylist(reference):
            hasher.combine(Int64(reference.songCount))
        case .browse, .radio, .musicBrainz:
            break
        }
        hasher.combine(flags.intersection(.libraryMask).rawValue)
        hasher.combine(Int64(playCount))
        hasher.combine(Int64((lastPlayed?.timeIntervalSince1970 ?? 0).rounded()))
        return hasher.digest
    }
}

struct SearchIndexArtistName: Hashable, Sendable {
    var name: String
    var display: String
}

struct SearchIndexRecord: Sendable {
    static let titleGramLimit = 18
    static let artistGramLimit = 10
    static let artistNameLimit = 6
    static let tokenLimit = 24

    var draft: SearchIndexDraft
    var normTitle: String
    var normArtist: String
    var normAlbum: String
    var normGenre: String
    var compactTitle: String
    var phoneticTokenKeys: Set<String>

    init(_ draft: SearchIndexDraft) {
        self.draft = draft
        let entity = draft.entity
        normTitle = SearchText.normalizedKey(entity.title)
        normArtist = entity.artistName.isEmpty ? "" : SearchText.normalizedKey(entity.artistName)
        normAlbum = entity.kind == .album ? "" : SearchText.normalizedKey(entity.albumName ?? "")
        normGenre = SearchText.normalizedKey(entity.genre ?? "")
        compactTitle = normTitle.filter { $0 != " " }
        phoneticTokenKeys = Set(Self.phoneticKeys(normTitle: normTitle, normArtist: normArtist))
    }

    var entity: SearchEntity { draft.entity }
    var kindCode: Int64 { draft.entity.kind.indexCode }
    var candidate: SearchCandidate { draft.candidate }

    var grams: [String] {
        Self.grams(normTitle: normTitle, normArtist: normArtist)
    }

    var artistNames: [SearchIndexArtistName] {
        Self.artistNames(kindCode: kindCode, title: entity.title, artist: entity.artistName)
    }

    var tokens: [String] {
        Self.tokens(normTitle: normTitle, normArtist: normArtist, normAlbum: normAlbum, normGenre: normGenre)
    }

    static func grams(normTitle: String, normArtist: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for gram in SearchEditDistance.trigrams(normTitle).prefix(titleGramLimit) where seen.insert(gram).inserted {
            result.append(gram)
        }
        guard !normArtist.isEmpty, normArtist != normTitle else { return result }
        for gram in SearchEditDistance.trigrams(normArtist).prefix(artistGramLimit) where seen.insert(gram).inserted {
            result.append(gram)
        }
        return result
    }

    static func phoneticKeys(normTitle: String, normArtist: String) -> [String] {
        (SearchText.tokens(ofNormalized: normTitle) + SearchText.tokens(ofNormalized: normArtist))
            .prefix(tokenLimit)
            .map(SearchPhoneticEncoder.tokenKey(for:))
            .filter { !$0.isEmpty }
    }

    static func tokens(normTitle: String, normArtist: String, normAlbum: String, normGenre: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for text in [normTitle, normArtist, normAlbum, normGenre] {
            for token in text.split(separator: " ") where result.count < tokenLimit {
                let value = String(token)
                if seen.insert(value).inserted { result.append(value) }
            }
        }
        return result
    }

    static func artistNames(kindCode: Int64, title: String, artist: String) -> [SearchIndexArtistName] {
        if kindCode == SearchEntityKind.artist.indexCode {
            let name = SearchText.normalizedKey(title)
            return name.isEmpty ? [] : [SearchIndexArtistName(name: name, display: SearchText.collapseWhitespace(title))]
        }
        guard kindCode == SearchEntityKind.song.indexCode || kindCode == SearchEntityKind.album.indexCode, !artist.isEmpty else {
            return []
        }
        let components = SearchText.artistComponents(artist)
        guard let whole = components.first else { return [] }
        var displays = [whole: SearchText.collapseWhitespace(artist)]
        if components.count > 1 {
            for piece in artistPieces(artist) {
                let key = SearchText.normalizedKey(piece)
                if !key.isEmpty, displays[key] == nil { displays[key] = SearchText.collapseWhitespace(piece) }
            }
        }
        return components.prefix(artistNameLimit).map { name in
            SearchIndexArtistName(name: name, display: displays[name] ?? name)
        }
    }

    private static let artistSeparators = [",", "&", " x ", " X ", " feat. ", " feat ", " ft. ", " ft ", " featuring ", " with ", ";", " / "]

    private static func artistPieces(_ text: String) -> [String] {
        var pieces = [text]
        for separator in artistSeparators {
            pieces = pieces.flatMap { $0.components(separatedBy: separator) }
        }
        return pieces
    }
}
