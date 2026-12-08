import Foundation
import OpenTuneCore

extension SearchIndex {
    static let lyricsLikeScanLimit = 200

    private static let lyricsColumns = """
        l.id, l.payload, l.text, l.translated, l.norm_text, l.norm_translated, \
        COALESCE(e.flags, 0), COALESCE(e.play_count, 0), e.last_played
        """
    private static let lyricsFullText = """
        SELECT \(lyricsColumns) FROM lyrics_fts JOIN lyrics l ON l.id = lyrics_fts.rowid \
        LEFT JOIN entity e ON e.entity_id = 'song:' || l.video_id \
        WHERE lyrics_fts MATCH ?1 ORDER BY bm25(lyrics_fts, 2.0, 1.0) LIMIT ?2
        """
    private static let lyricsLike = """
        SELECT \(lyricsColumns) FROM lyrics l LEFT JOIN entity e ON e.entity_id = 'song:' || l.video_id \
        WHERE l.norm_text LIKE ?1 ESCAPE '\\' OR l.norm_translated LIKE ?1 ESCAPE '\\' \
        ORDER BY l.updated_at DESC LIMIT ?2
        """

    private struct LyricsRow {
        var id: Int64
        var payload: Data
        var text: String
        var translated: String?
        var normText: String
        var normTranslated: String
        var flags: SearchIndexFlags
        var playCount: Int
        var lastPlayed: Date?

        init(_ row: SearchDatabaseRow) {
            id = row.integer(0)
            payload = row.blob(1)
            text = row.text(2)
            translated = row.optionalText(3)
            normText = row.text(4)
            normTranslated = row.text(5)
            flags = SearchIndexFlags(rawValue: row.integer(6))
            playCount = row.int(7)
            lastPlayed = row.date(8)
        }
    }

    func storeLyrics(for song: Song, text: String, translatedText: String?) {
        guard !song.videoId.isEmpty else { return }
        let lyrics = LyricsSnippetBuilder.prepared(text)
        guard !lyrics.normalized.isEmpty else { return }
        let translated = translatedText.map(LyricsSnippetBuilder.prepared).flatMap { $0.normalized.isEmpty ? nil : $0 }
        let hash = Lyrics.contentHash(for: lyrics.original + "\u{1F}" + (translated?.original ?? ""))
        let entity = SearchEntity(song: song)
        guard let database else {
            memoryIndex.storeLyrics(
                SearchMemoryLyrics(entity: entity, lyrics: lyrics, translated: translated, contentHash: hash),
                limit: min(configuration.maxIndexedLyrics, SearchMemoryIndex.lyricsLimit)
            )
            return
        }
        do {
            let existing = try database.first("SELECT id, content_hash FROM lyrics WHERE video_id = ?1", [.text(song.videoId)]) { row in
                (id: row.integer(0), hash: row.text(1))
            }
            if existing?.hash == hash { return }
            let payload = try encoder.encode(entity)
            try database.transaction {
                if let existing { try deleteLyrics(existing.id, in: database) }
                try database.run(
                    """
                    INSERT INTO lyrics(video_id, title, artist, payload, text, translated, norm_text, norm_translated, updated_at, content_hash) \
                    VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
                    """,
                    [
                        .text(song.videoId), .text(song.title), .text(song.artist), .blob(payload), .text(lyrics.original),
                        translated.map { .text($0.original) } ?? .null, .text(lyrics.normalized), .text(translated?.normalized ?? ""),
                        .real(Date().timeIntervalSince1970), .text(hash)
                    ]
                )
                if usesFullText {
                    try database.run(
                        "INSERT INTO lyrics_fts(rowid, norm_text, norm_translated) VALUES(?1, ?2, ?3)",
                        [.integer(database.lastInsertRowID), .text(lyrics.normalized), .text(translated?.normalized ?? "")]
                    )
                }
                try pruneLyrics(in: database)
            }
        } catch {
            handleFailure(error)
        }
    }

