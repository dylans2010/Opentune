import Foundation
import OpenTuneCore

enum SearchSourceID: String, Codable, Hashable, Sendable, CaseIterable {
    case library
    case downloads
    case localIndex
    case catalog
    case radio
    case lyrics
    case semantic
    case musicBrainz
}

struct SearchPersonalSignals: Codable, Hashable, Sendable {
    var isInLibrary = false
    var isLiked = false
    var isDownloaded = false
    var playCount = 0
    var lastPlayedAt: Date?
    var historySelections = 0
    var queryAffinity = 0.0
    var artistAffinity = 0.0
    var kindAffinity = 0.0
    /// Local behavioural affinity in [-1, 1] from the on-device intelligence kit.
    var externalAffinity = 0.0

    static let none = SearchPersonalSignals()
}

struct SearchCandidate: Codable, Hashable, Identifiable, Sendable {
    var entity: SearchEntity
    var sources: Set<SearchSourceID>
    var providerRank: Int?
    var providerMarkedTop: Bool
    var lyricSnippet: String?
    var lyricMatchQuality: Double?
    var semanticScore: Double?
    var signals: SearchPersonalSignals

    var id: String { entity.id }

    init(
        entity: SearchEntity,
        source: SearchSourceID,
        providerRank: Int? = nil,
        providerMarkedTop: Bool = false,
        lyricSnippet: String? = nil,
        lyricMatchQuality: Double? = nil,
        semanticScore: Double? = nil,
        signals: SearchPersonalSignals = .none
    ) {
        self.entity = entity
        self.sources = [source]
        self.providerRank = providerRank
        self.providerMarkedTop = providerMarkedTop
        self.lyricSnippet = lyricSnippet
        self.lyricMatchQuality = lyricMatchQuality
        self.semanticScore = semanticScore
        self.signals = signals
    }
}

struct SearchLibrarySnapshot: Sendable {
    var revision: Int
    var songs: [Song]
    var playlists: [LocalPlaylist]
    var savedCollections: [SavedCollection]
    var savedArtists: [SearchSavedArtist]
    var likedIDs: Set<String>
    var downloadedIDs: Set<String>
    var playCounts: [String: Int]
    var lastPlayed: [String: Date]
    var recentlyPlayed: [Song]

    static let empty = SearchLibrarySnapshot(
        revision: -1, songs: [], playlists: [], savedCollections: [], savedArtists: [],
        likedIDs: [], downloadedIDs: [], playCounts: [:], lastPlayed: [:], recentlyPlayed: []
    )
}
