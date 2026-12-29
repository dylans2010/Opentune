#if DEBUG
import Foundation
import OpenTuneCore

/// DEBUG-only fixture system for Watch Sync integration validation. It inserts
/// deterministic, synthetic songs through the real Listenify `Library` so the
/// normal snapshot builder, validation, transport and watch import state
/// machine are exercised without any test-only shortcut in the sync path.
@MainActor
enum WatchSyncTestKit {
    static let playlistName = "Watch Sync Integration Test"
    static let overlapPlaylistName = "Watch Sync Overlap Test"
    static let benchmarkPlaylistPrefix = "Watch Sync Benchmark"
    static let songCount = 25
    static let overlapCount = 10
    static let songIDPrefix = "watchsync-test-"
    static let favoriteCount = 5
    static let recentCount = 3

    /// Deterministic pseudo-random token (SplitMix64) used to model the entropy
    /// of a real music library so snapshot compression behaves realistically.
    static func token(_ seed: Int, length: Int) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var state = UInt64(truncatingIfNeeded: seed) &* 0x9E3779B97F4A7C15 &+ 0xD1B54A32D192ED03
        var out = ""
        out.reserveCapacity(length)
        for _ in 0..<length {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            out.append(alphabet[Int(z % 64)])
        }
        return out
    }

    /// Deterministic synthetic songs. No network, no provider, fixed ids.
    /// `variedMetadata` adds per-song pseudo-random text to model a real library.
    static func makeSongs(count: Int = songCount, prefix: String = songIDPrefix, variedMetadata: Bool = false) -> [Song] {
        (1...max(1, count)).map { index in
            let number = String(format: "%03d", index)
            let title = variedMetadata ? "Watch Sync Test Song \(token(index, length: 48))" : "Watch Sync Test Song \(number)"
            let artist = variedMetadata ? "Test Artist \(token(index &+ 1_000_000, length: 20))" : "Listenify Test Artist"
            let album = variedMetadata ? "Test Album \(token(index &+ 2_000_000, length: 20))" : "Watch Sync Test Album"
            return Song(
                videoId: "\(prefix)\(number)",
                title: title,
                artist: artist,
                thumbnailUrl: nil,
                durationText: "3:00",
                albumName: album,
                isExplicit: false,
                localFileName: "watchsync-fixture-\(number).m4a",
                genre: "Test"
            )
        }
    }

    /// Inserts the fixture playlist, an overlapping second playlist, favourites
    /// and recent plays into the real library. Returns the song count.
    @discardableResult
    static func insertFixture(into library: Library, songCount: Int = WatchSyncTestKit.songCount) -> Int {
        removeFixture(from: library, songCount: songCount)
        let songs = makeSongs(count: songCount)
        _ = library.createPlaylist(
            playlistName,
            description: "Deterministic 25-song fixture created by WatchSyncTestKit (DEBUG).",
            songs: songs
        )
        _ = library.createPlaylist(
            overlapPlaylistName,
            description: "Overlapping fixture playlist (DEBUG).",
            songs: Array(songs.prefix(min(overlapCount, songs.count)))
        )
        for song in songs.prefix(min(favoriteCount, songs.count)) where !library.isLiked(song) {
            library.toggleLike(song)
        }
        for song in songs.prefix(min(recentCount, songs.count)) {
            library.recordPlay(song)
        }
        let stored = library.playlist(named: playlistName)?.songs.count ?? 0
        NSLog("WSE_TESTKIT inserted=\(stored) playlists=\(library.playlists.count)")
        return stored
    }

    /// Removes the fixture playlists and their favourites.
    static func removeFixture(from library: Library, songCount: Int = WatchSyncTestKit.songCount) {
        let songs = makeSongs(count: songCount)
        for playlist in library.playlists where playlist.name == playlistName || playlist.name == overlapPlaylistName {
            library.deletePlaylist(playlist.id)
        }
        let liked = songs.filter { library.isLiked($0) }
        if !liked.isEmpty { library.unlike(liked) }
        for playlist in library.playlists where playlist.name.hasPrefix(benchmarkPlaylistPrefix) {
            library.deletePlaylist(playlist.id)
        }
    }

    /// Large multi-playlist fixture for transfer stress runs. `songCount` unique
    /// songs are split over `playlistCount` overlapping playlists so the sync
    /// path carries several playlists at once.
    @discardableResult
    static func insertBigFixture(into library: Library, songCount: Int, playlistCount: Int = 4) -> Int {
        removeFixture(from: library, songCount: WatchSyncTestKit.songCount)
        let songs = makeSongs(count: songCount, prefix: "watchsync-big-", variedMetadata: true)
        _ = library.createPlaylist(playlistName, description: "Large fixture playlist (DEBUG).", songs: songs)
        let count = max(2, playlistCount)
        let chunk = max(1, songCount / count)
        for index in 0..<(count - 1) {
            let start = index * chunk
            let end = min(songCount, start + chunk + min(20, songCount))
            guard start < songCount else { break }
            _ = library.createPlaylist(
                "\(overlapPlaylistName) \(index + 1)",
                description: "Large fixture overlapping playlist (DEBUG).",
                songs: Array(songs[start..<end])
            )
        }
        for song in songs.prefix(min(favoriteCount * 4, songs.count)) where !library.isLiked(song) {
            library.toggleLike(song)
        }
        for song in songs.prefix(min(recentCount * 3, songs.count)) {
            library.recordPlay(song)
        }
        let stored = library.playlist(named: playlistName)?.songs.count ?? 0
        NSLog("WSE_TESTKIT big inserted=\(stored) playlists=\(library.playlists.count)")
        return stored
    }

    /// Real artists whose real songs are fetched from live music catalogues for
    /// real-data watch sync tests. No synthetic titles, artists, albums or ids.
    static let realArtists = ["Drake", "The Weeknd", "Kendrick Lamar", "Travis Scott", "Rihanna", "Future"]

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrack]
    }

    private struct ITunesTrack: Decodable {
        let trackName: String
        let artistName: String
        let collectionName: String?
        let trackId: Int64
        let trackTimeMillis: Int?
        let artworkUrl100: String?
        let primaryGenreName: String?
    }

    /// Real songs from Apple's public iTunes Search catalogue, used when the
    /// app's YouTube Music catalogue search is unavailable (rate limited).
    @MainActor
    private static func fetchITunesSongs(artist: String, limit: Int, excluding seen: inout Set<String>) async -> [Song] {
        guard limit > 0,
              let encoded = artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?term=\(encoded)&entity=song&limit=200&country=US") else { return [] }
        do {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
            var out: [Song] = []
            for track in response.results where track.artistName.localizedCaseInsensitiveContains(artist) {
                let id = "itunes-\(track.trackId)"
                guard seen.insert(id).inserted else { continue }
                let seconds = max(0, (track.trackTimeMillis ?? 0) / 1000)
                out.append(Song(
                    videoId: id,
                    title: track.trackName,
                    artist: track.artistName,
                    thumbnailUrl: track.artworkUrl100,
                    durationText: String(format: "%d:%02d", seconds / 60, seconds % 60),
                    albumName: track.collectionName,
                    genre: track.primaryGenreName
                ))
                if out.count >= limit { break }
            }
            return out
        } catch {
            NSLog("WSE_TESTKIT iTunes search failed artist=\(artist) error=\(error.localizedDescription)")
            return []
        }
    }

    /// Fetches real songs for each artist: first from the app's own catalogue
    /// search (`MusicCatalogSearch`), then from Apple's iTunes Search when that
    /// is unavailable. Adds one playlist per artist to the real library.
    @MainActor
    @discardableResult
    static func insertRealPlaylists(into library: Library, artists: [String] = realArtists, perArtist: Int = 25) async -> (songs: Int, playlists: Int) {
        var totalSongs = 0
        var playlistCount = 0
        var catalogueAvailable = true
        for artist in artists {
            var songs: [Song] = []
            var seen = Set<String>()
            if catalogueAvailable {
                do {
                    var page = try await MusicCatalogSearch.shared.page("\(artist) songs", params: MusicCatalogSearch.songsParams, retry: .quick)
                    var pageCount = 0
                    while songs.count < perArtist, pageCount < 2 {
                        for song in MusicCatalogSearch.songs(from: page.results) where song.artist.localizedCaseInsensitiveContains(artist) {
                            if seen.insert(song.videoId).inserted { songs.append(song) }
                            if songs.count >= perArtist { break }
                        }
                        guard songs.count < perArtist, let token = page.continuation else { break }
                        page = try await MusicCatalogSearch.shared.more(token, retry: .quick)
                        pageCount += 1
                    }
                } catch {
                    catalogueAvailable = false
                    NSLog("WSE_TESTKIT catalogue search unavailable at artist=\(artist) error=\(String(describing: error)); using iTunes Search")
                }
            }
            let fromCatalogue = songs.count
            if songs.count < perArtist {
                let extra = await fetchITunesSongs(artist: artist, limit: perArtist - songs.count, excluding: &seen)
                songs.append(contentsOf: extra)
            }
            guard !songs.isEmpty else { continue }
            let picked = Array(songs.prefix(perArtist))
            _ = library.createPlaylist(
                artist,
                description: "Real songs by \(artist) for watch sync validation.",
                songs: picked
            )
            totalSongs += picked.count
            playlistCount += 1
            NSLog("WSE_TESTKIT real artist=\(artist) songs=\(picked.count) catalogue=\(fromCatalogue) itunes=\(picked.count - min(fromCatalogue, picked.count))")
        }
        NSLog("WSE_TESTKIT real total songs=\(totalSongs) playlists=\(playlistCount)")
        return (totalSongs, playlistCount)
    }

    /// Larger synthetic libraries for benchmark runs.
    @discardableResult
    static func insertBenchmarkLibrary(into library: Library, count: Int) -> Int {
        let name = "\(benchmarkPlaylistPrefix) \(count)"
        for playlist in library.playlists where playlist.name == name {
            library.deletePlaylist(playlist.id)
        }
        let songs = makeSongs(count: count, prefix: "watchsync-bench-\(count)-")
        _ = library.createPlaylist(name, description: "Benchmark fixture (DEBUG).", songs: songs)
        NSLog("WSE_TESTKIT benchmark=\(count) inserted=\(songs.count)")
        return songs.count
    }

    /// Exports fixture counts for validation logs. Never includes user data.
    static func exportCounts(from library: Library) -> String {
        let fixture = library.playlist(named: playlistName)?.songs.count ?? 0
        let overlap = library.playlist(named: overlapPlaylistName)?.songs.count ?? 0
        return "fixture=\(fixture) overlap=\(overlap) playlists=\(library.playlists.count) liked=\(library.likedIds.count)"
    }
}

private extension Library {
    func playlist(named name: String) -> LocalPlaylist? {
        playlists.first { $0.name == name }
    }
}
#endif
