import AppIntents
import CoreSpotlight
import Foundation
import OpenTuneCore

// Queries resolve identifiers against the live library every time, so renamed content returns its
// current name and deleted content simply isn't returned. Results are always bounded.

@available(iOS 27.0, *)
struct ListenifySongFilter: Sendable {
    let matches: @Sendable (ListenifySong) -> Bool
}

@available(iOS 27.0, *)
struct ListenifySongQuery: EntityStringQuery, EntityPropertyQuery, IndexedEntityQuery {
    @Dependency private var siri: SiriManager

    static let resultLimit = 50

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifySong] {
        siri.entities(siri.resolver.songs(identifiers))
    }

    @MainActor
    func entities(matching string: String) async throws -> [ListenifySong] {
        siri.entities(await siri.resolver.findSongs(matching: string, limit: 25))
    }

    @MainActor
    func suggestedEntities() async throws -> [ListenifySong] {
        var seen = Set<String>()
        let songs = ((siri.player.current.map { [$0] } ?? []) + siri.library.recent + siri.library.liked)
            .filter { seen.insert($0.videoId).inserted }
        return siri.entities(Array(songs.prefix(30)))
    }

    typealias ComparatorMappingType = ListenifySongFilter

    nonisolated(unsafe) static let properties = QueryProperties {
        Property(\ListenifySong.$title) {
            ContainsComparator { needle in ListenifySongFilter { SiriEntityResolver.matches($0.title, needle) } }
            EqualToComparator { needle in ListenifySongFilter { MusicMemorySnapshot.key($0.title) == MusicMemorySnapshot.key(needle) } }
        }
        Property(\ListenifySong.$artistName) {
            ContainsComparator { needle in ListenifySongFilter { SiriEntityResolver.matches($0.artistName, needle) } }
            EqualToComparator { needle in ListenifySongFilter { SiriEntityResolver.artistKey($0.artistName) == SiriEntityResolver.artistKey(needle) } }
        }
        Property(\ListenifySong.$albumTitle) {
            ContainsComparator { needle in ListenifySongFilter { SiriEntityResolver.matches($0.albumTitle ?? "", needle) } }
        }
        Property(\ListenifySong.$genre) {
            ContainsComparator { needle in ListenifySongFilter { SiriEntityResolver.matches($0.genre ?? "", needle) } }
        }
        Property(\ListenifySong.$isLiked) {
            EqualToComparator { value in ListenifySongFilter { $0.isLiked == value } }
        }
        Property(\ListenifySong.$isDownloaded) {
            EqualToComparator { value in ListenifySongFilter { $0.isDownloaded == value } }
        }
        Property(\ListenifySong.$playCount) {
            GreaterThanComparator { value in ListenifySongFilter { $0.playCount > value } }
            LessThanComparator { value in ListenifySongFilter { $0.playCount < value } }
        }
    }

    nonisolated(unsafe) static let sortingOptions = SortingOptions {
        SortableBy(\ListenifySong.$title)
        SortableBy(\ListenifySong.$artistName)
        SortableBy(\ListenifySong.$playCount)
    }

    private enum SortKey: Sendable { case title, artist, playCount }

    func entities(
        matching comparators: [ListenifySongFilter],
        mode: ComparatorMode,
        sortedBy: [EntityQuerySort<ListenifySong>],
        limit: Int?
    ) async throws -> [ListenifySong] {
        let sorts: [(key: SortKey, ascending: Bool)] = sortedBy.compactMap { sort in
            let ascending = sort.order == .ascending
            switch sort.by {
            case \ListenifySong.title: return (.title, ascending)
            case \ListenifySong.artistName: return (.artist, ascending)
            case \ListenifySong.playCount: return (.playCount, ascending)
            default: return nil
            }
        }
        let matchAll = mode == .and
        return await filtered(comparators, matchAll: matchAll, sorts: sorts, limit: limit)
    }

    @MainActor
    private func filtered(
        _ comparators: [ListenifySongFilter], matchAll: Bool, sorts: [(key: SortKey, ascending: Bool)], limit: Int?
    ) -> [ListenifySong] {
        var result: [ListenifySong] = []
        for song in siri.library.allLibrarySongs {
            let entity = siri.entity(song)
            let keep = comparators.isEmpty
                || (matchAll ? comparators.allSatisfy { $0.matches(entity) } : comparators.contains { $0.matches(entity) })
            if keep { result.append(entity) }
        }
        for sort in sorts.reversed() {
            switch sort.key {
            case .title:
                let wanted: ComparisonResult = sort.ascending ? .orderedAscending : .orderedDescending
                result.sort { $0.title.localizedStandardCompare($1.title) == wanted }
            case .artist:
                let wanted: ComparisonResult = sort.ascending ? .orderedAscending : .orderedDescending
                result.sort { $0.artistName.localizedStandardCompare($1.artistName) == wanted }
            case .playCount:
                result.sort { sort.ascending ? $0.playCount < $1.playCount : $0.playCount > $1.playCount }
            }
        }
        return Array(result.prefix(min(limit ?? Self.resultLimit, 500)))
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }
}

