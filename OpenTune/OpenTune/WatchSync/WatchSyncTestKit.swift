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

    /// Deterministic synthetic songs. No network, no provider, fixed ids.
    static func makeSongs(count: Int = songCount, prefix: String = songIDPrefix) -> [Song] {
        (1...max(1, count)).map { index in
            let number = String(format: "%03d", index)
            return Song(
                videoId: "\(prefix)\(number)",
                title: "Watch Sync Test Song \(number)",
                artist: "Listenify Test Artist",
                thumbnailUrl: nil,
                durationText: "3:00",
                albumName: "Watch Sync Test Album",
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
