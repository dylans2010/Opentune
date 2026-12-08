import Foundation
import OpenTuneCore

struct LibrarySearchProvider: SearchProvider {
    let id: SearchSourceID = .library
    let capabilities: SearchProviderCapabilities = [.songs, .artists, .albums, .playlists, .offline]
    let requiresNetwork = false

    private let offline: OfflineSearchEngine
    private let library: SearchLibraryStore

    init(offline: OfflineSearchEngine, library: SearchLibraryStore) {
        self.offline = offline
        self.library = library
    }

    func search(_ request: SearchProviderRequest) async throws -> SearchProviderPage {
        guard !request.query.isEmpty else { return .empty }
        let candidates = await offline.search(
            request.query,
            intent: request.intent,
            category: request.category,
            library: library.current(),
            limit: max(request.limit, 1)
        )
        try Task.checkCancellation()
        return SearchProviderPage(candidates: candidates, continuation: nil)
    }
}
