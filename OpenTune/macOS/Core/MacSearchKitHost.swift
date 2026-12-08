import Combine
import Foundation
import OpenTuneCore

@MainActor
enum MacSearchKitHost {
    private static var libraryObserver: AnyCancellable?
    private static var notifiedRevision = -1

    static func start(library: MacLibrary) {
        guard libraryObserver == nil else { return }
        notifiedRevision = library.revision

        SearchKit.shared.setLibrarySnapshotProvider { [weak library] in
            guard let library else { return .empty }
            return SearchLibrarySnapshot(
                revision: library.revision,
                songs: library.allLibrarySongs,
                playlists: library.playlists,
                savedCollections: library.savedCollections,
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

        libraryObserver = library.objectWillChange.sink { [weak library] _ in
            guard let library, library.revision != notifiedRevision else { return }
            notifiedRevision = library.revision
            SearchKit.shared.libraryDidChange()
        }
    }
}
