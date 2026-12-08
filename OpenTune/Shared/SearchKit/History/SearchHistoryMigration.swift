import Foundation
import OpenTuneCore

enum SearchHistoryMigration {
    static let legacyKey = "opentune.search.recentItems.v1"

    private struct LegacyItem: Decodable {
        enum Kind: String, Decodable {
            case song
            case artist
            case album
            case playlist
        }

        var kind: Kind
        var id: String
        var title: String
        var subtitle: String
        var artworkURL: String?
        var videoId: String?
        var browseId: String?
        var durationText: String?
        var artistId: String?
        var albumId: String?
        var albumName: String?
        var isVideo: Bool?
        var isExplicit: Bool?

        var entity: SearchEntity? {
            switch kind {
            case .song:
                guard let videoId, !videoId.isEmpty else { return nil }
                return SearchEntity(song: Song(
                    videoId: videoId,
                    title: title,
                    artist: subtitle,
                    thumbnailUrl: artworkURL,
                    durationText: durationText,
                    artistId: artistId,
                    albumId: albumId,
                    albumName: albumName,
                    isVideo: isVideo ?? false,
                    isExplicit: isExplicit
                ))
            case .artist, .album, .playlist:
                guard let browseId, !browseId.isEmpty else { return nil }
                let type: BrowseType
                switch kind {
                case .artist: type = .artist
                case .album: type = .album
                default: type = .playlist
                }
                return SearchEntity(browse: BrowseItem(
                    browseId: browseId,
                    title: title,
                    subtitle: subtitle,
                    thumbnailUrl: artworkURL,
                    type: type,
                    explicit: isExplicit ?? false
                ))
            }
        }
    }

    static func hasLegacyData(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: legacyKey) != nil
    }

    static func legacyEntries(in defaults: UserDefaults, now: Date = Date()) -> [SearchHistoryEntry] {
        guard let data = defaults.data(forKey: legacyKey),
              let items = try? JSONDecoder().decode([LegacyItem].self, from: data) else { return [] }
        var seen = Set<String>()
        var entries: [SearchHistoryEntry] = []
        for item in items {
            guard let entity = item.entity, seen.insert(entity.id).inserted else { continue }
            entries.append(SearchHistoryEntry(entity: entity, date: now.addingTimeInterval(-Double(entries.count))))
        }
        return entries
    }

    static func removeLegacyData(from defaults: UserDefaults) {
        defaults.removeObject(forKey: legacyKey)
    }
}
