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
                return try await combinedSearch(text, kind: kind, params: params, limit: request.limit)
            }
            // One broad catalog request is enough for the All list. It is cached
            // and deduplicated, and it lets song rows appear as fast as possible.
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
        try await firstPage(text: text, kind: kind, params: params, limit: limit, broadKind: kind)
    }

    private func combinedSearch(
        _ text: String, kind: SearchEntityKind, params: String, limit: Int
    ) async throws -> SearchProviderPage {
        try await firstPage(text: text, kind: kind, params: params, limit: max(limit, 60), broadKind: nil)
    }

    private enum RaceOutcome: Sendable {
        case page(SearchProviderPage)
        case failure(StructuredNetworkError)
    }

    /// Runs the broad cached search and the filtered search together. The first
    /// one with usable rows wins, so one slow request never delays the results.
    private func firstPage(
        text: String, kind: SearchEntityKind, params: String, limit: Int, broadKind: SearchEntityKind?
    ) async throws -> SearchProviderPage {
        let outcome = await withTaskGroup(of: RaceOutcome.self) { group -> RaceOutcome in
            group.addTask {
                do {
                    let results = try await MusicRepository.search(text, retry: .none, forceRefresh: false)
                    let candidates = Self.candidates(from: results, kind: broadKind, rankOffset: 0)
                    guard !candidates.isEmpty else {
                        return .failure(.notFound)
                    }
                    return .page(SearchProviderPage(candidates: Array(candidates.prefix(max(limit, 1))), continuation: nil))
                } catch {
                    return .failure(StructuredNetworkError.from(error))
                }
            }
            group.addTask {
                do {
                    let page = try await MusicRepository.searchPage(text, params: params, retry: .none)
                    let candidates = Self.candidates(from: page.results, kind: kind, rankOffset: 0)
                    guard !candidates.isEmpty else {
                        return .failure(.notFound)
                    }
                    return .page(SearchProviderPage(candidates: candidates, continuation: page.continuation))
                } catch {
                    return .failure(StructuredNetworkError.from(error))
                }
            }
            var firstFailure: StructuredNetworkError?
            for await next in group {
                switch next {
                case let .page(page):
                    group.cancelAll()
                    return .page(page)
                case let .failure(error):
                    if firstFailure == nil { firstFailure = error }
                }
            }
            return .failure(firstFailure ?? .notFound)
        }
        switch outcome {
        case let .page(page): return page
        case let .failure(error): throw error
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
