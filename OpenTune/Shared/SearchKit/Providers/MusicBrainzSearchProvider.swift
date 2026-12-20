import Foundation
import OpenTuneCore

#if os(iOS)

struct MusicBrainzSearchProvider: SearchProvider {
    let id: SearchSourceID = .musicBrainz
    let capabilities: SearchProviderCapabilities = [.metadata]
    let requiresNetwork = true

    func search(_ request: SearchProviderRequest) async throws -> SearchProviderPage {
        let text = request.trimmedRemoteText
        guard text.count >= 2 else { return .empty }
        let engine = await MainActor.run { MusicBrainzRuntime.shared.engine }
        guard let engine else { return .empty }
        let matches = await engine.search.combined(text)
        let candidates = matches.prefix(max(request.limit, 1)).enumerated().map { index, match in
            SearchCandidate(entity: SearchEntity(musicBrainz: match), source: .musicBrainz, providerRank: index)
        }
        return SearchProviderPage(candidates: candidates, continuation: nil)
    }

    func loadMore(_ continuation: String, request: SearchProviderRequest) async throws -> SearchProviderPage {
        .empty
    }

    func suggestions(for input: String) async throws -> [String] {
        []
    }
}

extension SearchEntity {
    init(musicBrainz match: MusicBrainzEntityMatch) {
        let mbid = match.mbid ?? match.id
        var details = [match.entityType.title]
        if !match.subtitle.isEmpty { details.append(match.subtitle) }
        self.init(
            kind: .musicMetadata,
            id: "musicbrainz:\(match.entityType.rawValue):\(mbid)",
            providerIdentifier: mbid,
            title: match.title,
            artistName: "",
            albumName: nil,
            subtitle: details.joined(separator: " • "),
            artworkURL: match.artworkURL,
            isExplicit: false,
            durationMs: 0,
            releaseYear: nil,
            genre: nil,
            isrc: nil,
            payload: .musicBrainz(match)
        )
    }
}
#endif
