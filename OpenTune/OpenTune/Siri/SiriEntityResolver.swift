import Foundation
import OpenTuneCore

/// Resolves stable identifiers to real library content for App Entities. Nothing here is
/// invented: every value comes from the persisted library, the live queue, or a catalogue
/// result the search service returned earlier.
@MainActor
final class SiriEntityResolver {
    private unowned let library: Library
    private unowned let player: Player

    private var indexedRevision = -1
    private var songsByID: [String: Song] = [:]
    private var albumSongs: [String: [Song]] = [:]
    private var artistSongs: [String: [Song]] = [:]
    private var artistNames: [String: String] = [:]

    private static let catalogCapacity = 400
    private var catalog: [String: Song] = [:]
    private var catalogOrder: [String] = []
    private var catalogLoaded = false
    private var catalogSave: Task<Void, Never>?

    init(library: Library, player: Player) {
        self.library = library
        self.player = player
    }

    // MARK: Keys

    nonisolated static func artistKey(_ name: String) -> String {
        MusicMemorySnapshot.key(MusicMemorySnapshot.primaryArtist(name))
    }

    nonisolated static func albumKey(_ name: String) -> String { MusicMemorySnapshot.key(name) }

    nonisolated static func matches(_ value: String, _ needle: String) -> Bool {
        MusicMemorySnapshot.key(value).contains(MusicMemorySnapshot.key(needle))
    }

    // MARK: Index

    private func refreshIfNeeded() {
        guard indexedRevision != library.revision else { return }
        indexedRevision = library.revision
        var byID: [String: Song] = [:]
        var albums: [String: [Song]] = [:]
        var artists: [String: [Song]] = [:]
        var names: [String: String] = [:]
        for song in library.allLibrarySongs {
            guard byID[song.videoId] == nil else { continue }
            byID[song.videoId] = song
            if let album = song.albumName, !album.isEmpty {
                albums[Self.albumKey(album), default: []].append(song)
            }
            if !song.artist.isEmpty {
                let key = Self.artistKey(song.artist)
                artists[key, default: []].append(song)
                if names[key] == nil { names[key] = MusicMemorySnapshot.primaryArtist(song.artist) }
            }
        }
        let extra: [[Song]] = [library.recent] + library.playlists.map(\.songs)
            + library.intelligentMixes.map(\.songs) + library.automaticCollections.map(\.songs)
        for songs in extra {
            for song in songs where byID[song.videoId] == nil { byID[song.videoId] = song }
        }
        songsByID = byID
        albumSongs = albums.mapValues(Self.albumOrdered)
        artistSongs = artists
        artistNames = names
    }

    private nonisolated static func albumOrdered(_ songs: [Song]) -> [Song] {
        songs.sorted {
            ($0.discNumber ?? 1, $0.trackNumber ?? Int.max, $0.title) < ($1.discNumber ?? 1, $1.trackNumber ?? Int.max, $1.title)
        }
    }

    // MARK: Songs

    func song(_ id: String) -> Song? {
        refreshIfNeeded()
        if let song = songsByID[id] { return song }
        if let song = player.queue.first(where: { $0.videoId == id }) { return song }
        loadCatalogIfNeeded()
        return catalog[id]
    }

    func songs(_ ids: [String]) -> [Song] { ids.compactMap(song) }

    func isInLibrary(_ id: String) -> Bool {
        refreshIfNeeded()
        return songsByID[id] != nil
    }

    var librarySongs: [Song] { library.allLibrarySongs }

    /// Exact, case- and diacritic-insensitive title match first, then prefix, then contains.
    func rank(_ songs: [Song], title: String, artist: String? = nil) -> [Song] {
        let wanted = MusicMemorySnapshot.key(title)
        guard !wanted.isEmpty else { return [] }
        let artistWanted = artist.map(MusicMemorySnapshot.key).flatMap { $0.isEmpty ? nil : $0 }
        var exact: [Song] = [], prefix: [Song] = [], contains: [Song] = []
        for song in songs {
            if let artistWanted, !MusicMemorySnapshot.key(song.artist).contains(artistWanted) { continue }
            let key = MusicMemorySnapshot.key(song.title)
            if key == wanted { exact.append(song) }
            else if key.hasPrefix(wanted) { prefix.append(song) }
            else if key.contains(wanted) { contains.append(song) }
        }
        return exact + prefix + contains
    }

