import Foundation
import OpenTuneCore

struct CatalogSearchProvider: SearchProvider {
    static let songsParams = MusicCatalogSearch.songsParams
    static let albumsParams = "EgWKAQIYAWoMEA4QChADEAQQCRAF"
    static let artistsParams = "EgWKAQIgAWoMEA4QChADEAQQCRAF"
    static let playlistsParams = "EgeKAQQoAEABagwQDhAKEAMQBBAJEAU="

    let id: SearchSourceID = .catalog
    let capabilities: SearchProviderCapabilities = [.songs, .artists, .albums, .playlists, .suggestions, .pagination]
    let requiresNetwork = true

    static func params(for kind: SearchEntityKind) -> String? {
        switch kind {
        case .song: return songsParams
        case .album: return albumsParams
        case .artist: return artistsParams
        case .playlist: return playlistsParams
        case .radioStation, .musicMetadata: return nil
        }
    }

    func search(_ request: SearchProviderRequest) async throws -> SearchProviderPage {
        let text = request.trimmedRemoteText
        guard !text.isEmpty else { return .empty }
        do {
            if let kind = request.category.entityKind {
                guard let params = Self.params(for: kind) else { return .empty }
                return try await filteredSearch(text, kind: kind, params: params, limit: request.limit)
            }
            if let kind = request.intent.listKind, let params = Self.params(for: kind) {
                return try await combinedSearch(text, kind: kind, params: params)
            }
            if !request.query.isNaturalLanguage, request.query.contentTokens.count >= 3 {
                var page = try await combinedSearch(text, kind: .album, params: Self.albumsParams, listedFirst: false)
                page.continuation = nil
                return page
            }
            let results = try await MusicRepository.search(text, retry: .none, forceRefresh: false)
            return SearchProviderPage(candidates: Self.candidates(from: results, kind: nil, rankOffset: 0), continuation: nil)
        } catch {
            throw StructuredNetworkError.from(error)
        }
    }

    func loadMore(_ continuation: String, request: SearchProviderRequest) async throws -> SearchProviderPage {
        guard !continuation.isEmpty else { return .empty }
        do {
            let page = try await MusicRepository.moreSearch(continuation, retry: .none)
            let kind = request.category.entityKind ?? request.intent.listKind
            return SearchProviderPage(
                candidates: Self.candidates(from: page.results, kind: kind, rankOffset: max(request.limit, 0)),
                continuation: page.continuation
            )
        } catch {
            throw StructuredNetworkError.from(error)
        }
    }

    func suggestions(for input: String) async throws -> [String] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        do {
            return try await MusicRepository.suggestions(trimmed)
        } catch {
            throw StructuredNetworkError.from(error)
        }
    }

    private func filteredSearch(_ text: String, kind: SearchEntityKind, params: String, limit: Int) async throws -> SearchProviderPage {
        let page = try await MusicRepository.searchPage(text, params: params, retry: .none)
        let filtered = Self.candidates(from: page.results, kind: kind, rankOffset: 0)
        if !filtered.isEmpty {
            return SearchProviderPage(candidates: filtered, continuation: page.continuation)
        }
        try Task.checkCancellation()
        let general = try await MusicRepository.search(text, retry: .none, forceRefresh: false)
        let fallback = Self.candidates(from: general, kind: kind, rankOffset: 0)
        return SearchProviderPage(candidates: Array(fallback.prefix(max(limit, 1))), continuation: nil)
    }

    private func combinedSearch(
        _ text: String, kind: SearchEntityKind, params: String, listedFirst: Bool = true
    ) async throws -> SearchProviderPage {
        async let generalOutcome = Self.capture { try await MusicRepository.search(text, retry: .none, forceRefresh: false) }
        async let filteredOutcome = Self.capture { try await MusicRepository.searchPage(text, params: params, retry: .none) }
        let (general, filtered) = await (generalOutcome, filteredOutcome)
        try Task.checkCancellation()
        switch (general, filtered) {
        case let (.success(results), .success(page)):
            let listed = Self.candidates(from: page.results, kind: kind, rankOffset: 0)
            let broad = Self.candidates(from: results, kind: nil, rankOffset: 0)
            let merged = listedFirst ? Self.merge(primary: listed, secondary: broad) : Self.merge(primary: broad, secondary: listed)
            return SearchProviderPage(candidates: merged, continuation: page.continuation)
        case let (.success(results), .failure):
            return SearchProviderPage(candidates: Self.candidates(from: results, kind: nil, rankOffset: 0), continuation: nil)
        case let (.failure, .success(page)):
            return SearchProviderPage(
                candidates: Self.candidates(from: page.results, kind: kind, rankOffset: 0),
                continuation: page.continuation
            )
        case let (.failure(error), .failure):
            throw error
        }
    }

    private static func capture<Value: Sendable>(_ operation: @Sendable () async throws -> Value) async -> Result<Value, any Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    static func candidates(from results: [SearchResult], kind: SearchEntityKind?, rankOffset: Int) -> [SearchCandidate] {
        var positions: [String: Int] = [:]
        var candidates: [SearchCandidate] = []
        candidates.reserveCapacity(results.count)
        for (index, result) in results.enumerated() {
            guard let entity = SearchEntity(searchResult: result) else { continue }
            if let kind, entity.kind != kind { continue }
            var isTop = false
            if case .topTrack = result { isTop = true }
            if let position = positions[entity.id] {
                if isTop { candidates[position].providerMarkedTop = true }
                continue
            }
            positions[entity.id] = candidates.count
            candidates.append(SearchCandidate(
                entity: entity, source: .catalog, providerRank: rankOffset + index, providerMarkedTop: isTop
            ))
        }
        return candidates
    }

    static func merge(primary: [SearchCandidate], secondary: [SearchCandidate]) -> [SearchCandidate] {
        var merged = primary
        var positions: [String: Int] = [:]
        for (index, candidate) in primary.enumerated() { positions[candidate.id] = index }
        for candidate in secondary {
            if let position = positions[candidate.id] {
                if candidate.providerMarkedTop { merged[position].providerMarkedTop = true }
                continue
            }
            positions[candidate.id] = merged.count
            merged.append(candidate)
        }
        return merged
    }
}
