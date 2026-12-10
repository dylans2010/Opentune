import Foundation
import OpenTuneCore

struct SearchLibraryDraftBuilder: Sendable {
    private let library: SearchLibrarySnapshot
    private let recentIDs: Set<String>
    private var seen = Set<String>()
    private var cursor = 0
    private(set) var drafts: [SearchIndexDraft] = []
    private(set) var isFinished = false

    init(library: SearchLibrarySnapshot) {
        self.library = library
        recentIDs = Set(library.recentlyPlayed.map(\.videoId))
        drafts.reserveCapacity(library.songs.count + library.playlists.count + library.savedCollections.count + library.savedArtists.count)
    }

    mutating func advance(by count: Int) {
        guard !isFinished else { return }
        let end = min(library.songs.count, cursor + max(1, count))
        for song in library.songs[cursor..<end] {
            appendSong(song, inLibrary: true)
        }
        cursor = end
        guard cursor >= library.songs.count else { return }
        for song in library.recentlyPlayed {
            appendSong(song, inLibrary: false)
        }
        for playlist in library.playlists {
            append(SearchIndexDraft(entity: SearchEntity(localPlaylist: playlist), flags: .inLibrary))
        }
        for collection in library.savedCollections where !collection.browseId.isEmpty {
            append(SearchIndexDraft(entity: SearchEntity(savedCollection: collection), flags: .inLibrary))
        }
        for artist in library.savedArtists where !artist.browseId.isEmpty {
            append(SearchIndexDraft(entity: SearchEntity(savedArtist: artist), flags: .inLibrary))
        }
        isFinished = true
    }

    mutating func finish() {
        while !isFinished {
            advance(by: library.songs.count)
        }
    }

    private mutating func appendSong(_ song: Song, inLibrary: Bool) {
        let identifier = song.videoId
        guard !identifier.isEmpty else { return }
        var flags: SearchIndexFlags = inLibrary ? .inLibrary : []
        if library.likedIDs.contains(identifier) { flags.insert(.liked) }
        if library.downloadedIDs.contains(identifier) { flags.insert(.downloaded) }
        if recentIDs.contains(identifier) { flags.insert(.recent) }
        guard !flags.isEmpty else { return }
        append(SearchIndexDraft(
            entity: SearchEntity(song: song),
            flags: flags,
            playCount: library.playCounts[identifier] ?? 0,
            lastPlayed: library.lastPlayed[identifier]
        ))
    }

    private mutating func append(_ draft: SearchIndexDraft) {
        guard seen.insert(draft.entity.id).inserted else { return }
        drafts.append(draft)
    }
}

struct SearchIndexStoredRow {
    var id: Int64
    var flags: SearchIndexFlags
    var contentHash: String
    var kindCode: Int64
    var title: String
    var artist: String
    var normTitle: String
    var normArtist: String
    var normAlbum: String
    var normGenre: String

    static let lookup = """
        SELECT id, flags, content_hash, kind, title, artist, norm_title, norm_artist, norm_album, norm_genre \
        FROM entity WHERE entity_id = ?1
        """

    init(_ row: SearchDatabaseRow) {
        id = row.integer(0)
        flags = SearchIndexFlags(rawValue: row.integer(1))
        contentHash = row.text(2)
        kindCode = row.integer(3)
        title = row.text(4)
        artist = row.text(5)
        normTitle = row.text(6)
        normArtist = row.text(7)
        normAlbum = row.text(8)
        normGenre = row.text(9)
    }

    func hasSameText(as record: SearchIndexRecord) -> Bool {
        kindCode == record.kindCode && title == record.entity.title && artist == record.entity.artistName
            && normTitle == record.normTitle && normArtist == record.normArtist
            && normAlbum == record.normAlbum && normGenre == record.normGenre
    }
}

extension SearchIndex {
    static let libraryBatchSize = 300
    static let catalogBatchSize = 200
    static let draftChunkSize = 1_000
    static let pruneBatchLimit = 2_000
    static let memoryCatalogLimit = 2_000