    /// Library first. The catalogue is only searched when the library has no song with that exact
    /// title, so a request for something the person owns never costs a network request.
    /// Understands "song by artist" phrasing ("I wonder by Kanye West"), which is how Siri
    /// transcribes titled requests.
    func findSongs(matching text: String, limit: Int = 25) async -> [Song] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var titleNeedle = needle
        var artistNeedle: String?
        if let range = needle.range(of: " by ", options: .backwards) {
            let title = String(needle[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let artist = String(needle[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty, !artist.isEmpty {
                titleNeedle = title
                artistNeedle = artist
            }
        }
        let key = MusicMemorySnapshot.key(titleNeedle)
        var result = rank(library.allLibrarySongs, title: titleNeedle, artist: artistNeedle)
        let hasExactTitle = result.first.map { MusicMemorySnapshot.key($0.title) == key } ?? false
        if result.count < limit, artistNeedle == nil {
            result.append(contentsOf: library.allLibrarySongs.filter {
                MusicMemorySnapshot.key($0.artist).contains(key) || MusicMemorySnapshot.key($0.albumName ?? "").contains(key)
            })
        }
        var seen = Set<String>()
        result = result.filter { seen.insert($0.videoId).inserted }
        if !hasExactTitle, result.count < limit, !ConnectionStatusMonitor.shared.isOffline {
            // With an artist clause, search "title artist" so the catalogue ranking already
            // favours the right artist; otherwise search the raw request.
            let query = artistNeedle.map { "\(titleNeedle) \($0)" } ?? needle
            let found = await SearchKit.shared.songs(matching: query, limit: limit)
            let ordered = artistNeedle == nil
                ? found
                : rank(found, title: titleNeedle, artist: artistNeedle)
                    + found.filter { MusicMemorySnapshot.key($0.title) != MusicMemorySnapshot.key(titleNeedle) }
            let fresh = ordered.filter { seen.insert($0.videoId).inserted }
            remember(fresh)
            // An exact catalogue title outranks partial library matches.
            let exact = fresh.filter { MusicMemorySnapshot.key($0.title) == key }
            let rest = fresh.filter { MusicMemorySnapshot.key($0.title) != key }
            result = exact + result + rest
        }
        return Array(result.prefix(limit))
    }

    // MARK: Albums and artists

    struct AlbumGroup { var key: String; var title: String; var artist: String; var songs: [Song] }
    struct ArtistGroup { var key: String; var name: String; var songs: [Song]; var browseId: String? }

    func album(_ key: String) -> AlbumGroup? {
        refreshIfNeeded()
        guard let songs = albumSongs[key], let first = songs.first else { return nil }
        let artists = Set(songs.map { Self.artistKey($0.artist) })
        let artist = artists.count == 1 ? MusicMemorySnapshot.primaryArtist(first.artist) : String(localized: "Various Artists")
        return AlbumGroup(key: key, title: first.albumName ?? "", artist: artist, songs: songs)
    }

    func albums(matching text: String? = nil, limit: Int = 50) -> [AlbumGroup] {
        refreshIfNeeded()
        let keys: [String]
        if let text, !text.isEmpty {
            let needle = MusicMemorySnapshot.key(text)
            keys = albumSongs.keys.filter { $0.contains(needle) }.sorted { ($0 != needle ? 1 : 0, $0) < ($1 != needle ? 1 : 0, $1) }
        } else {
            keys = albumSongs.keys.sorted()
        }
        return keys.prefix(limit).compactMap(album)
    }

    func artist(_ key: String) -> ArtistGroup? {
        refreshIfNeeded()
        if let catalog = catalogArtists[key] { return catalog }
        if let songs = artistSongs[key], let name = artistNames[key] {
            let browseId = songs.lazy.compactMap(\.artistId).first
                ?? library.savedArtists.first { Self.artistKey($0.name) == key }?.browseId
            return ArtistGroup(key: key, name: name, songs: songs, browseId: browseId)
        }
        if let saved = library.savedArtists.first(where: { Self.artistKey($0.name) == key }) {
            return ArtistGroup(key: key, name: saved.name, songs: [], browseId: saved.browseId)
        }
        return nil
    }

    /// Artists that only exist in the catalogue (found while resolving a request like
    /// "Play Drake" when Drake isn't in the library). Their songs are fetched on demand,
    /// so the group starts empty and `SiriManager` fills it from the catalogue.
    private var catalogArtists: [String: ArtistGroup] = [:]

    /// Registers a catalogue artist and returns its group — stable entity id either from the
    /// browseId or the normalized name when the service didn't report a browseId.
    @discardableResult
    func rememberCatalogArtist(name: String, browseId: String?) -> ArtistGroup {
        let key = "catalog-artist:\(browseId ?? Self.artistKey(name))"
        if let existing = catalogArtists[key] { return existing }
        let group = ArtistGroup(key: key, name: name, songs: [], browseId: browseId)
        catalogArtists[key] = group
        return group
    }

    /// Puts fetched catalogue songs on a previously remembered catalogue artist so a later
    /// `artist(_:)` lookup sees them.
    func updateCatalogArtist(key: String, songs: [Song]) {
        guard catalogArtists[key] != nil else { return }
        catalogArtists[key]?.songs = songs
    }

    func artists(matching text: String? = nil, limit: Int = 50) -> [ArtistGroup] {
        refreshIfNeeded()
        var keys = Set(artistSongs.keys).union(library.savedArtists.map { Self.artistKey($0.name) })
        if let text, !text.isEmpty {
            let needle = MusicMemorySnapshot.key(text)
            keys = keys.filter { $0.contains(needle) }
            return keys.sorted { ($0 != needle ? 1 : 0, $0) < ($1 != needle ? 1 : 0, $1) }.prefix(limit).compactMap(artist)
        }
        return keys.sorted { (artistSongs[$0]?.count ?? 0, $1) > (artistSongs[$1]?.count ?? 0, $0) }.prefix(limit).compactMap(artist)
    }

    func artistKey(forBrowseId browseId: String) -> String? {
        if let saved = library.savedArtists.first(where: { $0.browseId == browseId }) { return Self.artistKey(saved.name) }
        return library.allLibrarySongs.first { $0.artistId == browseId }.map { Self.artistKey($0.artist) }
    }

    func albumKey(for song: Song) -> String? {
        song.albumName.flatMap { $0.isEmpty ? nil : Self.albumKey($0) }
    }

    // MARK: Catalogue cache

    private var catalogURL: URL {
        OpenTuneCacheLocations.disposableRoot.appendingPathComponent("siri-catalog-songs.json")
    }

    private func loadCatalogIfNeeded() {
        guard !catalogLoaded else { return }
        catalogLoaded = true
        guard let data = try? Data(contentsOf: catalogURL),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return }
        for song in songs {
            catalog[song.videoId] = song
            catalogOrder.append(song.videoId)
        }
    }

    /// Keeps catalogue songs that a query returned resolvable by identifier later, including after a relaunch.
    func remember(_ songs: [Song]) {
        let fresh = songs.filter { !$0.isLocalTrack }
        guard !fresh.isEmpty else { return }
        loadCatalogIfNeeded()
        for song in fresh {
            if catalog[song.videoId] == nil { catalogOrder.append(song.videoId) }
            catalog[song.videoId] = song
        }
        if catalogOrder.count > Self.catalogCapacity {
            for id in catalogOrder.prefix(catalogOrder.count - Self.catalogCapacity) { catalog[id] = nil }
            catalogOrder.removeFirst(catalogOrder.count - Self.catalogCapacity)
        }
        let snapshot = catalogOrder.compactMap { catalog[$0] }
        let url = catalogURL
        catalogSave?.cancel()
        catalogSave = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