    func findLyrics(_ query: SearchAnalyzedQuery, limit: Int) -> [SearchCandidate] {
        let terms = LyricsQueryTerms(query: query)
        guard !terms.isEmpty else { return [] }
        guard let database else { return memoryIndex.searchLyrics(terms, limit: limit) }
        do {
            var seen = Set<Int64>()
            var results: [SearchCandidate] = []
            func absorb(_ rows: [LyricsRow], phraseMatched: Bool, verifying: Bool) {
                for row in rows where results.count < limit && !seen.contains(row.id) {
                    if verifying, !terms.isSatisfied(byNormalized: row.normText), !terms.isSatisfied(byNormalized: row.normTranslated) {
                        continue
                    }
                    guard let match = LyricsSnippetBuilder.bestMatch(original: row.text, translated: row.translated, terms: terms, phraseMatched: phraseMatched),
                          let entity = try? decoder.decode(SearchEntity.self, from: row.payload) else { continue }
                    seen.insert(row.id)
                    results.append(SearchCandidate(
                        entity: entity, source: .lyrics, lyricSnippet: match.snippet, lyricMatchQuality: match.quality,
                        signals: row.flags.signals(playCount: row.playCount, lastPlayed: row.lastPlayed)
                    ))
                }
            }
            if usesFullText {
                if let phrase = terms.phraseExpression {
                    absorb(try database.query(Self.lyricsFullText, [.text(phrase), .int(limit)]) { LyricsRow($0) }, phraseMatched: true, verifying: false)
                }
                if Task.isCancelled { return [] }
                if !terms.requiresPhrase, results.count < limit {
                    absorb(try database.query(Self.lyricsFullText, [.text(terms.prefixExpression), .int(limit)]) { LyricsRow($0) }, phraseMatched: false, verifying: false)
                }
            }
            if results.count < limit, !usesFullText || terms.isUnsegmented, !Task.isCancelled {
                let needle = terms.requiresPhrase ? (terms.phrases.first?.joined(separator: " ") ?? terms.longestToken) : terms.longestToken
                let pattern = SearchIndexQueryBuilder.likePattern(containing: needle)
                let rows = try database.query(Self.lyricsLike, [.text(pattern), .int(Self.lyricsLikeScanLimit)]) { LyricsRow($0) }
                absorb(rows, phraseMatched: false, verifying: true)
            }
            return results.enumerated()
                .sorted { lhs, rhs in
                    let left = lhs.element.lyricMatchQuality ?? 0
                    let right = rhs.element.lyricMatchQuality ?? 0
                    return left != right ? left > right : lhs.offset < rhs.offset
                }
                .map(\.element)
        } catch {
            handleFailure(error)
            return []
        }
    }

    func indexedLyricsVideoIDs() -> Set<String> {
        ensurePrepared()
        guard let database else { return memoryIndex.lyricsVideoIDs }
        do {
            return Set(try database.query("SELECT video_id FROM lyrics") { $0.text(0) })
        } catch {
            handleFailure(error)
            return []
        }
    }

    func pruneLyrics(in database: SearchDatabase) throws {
        let count = Int(try database.scalarInteger("SELECT COUNT(*) FROM lyrics"))
        let excess = count - max(0, configuration.maxIndexedLyrics)
        guard excess > 0 else { return }
        let identifiers = try database.query("SELECT id FROM lyrics ORDER BY updated_at ASC LIMIT ?1", [.int(excess)]) { $0.integer(0) }
        try database.transaction {
            for identifier in identifiers {
                try deleteLyrics(identifier, in: database)
            }
        }
    }

    private func deleteLyrics(_ rowID: Int64, in database: SearchDatabase) throws {
        if usesFullText {
            try database.run(
                """
                INSERT INTO lyrics_fts(lyrics_fts, rowid, norm_text, norm_translated) \
                SELECT 'delete', id, norm_text, norm_translated FROM lyrics WHERE id = ?1
                """,
                [.integer(rowID)]
            )
        }
        try database.run("DELETE FROM lyrics WHERE id = ?1", [.integer(rowID)])
    }
}
