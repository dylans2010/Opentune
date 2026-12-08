import Foundation
import OpenTuneCore

struct LyricsSearchProvider: SearchProvider {
    let id: SearchSourceID = .lyrics
    let capabilities: SearchProviderCapabilities = [.lyrics, .offline]
    let requiresNetwork = false

    private let engine: LyricsSearchEngine

    init(engine: LyricsSearchEngine) {
        self.engine = engine
    }

    func search(_ request: SearchProviderRequest) async throws -> SearchProviderPage {
        guard request.wantsLyrics, !request.query.isEmpty else { return .empty }
        let candidates = await engine.search(request.query, limit: max(request.limit, 1))
        try Task.checkCancellation()
        return SearchProviderPage(candidates: candidates, continuation: nil)
    }
}