@available(iOS 27.0, *)
struct ListenifyPlaylistQuery: EntityStringQuery, IndexedEntityQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyPlaylist] {
        identifiers.compactMap { siri.library.playlist($0) }.map(siri.entity)
    }

    /// Exact name matches lead; duplicate names stay distinguishable by song count and folder.
    @MainActor
    func entities(matching string: String) async throws -> [ListenifyPlaylist] {
        let needle = MusicMemorySnapshot.key(string)
        guard !needle.isEmpty else { return try await suggestedEntities() }
        let matches = siri.library.playlists.filter { MusicMemorySnapshot.key($0.name).contains(needle) }
        let exact = matches.filter { MusicMemorySnapshot.key($0.name) == needle }
        let rest = matches.filter { MusicMemorySnapshot.key($0.name) != needle }
        return (exact + rest).prefix(50).map(siri.entity)
    }

    @MainActor
    func suggestedEntities() async throws -> [ListenifyPlaylist] {
        siri.library.playlists
            .sorted { ($0.isPinned ? 1 : 0, $0.updatedAt) > ($1.isPinned ? 1 : 0, $1.updatedAt) }
            .prefix(50)
            .map(siri.entity)
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }
}

@available(iOS 27.0, *)
struct ListenifyAlbumQuery: EntityStringQuery, IndexedEntityQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyAlbum] {
        identifiers.compactMap(siri.resolver.album).map(siri.entity)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ListenifyAlbum] {
        siri.resolver.albums(matching: string, limit: 40).map(siri.entity)
    }

    @MainActor
    func suggestedEntities() async throws -> [ListenifyAlbum] {
        var seen = Set<String>()
        let recent = siri.library.recent.compactMap(siri.resolver.albumKey).filter { seen.insert($0).inserted }
        return recent.prefix(25).compactMap(siri.resolver.album).map(siri.entity)
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }
}

@available(iOS 27.0, *)
struct ListenifyArtistQuery: EntityStringQuery, IndexedEntityQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyArtist] {
        identifiers.compactMap(siri.resolver.artist).map(siri.entity)
    }

    /// Library first; when nothing matches, artists that only exist in the catalogue are
    /// remembered so a request like "Play Drake" still resolves and the artist's songs are
    /// fetched when the intent runs.
    @MainActor
    func entities(matching string: String) async throws -> [ListenifyArtist] {
        let needle = MusicMemorySnapshot.key(string)
        var groups = siri.resolver.artists(matching: string, limit: 40)
        let hasExact = groups.contains { MusicMemorySnapshot.key($0.name) == needle }
        if !hasExact, !needle.isEmpty, !siri.isOffline {
            let hits = await SearchKit.shared.artistHits(matching: string, limit: 6)
            for hit in hits {
                let group = siri.resolver.rememberCatalogArtist(name: hit.name, browseId: hit.browseId)
                groups.append(group)
                // The catalogue's first hit is authoritative — no need for more.
                if MusicMemorySnapshot.key(hit.name) == needle { break }
            }
        }
        return groups.map(siri.entity)
    }

    @MainActor
    func suggestedEntities() async throws -> [ListenifyArtist] {
        siri.resolver.artists(limit: 25).map(siri.entity)
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriSpotlightManager.shared.reindex()
    }
}

