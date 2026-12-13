import Foundation
import OpenTuneCore

struct SearchLearnedSelection: Sendable {
    var queryKey: String
    var entity: SearchEntity
    var artistKey: String
    var count: Int
    var lastSelected: Date
}

enum SearchLearning {
    static let rowLimit = 4_000
    static let keyLimit = 80
    static let recencyWindow: TimeInterval = 120 * 24 * 3600
    static let prefixWeight = 0.75
    static let artistSaturation = 12.0
    static let minimumPrefixLength = 2

    static func strength(count: Int, lastSelected: Date, now: Date) -> Double {
        let repetition = 1 - exp(-Double(max(count, 0)) / 2)
        let age = max(0, now.timeIntervalSince(lastSelected))
        return repetition * exp(-age / recencyWindow)
    }

    static func exactAffinity(count: Int, lastSelected: Date, now: Date) -> Double {
        let floor = SearchLearnedContext.exactAffinityFloor
        return floor + (1 - floor) * strength(count: count, lastSelected: lastSelected, now: now)
    }

    static func prefixAffinity(count: Int, lastSelected: Date, now: Date) -> Double {
        prefixWeight * strength(count: count, lastSelected: lastSelected, now: now)
    }

    static func artistKey(for entity: SearchEntity) -> String {
        switch entity.kind {
        case .artist: return SearchText.normalizedKey(entity.title)
        case .song, .album: return SearchText.artistComponents(entity.artistName).last ?? ""
        case .playlist, .radioStation, .musicMetadata: return ""
        }
    }

    static func keys(for query: SearchAnalyzedQuery) -> [String] {
        var keys: [String] = []
        for key in [query.normalized, query.contentText] where !key.isEmpty && key.count <= keyLimit && !keys.contains(key) {
            keys.append(key)
        }
        return keys
    }
}

extension SearchIndex {
    private static let upsertLearned = """
        INSERT INTO learned_selection(query_key, entity_id, kind, artist_key, count, last_at, payload)
        VALUES(?1, ?2, ?3, ?4, 1, ?5, ?6)
        ON CONFLICT(query_key, entity_id) DO UPDATE SET
            count = count + 1, last_at = excluded.last_at, payload = excluded.payload, artist_key = excluded.artist_key
        """
    private static let exactLearned = "SELECT entity_id, count, last_at, payload FROM learned_selection WHERE query_key = ?1"
    private static let prefixLearned = """
        SELECT entity_id, count, last_at, payload FROM learned_selection
        WHERE query_key > ?1 AND query_key < ?2 ORDER BY last_at DESC LIMIT 60
        """
    private static let artistTotals = """
        SELECT artist_key, SUM(count) FROM learned_selection WHERE artist_key != ''
        GROUP BY artist_key ORDER BY 2 DESC LIMIT 80
        """
    private static let pruneLearned = """
        DELETE FROM learned_selection WHERE rowid IN (
            SELECT rowid FROM learned_selection ORDER BY last_at ASC LIMIT ?1
        )
        """

    func recordSelection(_ entity: SearchEntity, queryKeys: [String]) async {
        ensurePrepared()
        let keys = queryKeys.filter { !$0.isEmpty && $0.count <= SearchLearning.keyLimit }
        guard !keys.isEmpty, !entity.id.isEmpty else { return }
        let now = Date()
        let artistKey = SearchLearning.artistKey(for: entity)
        learnedArtistAffinity = nil
        learnedKindAffinity = nil
        guard let database, let payload = try? encoder.encode(entity) else {
            for key in keys {
                if let position = learnedMemory.firstIndex(where: { $0.queryKey == key && $0.entity.id == entity.id }) {
                    learnedMemory[position].count += 1
                    learnedMemory[position].lastSelected = now
                    learnedMemory[position].entity = entity
                } else {
                    learnedMemory.append(SearchLearnedSelection(
                        queryKey: key, entity: entity, artistKey: artistKey, count: 1, lastSelected: now
                    ))
                }
            }
            if learnedMemory.count > SearchLearning.rowLimit {
                learnedMemory.removeFirst(learnedMemory.count - SearchLearning.rowLimit)
            }
            return
        }
        do {
            try database.transaction {
                for key in keys {
                    try database.run(Self.upsertLearned, [
                        .text(key), .text(entity.id), .integer(entity.kind.indexCode), .text(artistKey),
                        .real(now.timeIntervalSince1970), .blob(payload)
                    ])
                }
                let total = Int(try database.scalarInteger("SELECT COUNT(*) FROM learned_selection"))
                if total > SearchLearning.rowLimit {
                    try database.run(Self.pruneLearned, [.int(total - SearchLearning.rowLimit + 200)])
                }
            }
        } catch {
            handleFailure(error)
        }
    }

