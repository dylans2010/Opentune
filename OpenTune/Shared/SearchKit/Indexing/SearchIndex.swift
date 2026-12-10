import Foundation
import OpenTuneCore

struct SearchIndexMetrics: Sendable {
    var entityCount: Int
    var lyricsCount: Int
    var databaseBytes: Int64
    var usesFullTextSearch: Bool
    var lastMaintenance: Date?
}

actor SearchIndex {
    enum Storage: Sendable {
        case unopened
        case persistent
        case memory
    }

    static let sparseResultThreshold = 3
    static let fuzzyResultThreshold = 6

    let configuration: SearchConfiguration
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    var database: SearchDatabase?
    var databaseURL: URL?
    var storage = Storage.unopened
    var usesFullText = false
    var memoryIndex = SearchMemoryIndex()
    var synchronizedRevision: Int?
    var hasSynchronizedLibrary = false
    var isSynchronizing = false
    var pendingLibrary: SearchLibrarySnapshot?
    var activeWriters = 0
    var learnedMemory: [SearchLearnedSelection] = []
    var learnedArtistAffinity: [String: Double]?
    var learnedKindAffinity: [SearchEntityKind: Double]?

    init(configuration: SearchConfiguration) {
        self.configuration = configuration
    }

    func prepare() async {
        ensurePrepared()
    }

    func synchronize(with library: SearchLibrarySnapshot) async {
        ensurePrepared()
        guard library.revision >= 0 else { return }
        if isSynchronizing {
            pendingLibrary = library
            return
        }
        isSynchronizing = true
        var next: SearchLibrarySnapshot? = library
        while let snapshot = next, !Task.isCancelled {
            await runSynchronization(snapshot)
            next = pendingLibrary
            pendingLibrary = nil
        }
        pendingLibrary = nil
        isSynchronizing = false
    }

    func ingestCatalog(_ entities: [SearchEntity]) async {
        ensurePrepared()
        var seen = Set<String>()
        let usable = entities.filter { entity in
            entity.kind != .radioStation && !entity.isLocalOnly && !entity.providerIdentifier.isEmpty
                && !entity.title.isEmpty && seen.insert(entity.id).inserted
        }
        guard !usable.isEmpty else { return }
        await runCatalogIngest(usable)
    }

    func search(_ query: SearchAnalyzedQuery, kinds: Set<SearchEntityKind>?, scope: SearchScopeHint, limit: Int) async -> [SearchCandidate] {
        ensurePrepared()
        guard limit > 0, !query.isEmpty, !Task.isCancelled else { return [] }
        let clock = ContinuousClock()
        let start = clock.now
        defer { SearchDiagnostics.shared.record(.localIndex, duration: clock.now - start) }
        let plan = SearchIndexQueryPlan(query: query, kinds: kinds, scope: scope, limit: limit)
        guard let database else {
            return memoryIndex.search(plan, fuzzyLimit: configuration.fuzzyCandidateLimit)
        }
        do {
            return try persistentSearch(plan, in: database)
        } catch {
            handleFailure(error)
            return []
        }
    }

    func evidence(for query: SearchAnalyzedQuery) async -> SearchIntentEvidence {
        ensurePrepared()
        guard !query.isEmpty else { return .none }
        let plan = SearchIndexQueryPlan(query: query, kinds: nil, scope: .everything, limit: 1)
        let probes = Self.artistProbes(for: query)
        guard let database else {
            return memoryIndex.evidence(exactForms: plan.nameForms, compactForms: plan.compactForms, artistProbes: probes)
        }
        do {
            return try persistentEvidence(plan, artistProbes: probes, in: database)
        } catch {
            handleFailure(error)
            return .none
        }
    }

    func suggestions(matching input: String, limit: Int) async -> [SearchSuggestion] {
        ensurePrepared()
        let prefix = SearchText.normalizedKey(input)
        guard limit > 0, !prefix.isEmpty, !Task.isCancelled else { return [] }
        guard let database else { return memoryIndex.suggestions(prefix: prefix, limit: limit) }
        do {
            return try persistentSuggestions(prefix: prefix, limit: limit, in: database)
        } catch {
            handleFailure(error)
            return []
        }
    }

    func indexLyrics(for song: Song, text: String, translatedText: String?) async {
        ensurePrepared()
        storeLyrics(for: song, text: text, translatedText: translatedText)
    }

    func searchLyrics(_ query: SearchAnalyzedQuery, limit: Int) async -> [SearchCandidate] {
        ensurePrepared()
        guard limit > 0, !Task.isCancelled else { return [] }
        let clock = ContinuousClock()
        let start = clock.now
        defer { SearchDiagnostics.shared.record(.localIndex, duration: clock.now - start) }
        return findLyrics(query, limit: limit)
    }

    func performMaintenance() async {
        ensurePrepared()
        await runMaintenance()
    }

    func metrics() async -> SearchIndexMetrics {
        ensurePrepared()
        guard let database, let databaseURL else {
            return SearchIndexMetrics(
                entityCount: memoryIndex.entityCount, lyricsCount: memoryIndex.lyricsCount,
                databaseBytes: 0, usesFullTextSearch: false, lastMaintenance: nil
            )
        }
        do {
            let entities = try database.scalarInteger("SELECT COUNT(*) FROM entity")
            let lyrics = try database.scalarInteger("SELECT COUNT(*) FROM lyrics")
            let maintained = try database.meta(SearchDatabaseSchema.MetaKey.lastMaintenance).flatMap(Double.init)
            return SearchIndexMetrics(
                entityCount: Int(entities), lyricsCount: Int(lyrics),
                databaseBytes: SearchStorageLocations.databaseBytes(at: databaseURL),
                usesFullTextSearch: usesFullText,
                lastMaintenance: maintained.map(Date.init(timeIntervalSince1970:))
            )
        } catch {
            handleFailure(error)
            return SearchIndexMetrics(entityCount: 0, lyricsCount: 0, databaseBytes: 0, usesFullTextSearch: usesFullText, lastMaintenance: nil)
        }
    }

    func reset() async {
        ensurePrepared()
        rebuildStorage(countingRecovery: false)
    }

    func releaseMemory() async {
        database?.releaseMemory()
        if !memoryIndex.isEmpty {
            memoryIndex.removeAll()
            synchronizedRevision = nil
            hasSynchronizedLibrary = false
        }
    }

    func needsSnapshotFallback() -> Bool {
        ensurePrepared()
        return !hasSynchronizedLibrary
    }

    func ensurePrepared() {
        guard storage == .unopened else { return }
        let clock = ContinuousClock()
        let start = clock.now
        openDatabase(allowingRecovery: true)
        SearchDiagnostics.shared.record(.indexMaintenance, duration: clock.now - start)
    }

    func handleFailure(_ error: Error) {
        guard let failure = error as? SearchDatabaseError else { return }
        SearchDiagnostics.shared.indexEvent("search index failure code", value: Int(failure.code))
        if failure.isCorruption {
            rebuildStorage(countingRecovery: true)
        }
    }

    func beginWrites(in database: SearchDatabase) {
        activeWriters += 1
        if activeWriters == 1 {
            try? database.setMeta(SearchDatabaseSchema.MetaKey.dirty, "1")
        }
    }

    func endWrites() {
        activeWriters = max(0, activeWriters - 1)
        if activeWriters == 0, let database, database.isOpen {
            try? database.setMeta(SearchDatabaseSchema.MetaKey.dirty, "0")
        }
    }

    private func openDatabase(allowingRecovery: Bool) {
        let url = databaseURL ?? SearchStorageLocations.indexDatabaseURL
        databaseURL = url
        do {
            let opened = try SearchDatabase(url: url)
            try opened.configure()
            let fullText = try SearchDatabaseSchema.prepare(opened)
            try SearchDatabaseSchema.validate(opened)
            hasSynchronizedLibrary = try opened.meta(SearchDatabaseSchema.MetaKey.libraryRevision) != nil
            database = opened
            usesFullText = fullText
            storage = .persistent
            SearchStorageLocations.excludeFromBackup(SearchStorageLocations.databaseFileURLs(for: url))
        } catch {
            database = nil
            usesFullText = false
            hasSynchronizedLibrary = false
            if allowingRecovery {
                SearchStorageLocations.removeDatabaseFiles(at: url)
                SearchDiagnostics.shared.count(.indexRecovery)
                openDatabase(allowingRecovery: false)
            } else {
                storage = .memory
            }
        }
    }

    private func rebuildStorage(countingRecovery: Bool) {
        database?.close()
        database = nil
        activeWriters = 0
        synchronizedRevision = nil
        hasSynchronizedLibrary = false
        memoryIndex.removeAll()
        if let databaseURL {
            SearchStorageLocations.removeDatabaseFiles(at: databaseURL)
        }
        if countingRecovery {
            SearchDiagnostics.shared.count(.indexRecovery)
        }
        openDatabase(allowingRecovery: false)
    }

    private func persistentSearch(_ plan: SearchIndexQueryPlan, in database: SearchDatabase) throws -> [SearchCandidate] {
        var collector = SearchIndexRowCollector(limit: plan.limit)
        let filters: [SearchDatabaseValue] = [.integer(plan.kindMask), .integer(plan.flagMask)]
        for form in plan.exactForms where !collector.isFull {
            collector.append(try rows(SearchIndexQueryBuilder.exactTitle, [.text(form)] + filters + [.int(collector.remaining)], in: database))
        }
        for form in plan.compactForms where !collector.isFull {
            collector.append(try rows(SearchIndexQueryBuilder.exactCompact, [.text(form)] + filters + [.int(collector.remaining)], in: database))
        }
        let artistLimit = max(8, plan.limit / 2)
        for form in plan.exactForms where !collector.isFull {
            let cap = min(artistLimit, collector.remaining)
            collector.append(try rows(SearchIndexQueryBuilder.exactArtist, [.text(form)] + filters + [.int(cap)], in: database))
        }
        if Task.isCancelled { return [] }
        if plan.isScopedListing {
            if !collector.isFull {
                collector.append(try rows(SearchIndexQueryBuilder.scopedListing, filters + [.int(collector.remaining)], in: database))
            }
        } else if !plan.tokens.isEmpty {
            if !collector.isFull {
                collector.append(try textRows(plan.tokens, matchingAll: true, plan: plan, limit: collector.remaining, in: database))
            }
            for tokens in plan.alternateTokenSets where collector.count < Self.sparseResultThreshold {
                collector.append(try textRows(tokens, matchingAll: true, plan: plan, limit: collector.remaining, in: database))
            }
            if Task.isCancelled { return [] }
            if collector.count < min(plan.limit, Self.fuzzyResultThreshold) {
                collector.append(try fuzzyRows(plan, limit: collector.remaining, in: database))
            }
            if collector.count < Self.sparseResultThreshold, plan.tokens.count > 1 {
                collector.append(try textRows(plan.tokens, matchingAll: false, plan: plan, limit: collector.remaining, in: database))
            }
        }
        if Task.isCancelled { return [] }
        return collector.rows.compactMap { $0.candidate(using: decoder) }
    }

    func rows(_ sql: String, _ values: [SearchDatabaseValue], in database: SearchDatabase) throws -> [SearchIndexRow] {
        try database.query(sql, values) { SearchIndexRow($0) }
    }

    func textRows(_ tokens: [String], matchingAll: Bool, plan: SearchIndexQueryPlan, limit: Int, in database: SearchDatabase) throws -> [SearchIndexRow] {
        guard limit > 0, !tokens.isEmpty else { return [] }
        if usesFullText {
            let match = SearchIndexQueryBuilder.prefixMatch(tokens, matchingAll: matchingAll)
            return try rows(
                SearchIndexQueryBuilder.fullText,
                [.text(match), .integer(plan.kindMask), .integer(plan.flagMask), .int(limit)],
                in: database
            )
        }
        let probes = Array(tokens.prefix(SearchIndexQueryPlan.fallbackTokenLimit))
        var values: [SearchDatabaseValue] = []
        for token in probes {
            values.append(.text(token))
            values.append(.text(SearchIndexQueryBuilder.upperBound(forPrefix: token)))
        }
        values += [.integer(plan.kindMask), .integer(plan.flagMask), .integer(plan.flagMask), .int(limit)]
        return try rows(SearchIndexQueryBuilder.tokenTable(tokenCount: probes.count, matchingAll: matchingAll), values, in: database)
    }

    private func persistentEvidence(_ plan: SearchIndexQueryPlan, artistProbes: [String], in database: SearchDatabase) throws -> SearchIntentEvidence {
        var evidence = SearchIntentEvidence()
        var codes = Set<Int64>()
        for form in plan.nameForms {
            codes.formUnion(try database.query(SearchIndexQueryBuilder.kindsWithTitle, [.text(form)]) { $0.integer(0) })
        }
        for form in plan.compactForms {
            codes.formUnion(try database.query(SearchIndexQueryBuilder.kindsWithCompactTitle, [.text(form)]) { $0.integer(0) })
        }
        evidence.exactNameKinds = Set(SearchEntityKind.allCases.filter { codes.contains($0.indexCode) })
        for probe in artistProbes {
            let found = try database.first(SearchIndexQueryBuilder.artistNameExists, [.text(probe)]) { $0.integer(0) }
            if found != nil { evidence.knownArtistNames.append(probe) }
        }
        return evidence
    }

    private func persistentSuggestions(prefix: String, limit: Int, in database: SearchDatabase) throws -> [SearchSuggestion] {
        let upper = SearchIndexQueryBuilder.upperBound(forPrefix: prefix)
        var builder = SearchSuggestionBuilder(limit: limit)
        let titled = try rows(SearchIndexQueryBuilder.titlePrefix, [.text(prefix), .text(upper), .int(limit * 2)], in: database)
        for row in titled {
            guard let entity = row.entity(using: decoder) else { continue }
            builder.add(text: entity.title, key: row.normTitle, entity: entity, isLibrary: row.flags.contains(.inLibrary), plays: row.playCount)
        }
        let artists = try database.query(SearchIndexQueryBuilder.artistPrefix, [.text(prefix), .text(upper), .int(limit)]) { row in
            (name: row.text(0), display: row.text(1), isLibrary: row.integer(2) != 0, plays: row.int(3))
        }
        for artist in artists {
            builder.add(text: artist.display, key: artist.name, entity: nil, isLibrary: artist.isLibrary, plays: artist.plays)
        }
        if builder.count < limit, !Task.isCancelled {
            let tokens = Array(SearchText.tokens(ofNormalized: prefix).prefix(SearchIndexQueryPlan.tokenLimit))
            let matched: [SearchIndexRow]
            if usesFullText {
                let match = SearchIndexQueryBuilder.titlePrefixMatch(tokens)
                matched = try rows(SearchIndexQueryBuilder.titleFullText, [.text(match), .int(limit * 2)], in: database)
            } else {
                let probes = Array(tokens.prefix(SearchIndexQueryPlan.fallbackTokenLimit))
                var values: [SearchDatabaseValue] = []
                for token in probes {
                    values.append(.text(token))
                    values.append(.text(SearchIndexQueryBuilder.upperBound(forPrefix: token)))
                }
                values += [.integer(SearchEntityKind.indexMask(nil)), .integer(0), .integer(0), .int(limit * 4)]
                matched = try rows(SearchIndexQueryBuilder.tokenTable(tokenCount: probes.count, matchingAll: true), values, in: database).filter { row in
                    probes.allSatisfy { row.normTitle.hasPrefix($0) || row.normTitle.contains(" " + $0) }
                }
            }
            for row in matched {
                guard let entity = row.entity(using: decoder) else { continue }
                builder.add(text: entity.title, key: row.normTitle, entity: entity, isLibrary: row.flags.contains(.inLibrary), plays: row.playCount)
            }
        }
        if builder.count < limit, !Task.isCancelled {
            try addPhoneticSuggestions(prefix: prefix, limit: limit, builder: &builder, in: database)
        }
        return builder.suggestions
    }

    private func addPhoneticSuggestions(
        prefix: String,
        limit: Int,
        builder: inout SearchSuggestionBuilder,
        in database: SearchDatabase
    ) throws {
        let tokens = Array(SearchText.tokens(ofNormalized: prefix).prefix(SearchIndexQueryPlan.tokenLimit))
        let keys = Array(Set(
            tokens.compactMap { token in
                token.unicodeScalars.count >= 4 ? SearchPhoneticEncoder.tokenKey(for: token) : nil
            }
        )).sorted()
        guard !keys.isEmpty else { return }
        var values: [SearchDatabaseValue] = [
            .int(1),
            .integer(SearchEntityKind.indexMask(nil)),
            .integer(0),
            .int(limit * 2),
        ]
        for slot in 0..<SearchIndexQueryBuilder.phoneticSlots {
            values.append(slot < keys.count ? .text(keys[slot]) : .null)
        }
        for row in try rows(SearchIndexQueryBuilder.phoneticCandidates, values, in: database) {
            guard SearchIndexFuzzyLookup.score(text: prefix, tokens: tokens, normTitle: row.normTitle, normArtist: row.normArtist) != nil,
                  let entity = row.entity(using: decoder)
            else { continue }
            let titleKeys = Set(SearchText.tokens(ofNormalized: row.normTitle).map(SearchPhoneticEncoder.tokenKey(for:)))
            let artistKeys = Set(SearchText.tokens(ofNormalized: row.normArtist).map(SearchPhoneticEncoder.tokenKey(for:)))
            let queryKeys = Set(keys)
            if !queryKeys.isDisjoint(with: titleKeys) {
                builder.add(text: entity.title, key: row.normTitle, entity: entity, isLibrary: row.flags.contains(.inLibrary), plays: row.playCount)
            }
            guard !queryKeys.isDisjoint(with: artistKeys) else { continue }
            for artist in SearchIndexRecord.artistNames(kindCode: entity.kind.indexCode, title: entity.title, artist: entity.artistName) {
                builder.add(text: artist.display, key: artist.name, entity: nil, isLibrary: row.flags.contains(.inLibrary), plays: row.playCount)
            }
        }
    }

    static func artistProbes(for query: SearchAnalyzedQuery) -> [String] {
        let tokens = Array(query.contentTokens.prefix(8))
        var probes: [String] = []
        func add(_ value: String) {
            if !value.isEmpty, !probes.contains(value) { probes.append(value) }
        }
        add(query.contentText)
        guard tokens.count > 1 else { return probes }
        for length in stride(from: tokens.count - 1, through: 1, by: -1) {
            add(tokens.prefix(length).joined(separator: " "))
            add(tokens.suffix(length).joined(separator: " "))
        }
        return probes
    }
}