/// Radio favourites and recently played stations are a small local set; other stations resolve from the directory.
@available(iOS 27.0, *)
struct ListenifyRadioStationQuery: EntityStringQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyRadioStation] {
        var result: [ListenifyRadioStation] = []
        for id in identifiers {
            if let station = try? await siri.radioStation(id: id) { result.append(siri.entity(station)) }
        }
        return result
    }

    @MainActor
    func entities(matching string: String) async throws -> [ListenifyRadioStation] {
        let saved = try await suggestedEntities().filter { SiriEntityResolver.matches($0.title, string) }
        guard saved.count < 5, let found = try? await siri.findRadioStations(matching: string) else { return saved }
        let known = Set(saved.map(\.id))
        return saved + found.filter { !known.contains($0.id) }.map(siri.entity)
    }

    @MainActor
    func suggestedEntities() async throws -> [ListenifyRadioStation] {
        let radio = RadioPlaybackManager.shared
        if !radio.favoritesLoaded { await radio.refreshUserData() }
        var seen = Set<String>()
        return (radio.favorites + radio.recentlyPlayed.map(\.station))
            .filter { seen.insert($0.id).inserted }
            .prefix(40)
            .map(siri.entity)
    }
}

@available(iOS 27.0, *)
struct ListenifyMoodStationQuery: EnumerableEntityQuery, EntityStringQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyMoodStation] {
        try await allEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func allEntities() async throws -> [ListenifyMoodStation] {
        guard FeatureFlags.isEnabled(FeatureFlags.moodStations) else { return [] }
        await MoodStationManager.shared.ensureLoaded()
        return MoodStationManager.shared.stations.map(ListenifyMoodStation.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ListenifyMoodStation] {
        try await allEntities().filter { SiriEntityResolver.matches($0.title, string) || SiriEntityResolver.matches($0.prompt, string) }
    }
}

@available(iOS 27.0, *)
struct ListenifyMixQuery: EnumerableEntityQuery, EntityStringQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyMix] {
        siri.allMixes().filter { identifiers.contains($0.id) }.map(siri.entity)
    }

    @MainActor
    func allEntities() async throws -> [ListenifyMix] {
        siri.allMixes().map(siri.entity)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ListenifyMix] {
        siri.allMixes().filter { SiriEntityResolver.matches($0.title, string) }.map(siri.entity)
    }
}

@available(iOS 27.0, *)
struct ListenifyEqualizerPresetQuery: EnumerableEntityQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyEqualizerPreset] {
        siri.library.equalizerPresets.filter { identifiers.contains($0.id) }.map(ListenifyEqualizerPreset.init)
    }

    @MainActor
    func allEntities() async throws -> [ListenifyEqualizerPreset] {
        siri.library.equalizerPresets.map(ListenifyEqualizerPreset.init)
    }
}

@available(iOS 27.0, *)
struct ListenifyPlaylistFolderQuery: EnumerableEntityQuery {
    @Dependency private var siri: SiriManager

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyPlaylistFolder] {
        try await allEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func allEntities() async throws -> [ListenifyPlaylistFolder] {
        let library = siri.library
        return library.folders.map { folder in
            ListenifyPlaylistFolder(folder, playlistCount: library.playlists.count { $0.folderId == folder.id })
        }
    }
}
