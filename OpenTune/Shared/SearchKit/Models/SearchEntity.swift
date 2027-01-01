import Foundation
import OpenTuneCore

enum SearchEntityKind: String, Codable, Hashable, Sendable, CaseIterable {
    case song
    case artist
    case album
    case playlist
    case radioStation
    case musicMetadata
}

struct SearchLocalPlaylistReference: Codable, Hashable, Sendable {
    var id: String
    var songCount: Int
}

enum SearchEntityPayload: Codable, Hashable, Sendable {
    case song(Song)
    case browse(BrowseItem)
    case localPlaylist(SearchLocalPlaylistReference)
    case radio(RadioStation)
    case musicBrainz(MusicBrainzEntityMatch)
}

struct SearchEntity: Codable, Hashable, Identifiable, Sendable {
    var kind: SearchEntityKind
    var id: String
    var providerIdentifier: String
    var title: String
    var artistName: String
    var albumName: String?
    var subtitle: String
    var artworkURL: String?
    var isExplicit: Bool
    var durationMs: Int64
    var releaseYear: Int?
    var genre: String?
    var isrc: String?
    var payload: SearchEntityPayload

    var song: Song? {
        if case let .song(song) = payload { return song }
        return nil
    }

    var browseItem: BrowseItem? {
        if case let .browse(item) = payload { return item }
        return nil
    }

    var radioStation: RadioStation? {
        if case let .radio(station) = payload { return station }
        return nil
    }

    var localPlaylist: SearchLocalPlaylistReference? {
        if case let .localPlaylist(reference) = payload { return reference }
        return nil
    }

    var musicBrainzMatch: MusicBrainzEntityMatch? {
        if case let .musicBrainz(match) = payload { return match }
        return nil
    }

    var isLocalOnly: Bool {
        switch payload {
        case let .song(song): return song.isLocalTrack
        case .localPlaylist: return true
        case .browse, .radio, .musicBrainz: return false
        }
    }
}

extension SearchEntity {
    init(song: Song) {
        self.init(
            kind: .song,
            id: "song:\(song.videoId)",
            providerIdentifier: song.videoId,
            title: song.title,
            artistName: song.artist,
            albumName: song.albumName,
            subtitle: song.artist,
            artworkURL: song.thumbnailUrl,
            isExplicit: song.isExplicit == true,
            durationMs: song.durationMs,
            releaseYear: song.releaseYear,
            genre: song.genre,
            isrc: nil,
            payload: .song(song)
        )
    }

    init?(browse item: BrowseItem) {
        let type = item.type == .other ? BrowseType.of(item.browseId) : item.type
        let kind: SearchEntityKind
        switch type {
        case .artist: kind = .artist
        case .album: kind = .album
        case .playlist: kind = .playlist
        case .other: return nil
        }
        let parsed = SearchSubtitleParser.parse(item.subtitle)
        self.init(
            kind: kind,
            id: "\(kind.rawValue):\(item.browseId)",
            providerIdentifier: item.browseId,
            title: item.title,
            artistName: kind == .artist ? item.title : parsed.owner,
            albumName: kind == .album ? item.title : nil,
            subtitle: item.subtitle,
            artworkURL: item.thumbnailUrl,
            isExplicit: item.explicit,
            durationMs: 0,
            releaseYear: parsed.year,
            genre: nil,
            isrc: nil,
            payload: .browse(item)
        )
        if kind == .artist { ArtistArtworkRegistry.register(item.thumbnailUrl) }
    }