    func learnedSelections(for query: SearchAnalyzedQuery) async -> [(selection: SearchLearnedSelection, affinity: Double)] {
        ensurePrepared()
        let keys = SearchLearning.keys(for: query)
        guard !keys.isEmpty, !Task.isCancelled else { return [] }
        let now = Date()
        var best: [String: (selection: SearchLearnedSelection, affinity: Double)] = [:]

        func consider(_ selection: SearchLearnedSelection, exact: Bool) {
            let affinity = exact
                ? SearchLearning.exactAffinity(count: selection.count, lastSelected: selection.lastSelected, now: now)
                : SearchLearning.prefixAffinity(count: selection.count, lastSelected: selection.lastSelected, now: now)
            if affinity > (best[selection.entity.id]?.affinity ?? 0) {
                best[selection.entity.id] = (selection, affinity)
            }
        }

        guard let database else {
            for selection in learnedMemory {
                if keys.contains(selection.queryKey) {
                    consider(selection, exact: true)
                } else if keys.contains(where: { $0.count >= SearchLearning.minimumPrefixLength && selection.queryKey.hasPrefix($0) }) {
                    consider(selection, exact: false)
                }
            }
            return best.values.sorted { $0.affinity > $1.affinity }
        }
        do {
            for key in keys {
                for selection in try learnedRows(Self.exactLearned, [.text(key)], key: key, in: database) {
                    consider(selection, exact: true)
                }
                guard key.count >= SearchLearning.minimumPrefixLength else { continue }
                let upper = SearchIndexQueryBuilder.upperBound(forPrefix: key)
                for selection in try learnedRows(Self.prefixLearned, [.text(key), .text(upper)], key: key, in: database) {
                    consider(selection, exact: false)
                }
            }
        } catch {
            handleFailure(error)
        }
        return best.values.sorted { $0.affinity != $1.affinity ? $0.affinity > $1.affinity : $0.selection.entity.id < $1.selection.entity.id }
    }

    func learnedContext(for query: SearchAnalyzedQuery) async -> (context: SearchLearnedContext, candidates: [SearchCandidate]) {
        let selections = await learnedSelections(for: query)
        var context = SearchLearnedContext()
        context.artistAffinity = artistAffinity()
        context.kindAffinity = kindAffinity()
        var candidates: [SearchCandidate] = []
        for item in selections {
            context.queryAffinity[item.selection.entity.id] = item.affinity
            if candidates.count < 12 {
                candidates.append(SearchCandidate(entity: item.selection.entity, source: .localIndex))
            }
        }
        return (context, candidates)
    }

    func learnedSuggestions(matching input: String, limit: Int) async -> [SearchSuggestion] {
        let key = SearchText.normalizedKey(input)
        guard !key.isEmpty, limit > 0 else { return [] }
        let probe = SearchAnalyzedQuery(
            raw: input, trimmed: input, exactKey: key, normalized: key, compact: key, tokens: [], quotedPhrases: [],
            contentTokens: [], contentText: key, typeHint: nil, yearRange: nil, genres: [], moods: [], featuredArtists: [],
            scopeHint: .everything, wantsLyrics: false, similarToText: nil, isNaturalLanguage: false, languageCode: nil,
            latinized: nil
        )
        return await learnedSelections(for: probe)
            .filter { $0.affinity >= 0.3 }
            .prefix(limit)
            .map { SearchSuggestion(text: $0.selection.entity.title, origin: .history, entity: $0.selection.entity) }
    }

