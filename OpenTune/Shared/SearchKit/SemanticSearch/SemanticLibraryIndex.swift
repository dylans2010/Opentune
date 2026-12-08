import Foundation
import OpenTuneCore
import os

struct SemanticLibraryIndex: Sendable {
    struct Entry: Sendable {
        var genreText: String
        var titleText: String
        var albumText: String
        var artists: [String]
    }

    private static let cancellationStride = 512

    var revision: Int
    var songs: [Song]
    var entries: [Entry]

    static func entries(for songs: [Song]) -> [Entry]? {
        var keys: [String: String] = [:]
        var components: [String: [String]] = [:]
        var entries: [Entry] = []
        entries.reserveCapacity(songs.count)

        func padded(_ text: String?) -> String {
            guard let text, !text.isEmpty else { return " " }
            if let cached = keys[text] { return cached }
            let value = SemanticMetadataMatcher.padded(text)
            keys[text] = value
            return value
        }

        for (index, song) in songs.enumerated() {
            if index % cancellationStride == 0, Task.isCancelled { return nil }
            let artists: [String]
            if let cached = components[song.artist] {
                artists = cached
            } else {
                artists = SearchText.artistComponents(song.artist)
                components[song.artist] = artists
            }
            entries.append(Entry(
                genreText: padded(song.genre), titleText: SemanticMetadataMatcher.padded(song.title),
                albumText: padded(song.albumName), artists: artists
            ))
        }
        return entries
    }

    func filtered(_ isIncluded: (Song) -> Bool) -> SemanticLibraryIndex {
        var result = SemanticLibraryIndex(revision: revision, songs: [], entries: [])
        for (index, song) in songs.enumerated() where isIncluded(song) {
            result.songs.append(song)
            result.entries.append(entries[index])
        }
        return result
    }
}

final class SemanticLibraryIndexCache: Sendable {
    static let shared = SemanticLibraryIndexCache()

    private let state = OSAllocatedUnfairLock<SemanticLibraryIndex?>(initialState: nil)

    func index(for library: SearchLibrarySnapshot, scope: SearchScopeHint) -> SemanticLibraryIndex? {
        if scope == .recentlyPlayed {
            guard let entries = SemanticLibraryIndex.entries(for: library.recentlyPlayed) else { return nil }
            return SemanticLibraryIndex(revision: library.revision, songs: library.recentlyPlayed, entries: entries)
        }
        guard let full = fullIndex(for: library) else { return nil }
        switch scope {
        case .everything, .library, .recentlyPlayed: return full
        case .downloads: return full.filtered { library.downloadedIDs.contains($0.videoId) }
        case .liked: return full.filtered { library.likedIDs.contains($0.videoId) }
        }
    }

    func invalidate() {
        state.withLock { $0 = nil }
    }

    private func fullIndex(for library: SearchLibrarySnapshot) -> SemanticLibraryIndex? {
        let cached = state.withLock { $0 }
        if let cached, cached.revision == library.revision, cached.songs.count == library.songs.count { return cached }
        guard let entries = SemanticLibraryIndex.entries(for: library.songs) else { return nil }
        let index = SemanticLibraryIndex(revision: library.revision, songs: library.songs, entries: entries)
        state.withLock { $0 = index }
        return index
    }
}
