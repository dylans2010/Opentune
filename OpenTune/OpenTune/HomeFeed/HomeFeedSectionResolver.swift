import Foundation
import OpenTuneCore
import RecommendationKit

/// Marks a local playlist tile inside a `ShelfItem` browse id, so Home can
/// route it to the playlist instead of a catalogue browse page.
let playlistTilePrefix = "local-playlist:"

/// A Home section that RecommendationKit planned and the resolver filled with
/// real items.
struct HomeFeedShelf: Identifiable, Hashable {
    let id: String
    let title: String
    let strapline: String
    let items: [ShelfItem]
}

/// Everything the resolver is allowed to read. All of it is the listener's own
/// data or catalogue content already fetched for Home; nothing is invented.
struct HomeFeedInputs {
    var liked: [Song] = []
    var recent: [Song] = []
    var history: [PlayRecord] = []
    var playlists: [LocalPlaylist] = []
    var downloads: [DownloadedSong] = []
    var savedArtists: [SavedArtist] = []
    var recommendations: [Song] = []
    var remoteShelves: [HomeShelf] = []
    /// Songs already shown above the feed, so the feed never repeats them.
    var excludedVideoIds: Set<String> = []
}

enum HomeFeedSectionResolver {
    /// Plans the catalog for these inputs and resolves every recipe it can
    /// fill. Sections that cannot reach their minimum with real items are
    /// dropped rather than padded.
    static func shelves(from inputs: HomeFeedInputs, limit: Int = 40) -> [HomeFeedShelf] {
        var builder = Builder(inputs: inputs)
        // Plan the whole catalog first: sections that cannot be filled are
        // dropped during resolution, so capping before resolving would lose
        // shelves the user's data can support.
        let planned = HomeFeedPlanner.plan(
            HomeFeedSectionCatalog.catalog(for: builder.context),
            limit: HomeFeedSectionCatalog.catalog(for: builder.context).count
        )
        return Array(builder.resolve(planned).prefix(limit))
    }

    /// How many sections this listener's catalog offers in total, for
    /// diagnostics and tests.
    static func availableSectionCount(for inputs: HomeFeedInputs) -> Int {
        let builder = Builder(inputs: inputs)
        return HomeFeedSectionCatalog.catalog(for: builder.context).count
    }
}

/// Songs that belong to one release, keyed by catalogue id when available and
/// by name + artist otherwise.
private struct AlbumGroup {
    var albumId: String?
    var name: String?
    var artist: String
    var songs: [Song]
}

// MARK: - Builder

private struct Builder {
    let inputs: HomeFeedInputs

    private let allSongs: [Song]
    private var songsByVideoId: [String: Song]
    private let playsByVideoId: [String: [PlayRecord]]
    private let remoteAlbums: [ShelfItem]
    private let remoteAlbumNames: [String: String]
    private let remoteArtists: [ShelfItem]
    private let remoteSongs: [ShelfItem]
    private let remotePlaylists: [ShelfItem]
    private let likedArtists: [String]
    private let topArtistNames: [String]
    private let topArtistBrowseIds: [String: String]
    private let now: Date
    private let calendar: Calendar

    /// Everything already handed to an earlier section, so a long feed does not
    /// repeat the same handful of songs in every shelf.
    private var usedVideoIds: Set<String>
    private var usedItemIds: Set<String>