    func runSynchronization(_ library: SearchLibrarySnapshot) async {
        let clock = ContinuousClock()
        let start = clock.now
        var builder = SearchLibraryDraftBuilder(library: library)
        guard let database else {
            await rebuildMemoryIndex(&builder, revision: library.revision)
            SearchDiagnostics.shared.record(.indexMaintenance, duration: clock.now - start)
            return
        }
        var isWriting = false
        do {
            if synchronizedRevision == library.revision, try isLibraryCurrent(library.revision, in: database) { return }
            while !builder.isFinished {
                builder.advance(by: Self.draftChunkSize)
                await Task.yield()
                if Task.isCancelled { return }
            }
            let drafts = builder.drafts
            let stored = try database.query("SELECT entity_id, content_hash FROM entity WHERE (flags & 23) != 0") { row in
                (row.text(0), row.text(1))
            }
            let storedHashes = Dictionary(stored, uniquingKeysWith: { first, _ in first })
            let desired = Set(drafts.map(\.entity.id))
            let changed = drafts.filter { storedHashes[$0.entity.id] != $0.contentHash }
            let removed = storedHashes.keys.filter { !desired.contains($0) }
            if !changed.isEmpty || !removed.isEmpty {
                beginWrites(in: database)
                isWriting = true
                var offset = 0
                while offset < changed.count {
                    let batch = changed[offset..<min(changed.count, offset + Self.libraryBatchSize)]
                    let now = Date().timeIntervalSince1970
                    try database.transaction {
                        for draft in batch {
                            try write(draft, asCatalog: false, now: now, in: database)
                        }
                    }
                    offset += Self.libraryBatchSize
                    await Task.yield()
                    if Task.isCancelled {
                        endWrites()
                        return
                    }
                }
                offset = 0
                while offset < removed.count {
                    let batch = removed[offset..<min(removed.count, offset + Self.libraryBatchSize)]
                    try database.transaction {
                        for identifier in batch {
                            try detachFromLibrary(identifier, in: database)
                        }
                    }
                    offset += Self.libraryBatchSize
                    await Task.yield()
                    if Task.isCancelled {
                        endWrites()
                        return
                    }
                }
            }
            try database.transaction {
                try database.setMeta(SearchDatabaseSchema.MetaKey.libraryRevision, String(library.revision))
                try database.setMeta(SearchDatabaseSchema.MetaKey.libraryCount, String(drafts.count))
            }
            if isWriting { endWrites() }
            synchronizedRevision = library.revision
            hasSynchronizedLibrary = true
            SearchDiagnostics.shared.indexEvent("search index synchronized rows", value: changed.count + removed.count)
        } catch {
            if isWriting { endWrites() }
            handleFailure(error)
        }
        SearchDiagnostics.shared.record(.indexMaintenance, duration: clock.now - start)
    }

    func runCatalogIngest(_ entities: [SearchEntity]) async {
        let clock = ContinuousClock()
        let start = clock.now
        let drafts = entities.enumerated().map { offset, entity in
            SearchIndexDraft(entity: entity, flags: .catalogCached, sourceRank: offset)
        }
        guard let database else {
            memoryIndex.ingest(drafts.map(SearchIndexRecord.init), limit: Self.memoryCatalogLimit)
            return
        }
        beginWrites(in: database)
        do {
            var offset = 0
            while offset < drafts.count {
                let batch = drafts[offset..<min(drafts.count, offset + Self.catalogBatchSize)]
                let now = Date().timeIntervalSince1970
                try database.transaction {
                    for draft in batch {
                        try write(draft, asCatalog: true, now: now, in: database)
                    }
                }
                offset += Self.catalogBatchSize
                if offset < drafts.count {
                    await Task.yield()
                    if Task.isCancelled { break }
                }
            }
            try pruneCatalog(in: database)
            endWrites()
        } catch {
            endWrites()
            handleFailure(error)
        }
        SearchDiagnostics.shared.record(.indexMaintenance, duration: clock.now - start)
    }

    func pruneCatalog(in database: SearchDatabase) throws {
        let count = Int(try database.scalarInteger("SELECT COUNT(*) FROM entity WHERE (flags & 23) = 0"))
        let excess = count - max(0, configuration.maxIndexedCatalogEntities)
        guard excess > 0 else { return }
        let identifiers = try database.query(
            "SELECT entity_id FROM entity WHERE (flags & 23) = 0 ORDER BY updated_at ASC LIMIT ?1",
            [.int(min(excess, Self.pruneBatchLimit))]
        ) { $0.text(0) }
        try database.transaction {
            for identifier in identifiers {
                guard let existing = try storedRow(identifier, in: database) else { continue }
                try deleteRow(existing, in: database)
            }
        }
    }

