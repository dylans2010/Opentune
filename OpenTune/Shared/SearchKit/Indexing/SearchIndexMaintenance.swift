import Foundation

extension SearchIndex {
    static let vacuumMinimumFreePages: Int64 = 64

    func runMaintenance() async {
        guard let database else { return }
        let clock = ContinuousClock()
        let start = clock.now
        beginWrites(in: database)
        do {
            try pruneCatalog(in: database)
            try pruneLyrics(in: database)
            await Task.yield()
            if !Task.isCancelled, usesFullText {
                try database.run("INSERT INTO entity_fts(entity_fts) VALUES('optimize')")
                await Task.yield()
                try database.run("INSERT INTO lyrics_fts(lyrics_fts) VALUES('optimize')")
            }
            await Task.yield()
            if !Task.isCancelled {
                try database.execute("PRAGMA optimize")
                let freePages = try database.scalarInteger("PRAGMA freelist_count")
                let totalPages = try database.scalarInteger("PRAGMA page_count")
                if freePages >= Self.vacuumMinimumFreePages, freePages * 4 >= totalPages {
                    try database.execute("PRAGMA incremental_vacuum(\(freePages))")
                }
                try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
                let entities = try database.scalarInteger("SELECT COUNT(*) FROM entity")
                let lyrics = try database.scalarInteger("SELECT COUNT(*) FROM lyrics")
                try database.transaction {
                    try database.setMeta(SearchDatabaseSchema.MetaKey.lastMaintenance, String(Date().timeIntervalSince1970))
                    try database.setMeta(SearchDatabaseSchema.MetaKey.entityCount, String(entities))
                    try database.setMeta(SearchDatabaseSchema.MetaKey.lyricsCount, String(lyrics))
                }
                SearchDiagnostics.shared.indexEvent("search index maintained entities", value: Int(entities))
            }
            endWrites()
        } catch {
            endWrites()
            handleFailure(error)
        }
        SearchDiagnostics.shared.record(.indexMaintenance, duration: clock.now - start)
    }
}