struct SearchSuggestionBuilder {
    private struct Entry {
        var suggestion: SearchSuggestion
        var isLibrary: Bool
        var plays: Int
        var order: Int
    }

    private var entries: [Entry] = []
    private var positions: [String: Int] = [:]
    let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { entries.count }

    mutating func add(text: String, key: String, entity: SearchEntity?, isLibrary: Bool, plays: Int) {
        let display = SearchText.collapseWhitespace(text)
        guard !display.isEmpty, !key.isEmpty else { return }
        if let position = positions[key] {
            var entry = entries[position]
            entry.isLibrary = entry.isLibrary || isLibrary
            entry.plays = max(entry.plays, plays)
            if entry.suggestion.entity == nil, let entity {
                entry.suggestion.entity = entity
                entry.suggestion.text = display
            }
            entry.suggestion.origin = entry.isLibrary ? .library : .index
            entries[position] = entry
            return
        }
        positions[key] = entries.count
        let suggestion = SearchSuggestion(text: display, origin: isLibrary ? .library : .index, entity: entity)
        entries.append(Entry(suggestion: suggestion, isLibrary: isLibrary, plays: plays, order: entries.count))
    }

    var suggestions: [SearchSuggestion] {
        entries.sorted { lhs, rhs in
            if lhs.isLibrary != rhs.isLibrary { return lhs.isLibrary }
            if lhs.plays != rhs.plays { return lhs.plays > rhs.plays }
            return lhs.order < rhs.order
        }
        .prefix(limit)
        .map(\.suggestion)
    }
}
