import Foundation
import Testing
@testable import OpenTuneCore

/// Guard behaviour of `LibraryStore.reorderPlaylist` / `setPlaylistSongs` —
/// the persistence contract the Edit Playlist sheet relies on: reorders must
/// submit a complete array with the same song set and count, and Save commits
/// deletions through `setPlaylistSongs` instead.
private func playlistTestDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("library-playlist-tests-\(UUID().uuidString)", isDirectory: true)
}

private func playlistTestSong(_ id: String) -> Song {
    Song(videoId: id, title: "Title \(id)", artist: "Artist", durationText: "3:20")
}

private func playlistTestSongs(_ store: LibraryStore, _ id: String) -> [Song] {
    store.snapshot().playlists.first(where: { $0.id == id })?.songs ?? []
}

@Test func reorderPlaylistAppliesSameSetSameCount() {
    let store = LibraryStore(directory: playlistTestDirectory())
    let songs = [playlistTestSong("a"), playlistTestSong("b"), playlistTestSong("c")]
    let id = store.createPlaylist("Test", description: nil, songs: songs, folderId: nil)

    store.reorderPlaylist(id, [songs[2], songs[0], songs[1]])

    #expect(playlistTestSongs(store, id).map(\.videoId) == ["c", "a", "b"])
}

@Test func reorderPlaylistIgnoresDifferentSet() {
    let store = LibraryStore(directory: playlistTestDirectory())
    let songs = [playlistTestSong("a"), playlistTestSong("b"), playlistTestSong("c")]
    let id = store.createPlaylist("Test", description: nil, songs: songs, folderId: nil)

    store.reorderPlaylist(id, [songs[0], songs[1], playlistTestSong("d")])

    #expect(playlistTestSongs(store, id).map(\.videoId) == ["a", "b", "c"])
}

@Test func reorderPlaylistIgnoresDifferentCount() {
    let store = LibraryStore(directory: playlistTestDirectory())
    let songs = [playlistTestSong("a"), playlistTestSong("b"), playlistTestSong("c")]
    let id = store.createPlaylist("Test", description: nil, songs: songs, folderId: nil)

    store.reorderPlaylist(id, [songs[0], songs[1]])

    #expect(playlistTestSongs(store, id).map(\.videoId) == ["a", "b", "c"])
}

@Test func reorderPlaylistPreservesDuplicateOccurrences() {
    let store = LibraryStore(directory: playlistTestDirectory())
    let a = playlistTestSong("a")
    let b = playlistTestSong("b")
    let id = store.createPlaylist("Test", description: nil, songs: [a, b, a], folderId: nil)

    store.reorderPlaylist(id, [a, a, b])

    let result = playlistTestSongs(store, id).map(\.videoId)
    #expect(result == ["a", "a", "b"])
    #expect(result.count == 3)
}

@Test func setPlaylistSongsReplacesWithDeletes() {
    let store = LibraryStore(directory: playlistTestDirectory())
    let songs = [playlistTestSong("a"), playlistTestSong("b"), playlistTestSong("c")]
    let id = store.createPlaylist("Test", description: nil, songs: songs, folderId: nil)

    store.setPlaylistSongs(id, [songs[1]])

    #expect(playlistTestSongs(store, id).map(\.videoId) == ["b"])
}



@Test func playlistPinStatePersistsAndLegacyPlaylistsDefaultToUnpinned() throws {
    let directory = playlistTestDirectory()
    let store = LibraryStore(directory: directory)
    let id = store.createPlaylist("Pinned", at: Date(timeIntervalSince1970: 1_700_000_000))

    #expect(store.playlists.first(where: { $0.id == id })?.isPinned == false)
    store.setPlaylistPinned(id, isPinned: true)
    #expect(store.playlists.first(where: { $0.id == id })?.isPinned == true)

    let legacy = Data(#"{"id":"old","name":"Old","songs":[],"createdAt":0}"#.utf8)
    let decoded = try JSONDecoder().decode(LocalPlaylist.self, from: legacy)
    #expect(decoded.isPinned == false)
}

@Test func savedSongsPersistIndependentlyAndAppearInTheLibrary() {
    let directory = playlistTestDirectory()
    let store = LibraryStore(directory: directory)
    let song = playlistTestSong("saved-song")

    #expect(store.toggleSavedSong(song))
    #expect(store.savedSongs.map(\.videoId) == [song.videoId])
    #expect(store.liked.isEmpty)
    #expect(store.allLibrarySongs().map(\.videoId) == [song.videoId])
    store.flushSync()

    let restored = LibraryStore(directory: directory)
    #expect(restored.savedSongs.map(\.videoId) == [song.videoId])
    #expect(restored.liked.isEmpty)
    #expect(restored.allLibrarySongs().map(\.videoId) == [song.videoId])

    #expect(!restored.toggleSavedSong(song))
    #expect(restored.savedSongs.isEmpty)
    #expect(restored.allLibrarySongs().isEmpty)
}