    private func isLibraryCurrent(_ revision: Int, in database: SearchDatabase) throws -> Bool {
        guard try database.meta(SearchDatabaseSchema.MetaKey.libraryRevision) == String(revision),
              let expected = try database.meta(SearchDatabaseSchema.MetaKey.libraryCount).flatMap(Int64.init) else {
            return false
        }
        return try database.scalarInteger("SELECT COUNT(*) FROM entity WHERE (flags & 23) != 0") == expected
    }

    private func rebuildMemoryIndex(_ builder: inout SearchLibraryDraftBuilder, revision: Int) async {
        if synchronizedRevision == revision, !memoryIndex.isLibraryEmpty { return }
        while !builder.isFinished {
            builder.advance(by: Self.draftChunkSize)
            await Task.yield()
            if Task.isCancelled { return }
        }
        var records: [SearchIndexRecord] = []
        records.reserveCapacity(builder.drafts.count)
        for (offset, draft) in builder.drafts.enumerated() {
            records.append(SearchIndexRecord(draft))
            if offset % Self.draftChunkSize == Self.draftChunkSize - 1 {
                await Task.yield()
                if Task.isCancelled { return }
            }
        }
        memoryIndex.replaceLibrary(records)
        synchronizedRevision = revision
        hasSynchronizedLibrary = true
    }

    private func storedRow(_ identifier: String, in database: SearchDatabase) throws -> SearchIndexStoredRow? {
        try database.first(SearchIndexStoredRow.lookup, [.text(identifier)]) { SearchIndexStoredRow($0) }
    }

    private func write(_ draft: SearchIndexDraft, asCatalog: Bool, now: Double, in database: SearchDatabase) throws {
        let existing = try storedRow(draft.entity.id, in: database)
        if asCatalog, let existing {
            if !existing.flags.isDisjoint(with: .libraryMask) {
                if !existing.flags.contains(.catalogCached) {
                    try database.run("UPDATE entity SET flags = flags | 8 WHERE id = ?1", [.integer(existing.id)])
                }
                return
            }
            if existing.contentHash == draft.contentHash {
                try database.run("UPDATE entity SET updated_at = ?1 WHERE id = ?2", [.real(now), .integer(existing.id)])
                return
            }
        }
        let record = SearchIndexRecord(draft)
        let entity = record.entity
        let payload = try encoder.encode(entity)
        var flags = draft.flags
        if let existing, existing.flags.contains(.catalogCached) { flags.insert(.catalogCached) }
        let values: [SearchDatabaseValue] = [
            .integer(record.kindCode), .text(entity.title), .text(entity.artistName), .text(entity.albumName ?? ""),
            .text(entity.genre ?? ""), .optionalInt(entity.releaseYear), .text(record.normTitle), .text(record.normArtist),
            .text(record.normAlbum), .text(record.normGenre), .text(record.compactTitle), .integer(flags.rawValue),
            .int(draft.sourceRank), .int(draft.playCount), .date(draft.lastPlayed), .real(now),
            .text(draft.contentHash), .blob(payload)
        ]
        if let existing {
            let sameText = existing.hasSameText(as: record)
            if !sameText { try removeAuxiliary(existing, in: database) }
            try database.run(
                """
                UPDATE entity SET kind = ?1, title = ?2, artist = ?3, album = ?4, genre = ?5, year = ?6, norm_title = ?7, \
                norm_artist = ?8, norm_album = ?9, norm_genre = ?10, compact_title = ?11, flags = ?12, source_rank = ?13, \
                play_count = ?14, last_played = ?15, updated_at = ?16, content_hash = ?17, payload = ?18 WHERE id = ?19
                """,
                values + [.integer(existing.id)]
            )
            if sameText {
                try insertPhoneticAuxiliary(existing.id, record, in: database)
            } else {
                try insertAuxiliary(existing.id, record, in: database)
            }
        } else {
            try database.run(
                """
                INSERT INTO entity(kind, title, artist, album, genre, year, norm_title, norm_artist, norm_album, norm_genre, \
                compact_title, flags, source_rank, play_count, last_played, updated_at, content_hash, payload, entity_id) \
                VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19)
                """,
                values + [.text(entity.id)]
            )
            try insertAuxiliary(database.lastInsertRowID, record, in: database)
        }
    }

