import Combine
import Foundation
import OpenTuneCore

@MainActor
enum SearchKitHost {
    private static var started = false
    private static var cancellables: Set<AnyCancellable> = []

    static func start(library: Library, player: Player) {
        guard !started else { return }
        started = true

        SearchKit.shared.setLibrarySnapshotProvider { [weak library] in
            guard let library else { return .empty }
            return snapshot(of: library)
        }
        GlobalCacheManager.shared.register(SearchCacheStore.shared)
        GlobalCacheManager.shared.register(LyricsExplainer.shared)
        SearchPerformanceBridge.start(
            isAudioPlaying: { [weak player] in player?.isPlaying ?? false },
            reclaim: { aggressive in await SearchKit.shared.releaseMemory(aggressive: aggressive) }
        )

        player.$isPlaying
            .removeDuplicates()
            .dropFirst()
            .sink { _ in
                Task { @MainActor in SearchPerformanceBridge.audioPlaybackDidChange() }
            }
            .store(in: &cancellables)

        player.$lyrics
            .sink { [weak player] lyrics in
                guard let lyrics, let song = player?.current else { return }
                SearchKit.shared.noteLyrics(lyrics, translatedLines: nil, for: song)
            }
            .store(in: &cancellables)
    }

    static func libraryDidChange() {
        guard started else { return }
        SearchKit.shared.libraryDidChange()
    }

    private static func snapshot(of library: Library) -> SearchLibrarySnapshot {
        SearchLibrarySnapshot(
            revision: library.revision,
            songs: library.allLibrarySongs,
            playlists: library.playlists,
            savedCollections: library.saved,
            savedArtists: library.savedArtists.map {
                SearchSavedArtist(browseId: $0.browseId, name: $0.name, thumbnailUrl: $0.thumbnailUrl)
            },
            likedIDs: library.likedIds,
            downloadedIDs: library.downloadedIds,
            playCounts: library.playCounts,
            lastPlayed: library.lastPlayedDates,
            recentlyPlayed: library.recent
        )
    }
}