    init(savedCollection saved: SavedCollection) {
        let type = BrowseType.of(saved.browseId)
        let kind: SearchEntityKind = type == .album ? .album : (type == .artist ? .artist : .playlist)
        let parsed = SearchSubtitleParser.parse(saved.subtitle)
        let item = BrowseItem(
            browseId: saved.browseId,
            title: saved.title,
            subtitle: saved.subtitle,
            thumbnailUrl: saved.thumbnailUrl,
            type: type == .other ? .playlist : type,
            explicit: false
        )
        self.init(
            kind: kind,
            id: "\(kind.rawValue):\(saved.browseId)",
            providerIdentifier: saved.browseId,
            title: saved.title,
            artistName: kind == .artist ? saved.title : parsed.owner,
            albumName: kind == .album ? saved.title : nil,
            subtitle: saved.subtitle,
            artworkURL: saved.thumbnailUrl,
            isExplicit: false,
            durationMs: 0,
            releaseYear: parsed.year,
            genre: nil,
            isrc: nil,
            payload: .browse(item)
        )
        if kind == .artist { ArtistArtworkRegistry.register(saved.thumbnailUrl) }
    }

    init(savedArtist artist: SearchSavedArtist) {
        let item = BrowseItem(
            browseId: artist.browseId,
            title: artist.name,
            subtitle: "",
            thumbnailUrl: artist.thumbnailUrl,
            type: .artist,
            explicit: false
        )
        self.init(
            kind: .artist,
            id: "artist:\(artist.browseId)",
            providerIdentifier: artist.browseId,
            title: artist.name,
            artistName: artist.name,
            albumName: nil,
            subtitle: "",
            artworkURL: artist.thumbnailUrl,
            isExplicit: false,
            durationMs: 0,
            releaseYear: nil,
            genre: nil,
            isrc: nil,
            payload: .browse(item)
        )
        ArtistArtworkRegistry.register(artist.thumbnailUrl)
    }

    init(localPlaylist playlist: LocalPlaylist) {
        self.init(
            kind: .playlist,
            id: "localPlaylist:\(playlist.id)",
            providerIdentifier: playlist.id,
            title: playlist.name,
            artistName: "",
            albumName: nil,
            subtitle: playlist.description ?? "",
            artworkURL: playlist.songs.first?.thumbnailUrl,
            isExplicit: false,
            durationMs: 0,
            releaseYear: nil,
            genre: nil,
            isrc: nil,
            payload: .localPlaylist(SearchLocalPlaylistReference(id: playlist.id, songCount: playlist.songs.count))
        )
    }

    init(radioStation station: RadioStation) {
        let details = [station.country, station.tags.prefix(3).joined(separator: ", ")].filter { !$0.isEmpty }
        self.init(
            kind: .radioStation,
            id: "radio:\(station.id)",
            providerIdentifier: station.id,
            title: station.name,
            artistName: "",
            albumName: nil,
            subtitle: details.joined(separator: " • "),
            artworkURL: station.faviconURL?.absoluteString,
            isExplicit: false,
            durationMs: 0,
            releaseYear: nil,
            genre: station.tags.first,
            isrc: nil,
            payload: .radio(station)
        )
    }

    init?(searchResult result: SearchResult) {
        switch result {
        case let .topTrack(song), let .track(song):
            guard !song.videoId.isEmpty else { return nil }
            self.init(song: song)
        case let .browse(item):
            self.init(browse: item)
        }
    }
}

struct SearchSavedArtist: Codable, Hashable, Sendable {
    var browseId: String
    var name: String
    var thumbnailUrl: String?
}

enum SearchSubtitleParser {
    private static let separators: Set<Character> = ["•", "·", "∙"]

    static func parse(_ subtitle: String) -> (owner: String, year: Int?) {
        let parts = subtitle
            .split(whereSeparator: { separators.contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        func isYear(_ part: String) -> Int? {
            guard part.count == 4, let value = Int(part), (1900...2100).contains(value) else { return nil }
            return value
        }
        let year = parts.compactMap(isYear).last
        let named = parts.filter { isYear($0) == nil }
        let owner: String
        if named.count >= 2 {
            owner = named[1]
        } else if parts.count == 1 {
            owner = named.first ?? ""
        } else {
            owner = ""
        }
        return (owner, year)
    }
}