    private func detachFromLibrary(_ identifier: String, in database: SearchDatabase) throws {
        guard let existing = try storedRow(identifier, in: database) else { return }
        if existing.flags.contains(.catalogCached) {
            try database.run(
                "UPDATE entity SET flags = 8, play_count = 0, last_played = NULL, content_hash = '' WHERE id = ?1",
                [.integer(existing.id)]
            )
        } else {
            try deleteRow(existing, in: database)
        }
    }

    private func deleteRow(_ existing: SearchIndexStoredRow, in database: SearchDatabase) throws {
        try removeAuxiliary(existing, in: database)
        try database.run("DELETE FROM entity WHERE id = ?1", [.integer(existing.id)])
    }

    private func insertAuxiliary(_ rowID: Int64, _ record: SearchIndexRecord, in database: SearchDatabase) throws {
        if usesFullText {
            try database.run(
                "INSERT INTO entity_fts(rowid, norm_title, norm_artist, norm_album, norm_genre) VALUES(?1, ?2, ?3, ?4, ?5)",
                [.integer(rowID), .text(record.normTitle), .text(record.normArtist), .text(record.normAlbum), .text(record.normGenre)]
            )
        } else {
            for token in record.tokens {
                try database.run("INSERT OR IGNORE INTO entity_token(token, entity_rowid) VALUES(?1, ?2)", [.text(token), .integer(rowID)])
            }
        }
        for gram in record.grams {
            try database.run("INSERT OR IGNORE INTO trigram(gram, entity_rowid) VALUES(?1, ?2)", [.text(gram), .integer(rowID)])
        }
        try insertPhoneticAuxiliary(rowID, record, in: database)
        for artist in record.artistNames {
            try database.run(
                "INSERT OR REPLACE INTO artist_name(name, entity_rowid, display) VALUES(?1, ?2, ?3)",
                [.text(artist.name), .integer(rowID), .text(artist.display)]
            )
        }
    }

    private func insertPhoneticAuxiliary(_ rowID: Int64, _ record: SearchIndexRecord, in database: SearchDatabase) throws {
        for token in record.phoneticTokenKeys {
            try database.run("INSERT OR IGNORE INTO phonetic_token(token, entity_rowid) VALUES(?1, ?2)", [.text(token), .integer(rowID)])
        }
    }

    private func removeAuxiliary(_ existing: SearchIndexStoredRow, in database: SearchDatabase) throws {
        if usesFullText {
            try database.run(
                """
                INSERT INTO entity_fts(entity_fts, rowid, norm_title, norm_artist, norm_album, norm_genre) \
                VALUES('delete', ?1, ?2, ?3, ?4, ?5)
                """,
                [.integer(existing.id), .text(existing.normTitle), .text(existing.normArtist), .text(existing.normAlbum), .text(existing.normGenre)]
            )
        } else {
            let tokens = SearchIndexRecord.tokens(
                normTitle: existing.normTitle, normArtist: existing.normArtist,
                normAlbum: existing.normAlbum, normGenre: existing.normGenre
            )
            for token in tokens {
                try database.run("DELETE FROM entity_token WHERE token = ?1 AND entity_rowid = ?2", [.text(token), .integer(existing.id)])
            }
        }
        for gram in SearchIndexRecord.grams(normTitle: existing.normTitle, normArtist: existing.normArtist) {
            try database.run("DELETE FROM trigram WHERE gram = ?1 AND entity_rowid = ?2", [.text(gram), .integer(existing.id)])
        }
        for token in SearchIndexRecord.phoneticKeys(normTitle: existing.normTitle, normArtist: existing.normArtist) {
            try database.run("DELETE FROM phonetic_token WHERE token = ?1 AND entity_rowid = ?2", [.text(token), .integer(existing.id)])
        }
        for artist in SearchIndexRecord.artistNames(kindCode: existing.kindCode, title: existing.title, artist: existing.artist) {
            try database.run("DELETE FROM artist_name WHERE name = ?1 AND entity_rowid = ?2", [.text(artist.name), .integer(existing.id)])
        }
    }
}