    init(inputs: HomeFeedInputs) {
        self.inputs = inputs

        var seen = Set<String>()
        var pool: [Song] = []
        func add(_ songs: [Song]) {
            for song in songs where seen.insert(song.videoId).inserted {
                pool.append(song)
            }
        }
        add(inputs.liked)
        add(inputs.recent)
        add(inputs.history.sorted { $0.playedAt > $1.playedAt }.map(\.song))
        add(inputs.downloads.map(\.song))
        add(inputs.recommendations)
        for playlist in inputs.playlists { add(playlist.songs) }
        allSongs = pool

        var byId: [String: Song] = [:]
        for song in pool where byId[song.videoId] == nil { byId[song.videoId] = song }

        var plays: [String: [PlayRecord]] = [:]
        for record in inputs.history {
            plays[record.song.videoId, default: []].append(record)
            if byId[record.song.videoId] == nil { byId[record.song.videoId] = record.song }
        }
        songsByVideoId = byId
        playsByVideoId = plays

        var albums: [ShelfItem] = []
        var artists: [ShelfItem] = []
        var songs: [ShelfItem] = []
        var playlists: [ShelfItem] = []
        var albumSeen = Set<String>()
        var artistSeen = Set<String>()
        var songSeen = Set<String>()
        var playlistSeen = Set<String>()
        for shelf in inputs.remoteShelves {
            for item in shelf.items {
                if item.videoId != nil {
                    if songSeen.insert(item.id).inserted { songs.append(item) }
                    continue
                }
                guard let browseId = item.browseId else { continue }
                switch BrowseType.of(browseId) {
                case .album:
                    if albumSeen.insert(item.id).inserted { albums.append(item) }
                case .artist:
                    if artistSeen.insert(item.id).inserted { artists.append(item) }
                case .playlist:
                    if playlistSeen.insert(item.id).inserted { playlists.append(item) }
                case .other:
                    continue
                }
            }
        }
        remoteAlbums = albums
        var albumNames: [String: String] = [:]
        for item in albums {
            guard let browseId = item.browseId, albumNames[browseId] == nil else { continue }
            albumNames[browseId] = item.title
        }
        remoteAlbumNames = albumNames
        remoteArtists = artists
        remoteSongs = songs
        remotePlaylists = playlists

        var likedNames: [String] = []
        for song in inputs.liked {
            let name = song.artist.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty,
                  !likedNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            likedNames.append(name)
        }
        likedArtists = likedNames

        var ranked: [(name: String, count: Int)] = []
        var artistCounts: [String: Int] = [:]
        var artistDisplay: [String: String] = [:]
        for record in inputs.history {
            let name = record.song.artist
            let key = name.lowercased()
            guard !key.isEmpty else { continue }
            artistCounts[key, default: 0] += 1
            artistDisplay[key] = name
        }
        for (key, count) in artistCounts.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }) {
            if let name = artistDisplay[key] { ranked.append((name: name, count: count)) }
        }
        topArtistNames = ranked.map(\.name)

        var browseIds: [String: String] = [:]
        for artist in inputs.savedArtists where browseIds[artist.name.lowercased()] == nil {
            browseIds[artist.name.lowercased()] = artist.browseId
        }
        for song in pool {
            guard let artistId = song.artistId, !artistId.isEmpty else { continue }
            if browseIds[song.artist.lowercased()] == nil {
                browseIds[song.artist.lowercased()] = artistId
            }
        }
        topArtistBrowseIds = browseIds

        now = Date()
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone.current
        calendar = gregorian

        usedVideoIds = inputs.excludedVideoIds
        usedItemIds = []
    }

    var context: HomeFeedContext {
        let recentAlbums = Set(inputs.recent.compactMap { $0.albumId ?? $0.albumName }).count
        let recentArtists = Set(inputs.recent.map { $0.artist.lowercased() }).count

        var genreCounts: [String: Int] = [:]
        for song in allSongs {
            guard let genre = song.genre?.trimmingCharacters(in: .whitespaces), !genre.isEmpty else { continue }
            genreCounts[genre, default: 0] += 1
        }
        let genres = genreCounts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)

        var libraryArtists: [String] = []
        for song in allSongs {
            let name = song.artist.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty,
                  !libraryArtists.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            libraryArtists.append(name)
            if libraryArtists.count >= 24 { break }
        }

        return HomeFeedContext(
            recentSongCount: inputs.recent.count,
            recentAlbumCount: recentAlbums,
            recentArtistCount: recentArtists,
            likedCount: inputs.liked.count,
            downloadCount: inputs.downloads.count,
            historyCount: inputs.history.count,
            playlistNames: inputs.playlists.map(\.name),
            favouriteArtistNames: inputs.savedArtists.map(\.name),
            topArtistNames: topArtistNames,
            libraryArtistNames: libraryArtists,
            topGenres: genres,
            catalogueShelfCount: inputs.remoteShelves.count
        )
    }

    // MARK: Resolve

    mutating func resolve(_ planned: [HomeFeedSectionDescriptor]) -> [HomeFeedShelf] {
        var shelves: [HomeFeedShelf] = []
        for descriptor in planned {
            var items = dedupe(items(for: descriptor.recipe))
            guard items.count >= descriptor.minimumItems else { continue }
            if items.count > descriptor.maximumItems {
                items = Array(items.prefix(descriptor.maximumItems))
            }
            for item in items {
                if let videoId = item.videoId { usedVideoIds.insert(videoId) }
                usedItemIds.insert(item.id)
            }
            shelves.append(
                HomeFeedShelf(
                    id: descriptor.id,
                    title: descriptor.title,
                    strapline: descriptor.strapline,
                    items: items
                )
            )
        }
        return shelves
    }

    private func dedupe(_ items: [ShelfItem]) -> [ShelfItem] {
        var seen = Set<String>()
        var out: [ShelfItem] = []
        for item in items {
            if let videoId = item.videoId, usedVideoIds.contains(videoId) { continue }
            if usedItemIds.contains(item.id) { continue }
            guard seen.insert(item.id).inserted else { continue }
            out.append(item)
        }
        return out
    }

    // MARK: Recipes

    private mutating func items(for recipe: HomeFeedRecipe) -> [ShelfItem] {
        switch recipe {
        case .recentSongs:
            return inputs.recent.map(songItem)

        case .recentWindow(let days):
            let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
            let songs = inputs.history
                .filter { $0.playedAt >= cutoff }
                .sorted { $0.playedAt > $1.playedAt }
                .map(\.song)
            return (songs.isEmpty ? inputs.recent : songs).map(songItem)

        case .recentAlbums:
            return albumTiles(fromSongs: inputs.recent)

        case .recentArtists:
            var names: [String] = []
            for song in inputs.recent {
                let name = song.artist
                guard !name.isEmpty,
                      !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
                names.append(name)
            }
            return names.compactMap { artistTile(named: $0) }

        case .recentlyAdded:
            return inputs.downloads
                .sorted { $0.savedAt > $1.savedAt }
                .map { songItem($0.song) }

        case .recentlyAddedAlbums:
            return albumTiles(fromSongs: inputs.downloads.sorted { $0.savedAt > $1.savedAt }.map(\.song))

        case .albumContinuation:
            return albumContinuation(almostFinished: false)

        case .almostFinishedAlbums:
            return albumContinuation(almostFinished: true)

        case .playedOnce:
            return allSongs.filter { playsByVideoId[$0.videoId]?.count == 1 }.map(songItem)

        case .abandonedSongs:
            return inputs.history
                .filter { $0.completed == false }
                .sorted { $0.playedAt > $1.playedAt }
                .map { songItem($0.song) }

        case .longUnplayed:
            let cutoff = now.addingTimeInterval(-60 * 86_400)
            return allSongs.filter { song in
                guard let last = playsByVideoId[song.videoId]?.map(\.playedAt).max() else { return false }
                return last < cutoff
            }
            .map(songItem)

        case .downloads:
            return inputs.downloads.map { songItem($0.song) }

        case .likedLibrary:
            return inputs.liked.map(songItem)

        case .pickedFromLikes:
            let cutoff = now.addingTimeInterval(-30 * 86_400)
            return inputs.liked.filter { song in
                (playsByVideoId[song.videoId] ?? []).allSatisfy { $0.playedAt < cutoff }
            }
            .map(songItem)

        case .shuffleLikes:
            return seededShuffle(inputs.liked, seed: daySeed).map(songItem)

        case .likedInYear(let offset):
            let year = calendar.component(.year, from: now) - offset
            let likedIds = Set(inputs.liked.map(\.videoId))
            return firstPlayDates()
                .filter { likedIds.contains($0.key) && calendar.component(.year, from: $0.value) == year }
                .sorted { $0.value > $1.value }
                .compactMap { songsByVideoId[$0.key] }
                .map(songItem)

        case .completedSongs:
            var counts: [String: Int] = [:]
            for record in inputs.history where record.completed == true {
                counts[record.song.videoId, default: 0] += 1
            }
            return counts
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .compactMap { songsByVideoId[$0.key] }
                .map(songItem)

        case .topAlbums:
            return albumTiles(fromSongs: songsOrderedByPlays(allSongs))

        case .onRepeatAlbums:
            let cutoff = now.addingTimeInterval(-30 * 86_400)
            var counts: [String: Int] = [:]
            for record in inputs.history where record.playedAt >= cutoff {
                guard let key = record.song.albumId ?? record.song.albumName else { continue }
                counts[key, default: 0] += 1
            }
            let topKeys = counts.filter { $0.value >= 5 }.sorted { $0.value > $1.value }.map(\.key)
            let songs = topKeys.compactMap { key in
                allSongs.first { ($0.albumId ?? $0.albumName) == key }
            }
            return albumTiles(fromSongs: songs)

        case .heavyRotation:
            return songsWithMinimumPlays(2, withinDays: 14)

        case .onRepeat(let days):
            return songsWithMinimumPlays(3, withinDays: days)

        case .keepComingBack:
            var months: [String: Set<String>] = [:]
            for record in inputs.history {
                let parts = calendar.dateComponents([.year, .month], from: record.playedAt)
                months[record.song.videoId, default: []].insert("\(parts.year ?? 0)-\(parts.month ?? 0)")
            }
            return months
                .filter { $0.value.count >= 3 }
                .sorted { $0.value.count > $1.value.count }
                .compactMap { songsByVideoId[$0.key] }
                .map(songItem)

        case .deepCuts:
            return allSongs.filter { (playsByVideoId[$0.videoId]?.count ?? 0) <= 2 }.map(songItem)

        case .forgottenFavorites:
            let cutoff = now.addingTimeInterval(-90 * 86_400)
            return inputs.liked.filter { song in
                guard let last = playsByVideoId[song.videoId]?.map(\.playedAt).max() else { return true }
                return last < cutoff
            }
            .map(songItem)

        case .weekGainers:
            let week = now.addingTimeInterval(-7 * 86_400)
            let fortnight = now.addingTimeInterval(-14 * 86_400)
            var thisWeek: [String: Int] = [:]
            var lastWeek: [String: Int] = [:]
            for record in inputs.history {
                if record.playedAt >= week {
                    thisWeek[record.song.videoId, default: 0] += 1
                } else if record.playedAt >= fortnight {
                    lastWeek[record.song.videoId, default: 0] += 1
                }
            }
            return thisWeek
                .filter { $0.value > (lastWeek[$0.key] ?? 0) }
                .sorted { left, right in
                    (left.value - (lastWeek[left.key] ?? 0)) > (right.value - (lastWeek[right.key] ?? 0))
                }
                .compactMap { songsByVideoId[$0.key] }
                .map(songItem)

        case .catalogueReleases(let type, let keywords):
            return catalogueReleases(type: type, shelfKeywords: keywords)

        case .popularReleases:
            return popularReleases()

        case .trendingYouLike:
            let likedIds = Set(inputs.liked.map(\.videoId))
            let trending = remoteSongs.filter { item in
                guard let videoId = item.videoId else { return false }
                return likedIds.contains(videoId)
            }
            return trending

        case .mixes:
            let mixes = remoteItems(matchingShelfKeywords: ["mix"])
            return mixes.isEmpty ? remotePlaylists : mixes

        case .madeForYou:
            return remoteItems(matchingShelfKeywords: ["for you", "made for"])

        case .moreOfWhatYouLike:
            let topNames = Set(topArtistNames.prefix(10).map { $0.lowercased() })
            let catalogue = remoteSongs.filter { item in
                topNames.contains(artistName(fromSubtitle: item.subtitle).lowercased())
            }
            if !catalogue.isEmpty { return catalogue }
            return songsByArtists(topArtistNames.prefix(8)).map(songItem)

        case .recommendedToday:
            return seededShuffle(inputs.recommendations, seed: daySeed).map(songItem)

        case .discoveryToday:
            let known = Set(allSongs.map(\.videoId))
            let fresh = inputs.recommendations.filter { !known.contains($0.videoId) }
            return seededShuffle(fresh, seed: daySeed).map(songItem)

        case .popularInGenres:
            // Genre comes from the user's own tagged tracks (imports, backups,
            // synced libraries); catalogue rows carry no genre to check against.
            let genres = Set(allSongs.compactMap { $0.genre?.lowercased() }.filter { !$0.isEmpty })
            guard !genres.isEmpty else { return [] }
            return songsOrderedByPlays(
                allSongs.filter { song in
                    guard let genre = song.genre?.lowercased() else { return false }
                    return genres.contains(genre)
                }
            )
            .map(songItem)

        case .favouriteArtists:
            return inputs.savedArtists.map { artist in
                ShelfItem(
                    title: artist.name,
                    subtitle: "Artist",
                    thumbnailUrl: artist.thumbnailUrl,
                    videoId: nil,
                    browseId: artist.browseId
                )
            }

        case .mostPlayedArtists:
            return topArtistNames.prefix(12).compactMap { artistTile(named: $0) }

        case .likedArtistCatalogue:
            let names = Set(likedArtists.prefix(12).map { $0.lowercased() })
            guard !names.isEmpty else { return [] }
            return remoteAlbums.filter { item in
                releaseType(of: item) == .single
                    && names.contains(artistName(fromSubtitle: item.subtitle).lowercased())
            }

        case .albumFromLikedArtist:
            let names = Set(likedArtists.prefix(12).map { $0.lowercased() })
            guard !names.isEmpty else { return [] }
            return remoteAlbums.filter { item in
                let type = releaseType(of: item)
                return (type == .album || type == .ep)
                    && names.contains(artistName(fromSubtitle: item.subtitle).lowercased())
            }

        case .savedArtistSongs:
            return songsByArtists(inputs.savedArtists.map(\.name)).map(songItem)

        case .likedAlbums:
            return albumTiles(fromSongs: inputs.liked)

        case .topArtistCatalog:
            guard let top = topArtistNames.first else { return [] }
            return songsByArtists([top]).map(songItem)

        case .artistsLikeRecent:
            let recentNames = Array(Set(inputs.recent.prefix(20).map { $0.artist.lowercased() }))
            return coListenedArtists(for: recentNames, limit: 12).compactMap { artistTile(named: $0) }

        case .playlistSuggestions:
            return remotePlaylists

        case .stationsForYou:
            return remoteItems(matchingShelfKeywords: ["station", "radio"])

        case .trendingNow:
            return remoteItems(matchingShelfKeywords: ["trending", "chart", "popular"])

        case .playlists:
            return inputs.playlists.map { playlist in
                ShelfItem(
                    title: playlist.name,
                    subtitle: "\(playlist.songs.count) song\(playlist.songs.count == 1 ? "" : "s")",
                    thumbnailUrl: playlist.songs.first?.thumbnailUrl,
                    videoId: nil,
                    browseId: "\(playlistTilePrefix)\(playlist.id)"
                )
            }

        case .playlistSongs(let name):
            guard let playlist = inputs.playlists.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                return []
            }
            return playlist.songs.map(songItem)

        case .songLength(let minSeconds, let maxSeconds):
            return allSongs.filter { song in
                guard let duration = seconds(of: song) else { return false }
                if let minSeconds, duration < minSeconds { return false }
                if let maxSeconds, duration > maxSeconds { return false }
                return true
            }
            .map(songItem)

        case .decade(let start):
            return allSongs.filter { song in
                guard let year = song.releaseYear else { return false }
                return year >= start && year < start + 10
            }
            .map(songItem)

        case .throwbacks:
            let cutoff = calendar.component(.year, from: now) - 8
            return allSongs.filter { song in
                guard let year = song.releaseYear else { return false }
                return year <= cutoff
            }
            .map(songItem)

        case .timeOfDay(let part):
            let hours: Set<Int>
            switch part {
            case .morning: hours = Set(5..<12)
            case .afternoon: hours = Set(12..<17)
            case .evening: hours = Set(17..<22)
            case .lateNight: hours = Set([22, 23, 0, 1, 2, 3, 4])
            }
            return historySongs { record in
                hours.contains(calendar.component(.hour, from: record.playedAt))
            }
            .map { songItem($0.song) }

        case .weekendListening:
            return historySongs { calendar.isDateInWeekend($0.playedAt) }.map { songItem($0.song) }

        case .weekdayListening:
            return historySongs { !calendar.isDateInWeekend($0.playedAt) }.map { songItem($0.song) }

        case .summerListening:
            let months: Set<Int> = [6, 7, 8]
            return historySongs { months.contains(calendar.component(.month, from: $0.playedAt)) }
                .map { songItem($0.song) }

        case .winterListening:
            let months: Set<Int> = [12, 1, 2]
            return historySongs { months.contains(calendar.component(.month, from: $0.playedAt)) }
                .map { songItem($0.song) }

        case .likedNeverPlayed:
            return inputs.liked
                .filter { (playsByVideoId[$0.videoId] ?? []).isEmpty }
                .map(songItem)

        case .playedBackToBack:
            // A song the listener started again straight after it ended, read
            // from consecutive plays of the same recording.
            var replays: [Song] = []
            var previousVideoId: String?
            for record in inputs.history.sorted(by: { $0.playedAt < $1.playedAt }) {
                if record.song.videoId == previousVideoId,
                   let song = songsByVideoId[record.song.videoId],
                   !replays.contains(where: { $0.videoId == song.videoId }) {
                    replays.insert(song, at: 0)
                }
                previousVideoId = record.song.videoId
            }
            return replays.map(songItem)

        case .completedAlbums:
            return albumGroups(fromSongs: allSongs).compactMap { group in
                guard group.songs.count >= 3 else { return nil }
                let played = group.songs.filter { playsByVideoId[$0.videoId]?.isEmpty == false }.count
                guard played == group.songs.count else { return nil }
                return albumTile(for: group)
            }

        case .albumPlayedOnce:
            return albumGroups(fromSongs: allSongs).compactMap { group in
                guard group.songs.count >= 3 else { return nil }
                let played = group.songs.filter { playsByVideoId[$0.videoId]?.isEmpty == false }.count
                guard played == 1 else { return nil }
                return albumTile(for: group)
            }

        case .titleKeyword(let keywords):
            let wanted = Set(keywords.map { $0.lowercased() })
            return allSongs.filter { !titleTokens($0.title).isDisjoint(with: wanted) }.map(songItem)

        case .yearlyRecap(let offset):
            let year = calendar.component(.year, from: now) - offset
            var counts: [String: Int] = [:]
            for record in inputs.history where calendar.component(.year, from: record.playedAt) == year {
                counts[record.song.videoId, default: 0] += 1
            }
            return counts
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .compactMap { songsByVideoId[$0.key] }
                .map(songItem)

        case .discovered(let days):
            let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
            return firstPlayDates()
                .filter { $0.value >= cutoff }
                .sorted { $0.value > $1.value }
                .compactMap { songsByVideoId[$0.key] }
                .map(songItem)

        case .albumOpeners:
            return allSongs.filter { $0.trackNumber == 1 }.map(songItem)

        case .artistSongs(let name, let kind):
            return artistSongs(named: name, kind: kind)

        case .genre(let genre):
            let lowered = genre.lowercased()
            return allSongs.filter { $0.genre?.lowercased() == lowered }.map(songItem)
        }
    }

    // MARK: Artist scoped

    private func artistSongs(named name: String, kind: HomeFeedArtistRecipe) -> [ShelfItem] {
        let lowered = name.lowercased()

        func isSongByArtist(_ song: Song) -> Bool {
            song.artist.lowercased() == lowered
                || song.artist.lowercased().contains(lowered)
                || topArtistBrowseIds[lowered].map { song.artistId == $0 } == true
        }
        func isItemByArtist(_ item: ShelfItem) -> Bool {
            artistName(fromSubtitle: item.subtitle).lowercased() == lowered
        }

        switch kind {
        case .essentials:
            let owned = allSongs.filter(isSongByArtist)
            if owned.count >= 3 { return songsOrderedByPlays(owned).map(songItem) }
            return remoteSongs.filter(isItemByArtist)

        case .deepCuts:
            return allSongs
                .filter { isSongByArtist($0) && (playsByVideoId[$0.videoId]?.count ?? 0) <= 2 }
                .map(songItem)

        case .newFrom:
            let catalogue = remoteSongs.filter(isItemByArtist)
            let albums = remoteAlbums.filter(isItemByArtist)
            return catalogue + albums

        case .moreLike, .fansOf, .becauseYouLiked, .similarTo:
            let neighbours = coListenedArtists(for: [lowered], limit: 6)
                .filter { $0.lowercased() != lowered }
            guard !neighbours.isEmpty else { return [] }
            let neighbourSet = Set(neighbours.map { $0.lowercased() })
            let owned = allSongs.filter { neighbourSet.contains($0.artist.lowercased()) }
            if !owned.isEmpty { return songsOrderedByPlays(owned).map(songItem) }
            return remoteSongs.filter { item in
                neighbourSet.contains(artistName(fromSubtitle: item.subtitle).lowercased())
            }
        }
    }

    /// Artists played in the same listening sessions as the given artists. A
    /// session is a run of plays less than 45 minutes apart, so this similarity
    /// signal always comes from the listener's own history.
    private func coListenedArtists(for names: [String], limit: Int) -> [String] {
        let seeds = Set(names.map { $0.lowercased() })
        guard !seeds.isEmpty else { return [] }
        let ordered = inputs.history.sorted { $0.playedAt < $1.playedAt }

        var counts: [String: Int] = [:]
        var display: [String: String] = [:]
        var index = 0
        while index < ordered.count {
            let windowStart = ordered[index].playedAt
            var end = index
            while end + 1 < ordered.count,
                  ordered[end + 1].playedAt.timeIntervalSince(windowStart) <= 45 * 60 {
                end += 1
            }
            let session = ordered[index...end]
            if session.contains(where: { seeds.contains($0.song.artist.lowercased()) }) {
                for record in session {
                    let key = record.song.artist.lowercased()
                    guard !seeds.contains(key) else { continue }
                    counts[key, default: 0] += 1
                    display[key] = record.song.artist
                }
            }
            index = end + 1
        }

        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .compactMap { display[$0.key] }
    }

    // MARK: Helpers

    private var daySeed: Int {
        calendar.ordinality(of: .day, in: .year, for: now) ?? 1
    }

    private func seededShuffle(_ songs: [Song], seed: Int) -> [Song] {
        guard songs.count > 1 else { return songs }
        var generator = SplitMix64(seed: UInt64(truncatingIfNeeded: seed &* 2_654_435_761))
        var copy = songs
        copy.shuffle(using: &generator)
        return copy
    }

    private func songsOrderedByPlays(_ songs: [Song]) -> [Song] {
        songs.sorted { left, right in
            let leftCount = playsByVideoId[left.videoId]?.count ?? 0
            let rightCount = playsByVideoId[right.videoId]?.count ?? 0
            if leftCount == rightCount {
                return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
            }
            return leftCount > rightCount
        }
    }

    private func songsWithMinimumPlays(_ minimum: Int, withinDays days: Int) -> [ShelfItem] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var counts: [String: Int] = [:]
        for record in inputs.history where record.playedAt >= cutoff {
            counts[record.song.videoId, default: 0] += 1
        }
        return counts
            .filter { $0.value >= minimum }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .compactMap { songsByVideoId[$0.key] }
            .map(songItem)
    }

    private func songsByArtists<Names: Sequence<String>>(_ names: Names) -> [Song] {
        let lowered = Set(names.map { $0.lowercased() })
        guard !lowered.isEmpty else { return [] }
        return songsOrderedByPlays(allSongs.filter { lowered.contains($0.artist.lowercased()) })
    }

    private func albumContinuation(almostFinished: Bool) -> [ShelfItem] {
        albumGroups(fromSongs: allSongs).compactMap { group in
            guard group.songs.count >= 3 else { return nil }
            let played = group.songs.filter { playsByVideoId[$0.videoId]?.isEmpty == false }.count
            guard played > 0 else { return nil }
            let fraction = Double(played) / Double(group.songs.count)
            let matches = almostFinished ? (fraction >= 0.5 && fraction < 1) : (fraction > 0 && fraction < 0.5)
            guard matches else { return nil }
            return albumTile(for: group)
        }
    }

    private func albumTiles(fromSongs songs: [Song]) -> [ShelfItem] {
        albumGroups(fromSongs: songs).compactMap { albumTile(for: $0) }
    }

    /// Albums the listener actually owns, grouped by catalogue id when a song
    /// carries one and by name + artist otherwise, so a library of catalogue
    /// songs without album ids still produces real album shelves.
    private func albumGroups(fromSongs songs: [Song]) -> [AlbumGroup] {
        var groups: [String: AlbumGroup] = [:]
        var order: [String] = []
        for song in songs {
            let albumName = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard song.albumId != nil || (albumName?.isEmpty == false) else { continue }
            let key = song.albumId ?? "lib:\(song.artist.lowercased())|\(albumName?.lowercased() ?? "")"
            if var existing = groups[key] {
                existing.songs.append(song)
                if existing.name == nil { existing.name = albumName }
                groups[key] = existing
            } else {
                groups[key] = AlbumGroup(
                    albumId: song.albumId,
                    name: albumName,
                    artist: song.artist,
                    songs: [song]
                )
                order.append(key)
            }
        }
        return order.compactMap { groups[$0] }
    }

    /// A tile that reads as an album is only produced when it really opens
    /// that album (a browsable album id exists). Otherwise the tile is the
    /// track itself with the album as its subtitle, so nothing labelled as an
    /// album can lead anywhere other than the album.
    private func albumTile(for group: AlbumGroup) -> ShelfItem? {
        let ranked = songsOrderedByPlays(group.songs)
        let albumId = group.albumId.flatMap { BrowseType.of($0) == .album ? $0 : nil }
        let albumName = (group.name ?? albumId.flatMap { remoteAlbumNames[$0] })?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let albumId {
            guard let albumName, !albumName.isEmpty, let representative = ranked.first else { return nil }
            return ShelfItem(
                title: albumName,
                subtitle: group.artist,
                thumbnailUrl: representative.thumbnailUrl,
                videoId: nil,
                browseId: albumId
            )
        }

        // No browsable album: show the track, album as the subtitle. Skip
        // songs the feed already showed.
        guard let albumName, !albumName.isEmpty,
              let representative = ranked.first(where: { !usedVideoIds.contains($0.videoId) }) else {
            return nil
        }
        return ShelfItem(
            title: representative.title,
            subtitle: albumName,
            thumbnailUrl: representative.thumbnailUrl,
            videoId: representative.videoId,
            browseId: nil
        )
    }

    /// Releases only: album-type catalogue rows from shelves whose title names
    /// new music. Playlist and song rows from the same shelf are ignored, so the
    /// section really is albums, EPs and singles.
    private func catalogueReleases(type: HomeFeedReleaseType, shelfKeywords: [String]) -> [ShelfItem] {
        let keywords = shelfKeywords.map { $0.lowercased() }
        var releases: [ShelfItem] = []
        var seen = Set<String>()
        for shelf in inputs.remoteShelves {
            let title = shelf.title.lowercased()
            guard keywords.contains(where: { title.contains($0) }) else { continue }
            for item in shelf.items {
                guard let browseId = item.browseId, BrowseType.of(browseId) == .album else { continue }
                guard seen.insert(item.id).inserted else { continue }
                releases.append(item)
            }
        }
        guard type != .any else { return releases }
        return releases.filter { releaseType(of: $0) == type }
    }

    /// Albums, EPs and singles interleaved by the release type each catalogue
    /// row declares, so singles are no longer dropped from the shelf.
    private func popularReleases() -> [ShelfItem] {
        let albums = remoteAlbums.filter { releaseType(of: $0) != .single }
        let singles = remoteAlbums.filter { releaseType(of: $0) == .single }
        if albums.isEmpty && singles.isEmpty {
            return albumTiles(fromSongs: songsOrderedByPlays(allSongs))
        }
        var out: [ShelfItem] = []
        var albumIndex = 0
        var singleIndex = 0
        while out.count < 40, albumIndex < albums.count || singleIndex < singles.count {
            if albumIndex < albums.count {
                out.append(albums[albumIndex])
                albumIndex += 1
            }
            if singleIndex < singles.count {
                out.append(singles[singleIndex])
                singleIndex += 1
            }
        }
        return out
    }

    private func releaseType(of item: ShelfItem) -> HomeFeedReleaseType {
        let first = item.subtitle
            .components(separatedBy: " • ")
            .first?
            .trimmingCharacters(in: .whitespaces)
            .lowercased() ?? ""
        switch first {
        case "single": return .single
        case "ep": return .ep
        case "album": return .album
        default: return .any
        }
    }

    /// Whole words only, so "live" does not match "alive" and "remix" does not
    /// match "premixed".
    private func titleTokens(_ title: String) -> Set<String> {
        var tokens = Set<String>()
        var current = ""
        for character in title.lowercased() {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                tokens.insert(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.insert(current) }
        return tokens
    }

    private func artistTile(named name: String) -> ShelfItem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let saved = inputs.savedArtists.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return ShelfItem(
                title: saved.name,
                subtitle: "Artist",
                thumbnailUrl: saved.thumbnailUrl,
                videoId: nil,
                browseId: saved.browseId
            )
        }
        if let remote = remoteArtists.first(where: { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return remote
        }
        guard let browseId = topArtistBrowseIds[trimmed.lowercased()] else { return nil }
        let thumbnail = allSongs.first { $0.artist.caseInsensitiveCompare(trimmed) == .orderedSame }?.thumbnailUrl
        return ShelfItem(title: trimmed, subtitle: "Artist", thumbnailUrl: thumbnail, videoId: nil, browseId: browseId)
    }

    private func remoteItems(matchingShelfKeywords keywords: [String]) -> [ShelfItem] {
        let lowered = keywords.map { $0.lowercased() }
        var out: [ShelfItem] = []
        for shelf in inputs.remoteShelves {
            let title = shelf.title.lowercased()
            guard lowered.contains(where: { title.contains($0) }) else { continue }
            out.append(contentsOf: shelf.items)
        }
        return out
    }

    private func historySongs(_ predicate: (PlayRecord) -> Bool) -> [PlayRecord] {
        inputs.history.filter(predicate).sorted { $0.playedAt > $1.playedAt }
    }

    private func firstPlayDates() -> [String: Date] {
        var firsts: [String: Date] = [:]
        for record in inputs.history {
            if let existing = firsts[record.song.videoId], existing <= record.playedAt { continue }
            firsts[record.song.videoId] = record.playedAt
        }
        return firsts
    }

    private func seconds(of song: Song) -> Int? {
        guard let text = song.durationText else { return nil }
        let parts = text.split(separator: ":")
        if parts.count == 2,
           let minutes = Int(parts[0]),
           let seconds = Int(parts[1]) {
            return minutes * 60 + seconds
        }
        if parts.count == 3,
           let hours = Int(parts[0]),
           let minutes = Int(parts[1]),
           let seconds = Int(parts[2]) {
            return hours * 3600 + minutes * 60 + seconds
        }
        return nil
    }

    private func artistName(fromSubtitle subtitle: String) -> String {
        InnertubeParser.artistFromSubtitle(subtitle)
    }

    private func songItem(_ song: Song) -> ShelfItem {
        ShelfItem(
            title: song.title,
            subtitle: song.artist,
            thumbnailUrl: song.thumbnailUrl,
            videoId: song.videoId,
            browseId: nil,
            explicit: song.isExplicit == true
        )
    }

}

// MARK: - Deterministic shuffle

private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