    func clearLearning() async {
        ensurePrepared()
        learnedMemory.removeAll()
        learnedArtistAffinity = nil
        learnedKindAffinity = nil
        guard let database else { return }
        do {
            try database.run("DELETE FROM learned_selection")
        } catch {
            handleFailure(error)
        }
    }

    func frequentSelections(limit: Int) async -> [SearchEntity] {
        ensurePrepared()
        guard limit > 0 else { return [] }
        if let database {
            let decoder = decoder
            let rows = (try? database.query(
                """
                SELECT payload, SUM(count) AS total, MAX(last_at) AS latest FROM learned_selection
                GROUP BY entity_id HAVING total >= 2 ORDER BY total DESC, latest DESC LIMIT ?1
                """,
                [.int(limit)]
            ) { try? decoder.decode(SearchEntity.self, from: $0.blob(0)) }) ?? []
            return rows
        }
        var totals: [String: (entity: SearchEntity, count: Int)] = [:]
        for selection in learnedMemory {
            totals[selection.entity.id, default: (selection.entity, 0)].count += selection.count
        }
        return totals.values.filter { $0.count >= 2 }.sorted { $0.count > $1.count }.prefix(limit).map(\.entity)
    }

    private func kindAffinity() -> [SearchEntityKind: Double] {
        if let cached = learnedKindAffinity { return cached }
        var totals: [SearchEntityKind: Int] = [:]
        if let database {
            let rows = (try? database.query("SELECT kind, SUM(count) FROM learned_selection GROUP BY kind") {
                (code: $0.integer(0), total: $0.int(1))
            }) ?? []
            for row in rows {
                if let kind = SearchEntityKind.allCases.first(where: { $0.indexCode == row.code }) { totals[kind] = row.total }
            }
        } else {
            for selection in learnedMemory { totals[selection.entity.kind, default: 0] += selection.count }
        }
        let sum = totals.values.reduce(0, +)
        var affinity: [SearchEntityKind: Double] = [:]
        if sum >= 8 {
            for (kind, total) in totals { affinity[kind] = Double(total) / Double(sum) }
        }
        learnedKindAffinity = affinity
        return affinity
    }

    private func artistAffinity() -> [String: Double] {
        if let cached = learnedArtistAffinity { return cached }
        var totals: [String: Int] = [:]
        if let database {
            let rows = (try? database.query(Self.artistTotals) { (name: $0.text(0), total: $0.int(1)) }) ?? []
            for row in rows { totals[row.name] = row.total }
        } else {
            for selection in learnedMemory where !selection.artistKey.isEmpty {
                totals[selection.artistKey, default: 0] += selection.count
            }
        }
        var affinity: [String: Double] = [:]
        for (name, total) in totals {
            affinity[name] = min(1, log1p(Double(total)) / log1p(SearchLearning.artistSaturation))
        }
        learnedArtistAffinity = affinity
        return affinity
    }

    private func learnedRows(
        _ sql: String, _ values: [SearchDatabaseValue], key: String, in database: SearchDatabase
    ) throws -> [SearchLearnedSelection] {
        let decoder = decoder
        return try database.query(sql, values) { row -> SearchLearnedSelection? in
            guard let entity = try? decoder.decode(SearchEntity.self, from: row.blob(3)) else { return nil }
            return SearchLearnedSelection(
                queryKey: key, entity: entity, artistKey: "", count: row.int(1),
                lastSelected: row.date(2) ?? .distantPast
            )
        }
    }
}
