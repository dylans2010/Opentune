import Foundation
import OpenTuneCore

struct SearchPersonalizationContext: Sendable {
    private struct Aggregate: Sendable {
        var plays = 0
        var lastPlayed: Date?
        var librarySongs = 0
        var hasDownload = false

        mutating func add(plays count: Int, lastPlayed date: Date?, inLibrary: Bool, downloaded: Bool) {
            plays += count
            if let date, date > (lastPlayed ?? .distantPast) { lastPlayed = date }
            if inLibrary { librarySongs += 1 }
            if downloaded { hasDownload = true }
        }

        mutating func combine(_ other: Aggregate) {
            plays += other.plays
            if let date = other.lastPlayed, date > (lastPlayed ?? .distantPast) { lastPlayed = date }
            librarySongs += other.librarySongs
            hasDownload = hasDownload || other.hasDownload
        }
    }

    private let librarySongIDs: Set<String>
    private let likedIDs: Set<String>
    private let downloadedIDs: Set<String>
    private let playCounts: [String: Int]
    private let lastPlayed: [String: Date]
    private let artistsByID: [String: Aggregate]
    private let artistsByName: [String: Aggregate]
    private let albumsByID: [String: Aggregate]
    private let savedCollectionIDs: Set<String>
    private let savedArtistIDs: Set<String>
    private let localPlaylistIDs: Set<String>
    private let selectionCounts: [String: Int]
    var learned = SearchLearnedContext.none

    init(library: SearchLibrarySnapshot, selectionCounts: [String: Int]) {
        var songIDs = Set<String>()
        songIDs.reserveCapacity(library.songs.count)
        var artistsByID: [String: Aggregate] = [:]
        var artistsByName: [String: Aggregate] = [:]
        var albumsByID: [String: Aggregate] = [:]
        var componentCache: [String: [String]] = [:]
        var seen = Set<String>()

        func absorb(_ song: Song, inLibrary: Bool) {
            guard seen.insert(song.videoId).inserted else { return }
            let plays = library.playCounts[song.videoId] ?? 0
            let date = library.lastPlayed[song.videoId]
            let downloaded = library.downloadedIDs.contains(song.videoId)
            let components: [String]
            if let cached = componentCache[song.artist] {
                components = cached
            } else {
                components = SearchText.artistComponents(song.artist)
                componentCache[song.artist] = components
            }
            var names = components.count > 1 ? Array(components.dropFirst()) : components
            if let artistID = song.artistId, !artistID.isEmpty {
                artistsByID[artistID, default: Aggregate()].add(
                    plays: plays, lastPlayed: date, inLibrary: inLibrary, downloaded: downloaded
                )
                if !names.isEmpty { names.removeFirst() }
            }
            for name in names {
                artistsByName[name, default: Aggregate()].add(
                    plays: plays, lastPlayed: date, inLibrary: inLibrary, downloaded: downloaded
                )
            }
            if let albumID = song.albumId, !albumID.isEmpty {
                albumsByID[albumID, default: Aggregate()].add(
                    plays: plays, lastPlayed: date, inLibrary: inLibrary, downloaded: downloaded
                )
            }
        }

        for song in library.songs {
            songIDs.insert(song.videoId)
            absorb(song, inLibrary: true)
        }
        for song in library.recentlyPlayed {
            absorb(song, inLibrary: false)
        }
        self.librarySongIDs = songIDs
        self.likedIDs = library.likedIDs
        self.downloadedIDs = library.downloadedIDs
        self.playCounts = library.playCounts
        self.lastPlayed = library.lastPlayed
        self.artistsByID = artistsByID
        self.artistsByName = artistsByName
        self.albumsByID = albumsByID
        self.savedCollectionIDs = Set(library.savedCollections.map(\.browseId))
        self.savedArtistIDs = Set(library.savedArtists.map(\.browseId))
        self.localPlaylistIDs = Set(library.playlists.map(\.id))
        self.selectionCounts = selectionCounts
    }

    func signals(for entity: SearchEntity) -> SearchPersonalSignals {
        var signals = SearchPersonalSignals()
        signals.historySelections = max(0, selectionCounts[entity.id] ?? 0)
        signals.externalAffinity = SearchExternalAffinity.shared.value(for: entity.providerIdentifier)
        signals.queryAffinity = learned.queryAffinity[entity.id] ?? 0
        signals.kindAffinity = learned.kindAffinity[entity.kind] ?? 0
        if !learned.artistAffinity.isEmpty {
            let names = entity.kind == .artist
                ? [SearchText.normalizedKey(entity.title)]
                : (entity.kind == .song || entity.kind == .album ? SearchText.artistComponents(entity.artistName) : [])
            signals.artistAffinity = names.reduce(0) { max($0, learned.artistAffinity[$1] ?? 0) }
        }
        let identifier = entity.providerIdentifier
        switch entity.kind {
        case .song:
            signals.isInLibrary = librarySongIDs.contains(identifier)
            signals.isLiked = likedIDs.contains(identifier)
            signals.isDownloaded = downloadedIDs.contains(identifier)
            signals.playCount = max(0, playCounts[identifier] ?? 0)
            signals.lastPlayedAt = lastPlayed[identifier]
        case .artist:
            var aggregate = identifier.isEmpty ? Aggregate() : artistsByID[identifier] ?? Aggregate()
            if let named = artistsByName[SearchText.normalizedKey(entity.title)] { aggregate.combine(named) }
            let isSaved = !identifier.isEmpty && savedArtistIDs.contains(identifier)
            signals.isInLibrary = isSaved || aggregate.librarySongs > 0
            signals.isLiked = isSaved
            signals.isDownloaded = aggregate.hasDownload
            signals.playCount = max(0, aggregate.plays)
            signals.lastPlayedAt = aggregate.lastPlayed
        case .album:
            let aggregate = identifier.isEmpty ? Aggregate() : albumsByID[identifier] ?? Aggregate()
            let isSaved = !identifier.isEmpty && savedCollectionIDs.contains(identifier)
            signals.isInLibrary = isSaved || aggregate.librarySongs > 0
            signals.isLiked = isSaved
            signals.isDownloaded = aggregate.hasDownload
            signals.playCount = max(0, aggregate.plays)
            signals.lastPlayedAt = aggregate.lastPlayed
        case .playlist:
            if let local = entity.localPlaylist {
                signals.isInLibrary = localPlaylistIDs.contains(local.id)
            } else if !identifier.isEmpty, savedCollectionIDs.contains(identifier) {
                signals.isInLibrary = true
                signals.isLiked = true
            }
        case .radioStation, .musicMetadata:
            break
        }
        return signals
    }
}
