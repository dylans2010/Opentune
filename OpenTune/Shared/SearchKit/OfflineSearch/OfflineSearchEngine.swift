import Foundation
import OpenTuneCore

struct OfflineSearchEngine: Sendable {
    static let snapshotScanLimit = 6_000

    private let index: SearchIndex
    private let fuzzyCandidateLimit: Int

    init(index: SearchIndex) {
        self.index = index
        fuzzyCandidateLimit = index.configuration.fuzzyCandidateLimit
    }

    func search(_ query: SearchAnalyzedQuery, intent: SearchIntent, category: SearchCategory, library: SearchLibrarySnapshot, limit: Int) async -> [SearchCandidate] {
        guard limit > 0, !query.isEmpty, category != .radio, category != .lyrics, !Task.isCancelled else { return [] }
        let scope = Self.scope(for: query, intent: intent)
        let categoryKinds = category.entityKind.map { Set([$0]) }
        if query.contentTokens.isEmpty, scope != .everything {
            let requested = categoryKinds ?? Self.listedKind(for: query, intent: intent).map { Set([$0]) }
            return Self.scopedItems(in: library, scope: scope, kinds: requested, limit: limit)
        }
        var results: [SearchCandidate] = []
        var seen = Set<String>()
        func absorb(_ candidates: [SearchCandidate]) {
            for candidate in candidates where results.count < limit && seen.insert(candidate.id).inserted {
                results.append(candidate)
            }
        }
        if categoryKinds == nil, let listed = Self.listedKind(for: query, intent: intent) {
            absorb(await index.search(query, kinds: [listed], scope: scope, limit: max(1, limit / 2)))
            if Task.isCancelled { return [] }
        }
        absorb(await index.search(query, kinds: categoryKinds, scope: scope, limit: limit))
        if results.isEmpty, !Task.isCancelled, await index.needsSnapshotFallback() {
            let plan = SearchIndexQueryPlan(query: query, kinds: categoryKinds, scope: scope, limit: limit)
            results = SearchMemoryIndex.scan(library: library, plan: plan, fuzzyLimit: fuzzyCandidateLimit, recordLimit: Self.snapshotScanLimit)
        }
        return results
    }

    static func scope(for query: SearchAnalyzedQuery, intent: SearchIntent) -> SearchScopeHint {
        if intent.kind == .downloads { return .downloads }
        if intent.scope != .everything { return intent.scope }
        if query.scopeHint != .everything { return query.scopeHint }
        return intent.kind == .library ? .library : .everything
    }

    private static func listedKind(for query: SearchAnalyzedQuery, intent: SearchIntent) -> SearchEntityKind? {
        let kind = intent.listKind ?? query.typeHint
        return kind == .radioStation ? nil : kind
    }

    private static func scopedItems(in library: SearchLibrarySnapshot, scope: SearchScopeHint, kinds: Set<SearchEntityKind>?, limit: Int) -> [SearchCandidate] {
        let wantsSongs = kinds?.contains(.song) ?? true
        var drafts: [SearchIndexDraft] = []
        if wantsSongs {
            let recentIDs = Set(library.recentlyPlayed.map(\.videoId))
            let librarySongIDs = scope == .recentlyPlayed ? Set(library.songs.map(\.videoId)) : []
            let source = scope == .recentlyPlayed ? library.recentlyPlayed : library.songs
            var seen = Set<String>()
            var selected: [Song] = []
            for (offset, song) in source.enumerated() {
                if offset % 512 == 0, Task.isCancelled { return [] }
                let identifier = song.videoId
                guard !identifier.isEmpty else { continue }
                let included: Bool
                switch scope {
                case .downloads: included = library.downloadedIDs.contains(identifier)
                case .liked: included = library.likedIDs.contains(identifier)
                case .library, .recentlyPlayed, .everything: included = true
                }
                if included, seen.insert(identifier).inserted { selected.append(song) }
            }
            if scope != .recentlyPlayed {
                let ranked = selected.enumerated().sorted { lhs, rhs in
                    let leftDate = library.lastPlayed[lhs.element.videoId] ?? .distantPast
                    let rightDate = library.lastPlayed[rhs.element.videoId] ?? .distantPast
                    if leftDate != rightDate { return leftDate > rightDate }
                    let leftPlays = library.playCounts[lhs.element.videoId] ?? 0
                    let rightPlays = library.playCounts[rhs.element.videoId] ?? 0
                    return leftPlays != rightPlays ? leftPlays > rightPlays : lhs.offset < rhs.offset
                }
                selected = ranked.map(\.element)
            }
            for song in selected.prefix(limit) {
                let identifier = song.videoId
                var flags: SearchIndexFlags = scope == .recentlyPlayed && !librarySongIDs.contains(identifier) ? [] : .inLibrary
                if library.likedIDs.contains(identifier) { flags.insert(.liked) }
                if library.downloadedIDs.contains(identifier) { flags.insert(.downloaded) }
                if recentIDs.contains(identifier) { flags.insert(.recent) }
                drafts.append(SearchIndexDraft(
                    entity: SearchEntity(song: song), flags: flags,
                    playCount: library.playCounts[identifier] ?? 0, lastPlayed: library.lastPlayed[identifier]
                ))
            }
        }
        if scope == .library, drafts.count < limit {
            if kinds?.contains(.playlist) ?? true {
                drafts += library.playlists.map { SearchIndexDraft(entity: SearchEntity(localPlaylist: $0), flags: .inLibrary) }
            }
            for collection in library.savedCollections where !collection.browseId.isEmpty {
                let entity = SearchEntity(savedCollection: collection)
                if kinds?.contains(entity.kind) ?? true {
                    drafts.append(SearchIndexDraft(entity: entity, flags: .inLibrary))
                }
            }
            if kinds?.contains(.artist) ?? true {
                drafts += library.savedArtists.filter { !$0.browseId.isEmpty }.map {
                    SearchIndexDraft(entity: SearchEntity(savedArtist: $0), flags: .inLibrary)
                }
            }
        }
        var seen = Set<String>()
        return drafts.filter { seen.insert($0.entity.id).inserted }.prefix(limit).map(\.candidate)
    }
}
