import Foundation
import SQLite3

enum SearchDatabaseSchema {
    static let currentVersion = 3
    static let integrityCheckInterval = 20

    enum MetaKey {
        static let fullText = "fullText"
        static let dirty = "dirty"
        static let launches = "launches"
        static let libraryRevision = "libraryRevision"
        static let libraryCount = "libraryCount"
        static let lastMaintenance = "lastMaintenance"
        static let entityCount = "entityCount"
        static let lyricsCount = "lyricsCount"
    }

    private static let baseStatements = [
        """
        CREATE TABLE entity(
            id INTEGER PRIMARY KEY,
            entity_id TEXT NOT NULL UNIQUE,
            kind INTEGER NOT NULL,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            album TEXT NOT NULL,
            genre TEXT NOT NULL,
            year INTEGER,
            norm_title TEXT NOT NULL,
            norm_artist TEXT NOT NULL,
            norm_album TEXT NOT NULL,
            norm_genre TEXT NOT NULL,
            compact_title TEXT NOT NULL,
            flags INTEGER NOT NULL DEFAULT 0,
            source_rank INTEGER NOT NULL DEFAULT 0,
            play_count INTEGER NOT NULL DEFAULT 0,
            last_played REAL,
            updated_at REAL NOT NULL,
            content_hash TEXT NOT NULL,
            payload BLOB NOT NULL
        )
        """,
        "CREATE INDEX entity_norm_title ON entity(norm_title)",
        "CREATE INDEX entity_norm_artist ON entity(norm_artist)",
        "CREATE INDEX entity_compact_title ON entity(compact_title)",
        "CREATE INDEX entity_catalog_age ON entity(updated_at) WHERE (flags & 23) = 0",
        """
        CREATE TABLE trigram(
            gram TEXT NOT NULL,
            entity_rowid INTEGER NOT NULL,
            PRIMARY KEY(gram, entity_rowid)
        ) WITHOUT ROWID
        """,
        """
        CREATE TABLE artist_name(
            name TEXT NOT NULL,
            entity_rowid INTEGER NOT NULL,
            display TEXT NOT NULL,
            PRIMARY KEY(name, entity_rowid)
        ) WITHOUT ROWID
        """,
        """
        CREATE TABLE lyrics(
            id INTEGER PRIMARY KEY,
            video_id TEXT NOT NULL UNIQUE,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            payload BLOB NOT NULL,
            text TEXT NOT NULL,
            translated TEXT,
            norm_text TEXT NOT NULL,
            norm_translated TEXT NOT NULL,
            updated_at REAL NOT NULL,
            content_hash TEXT NOT NULL
        )
        """,
        "CREATE INDEX lyrics_age ON lyrics(updated_at)",
        "CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID"
    ] + learningStatements + phoneticStatements

    private static let fullTextStatements = [
        """
        CREATE VIRTUAL TABLE entity_fts USING fts5(
            norm_title, norm_artist, norm_album, norm_genre,
            content='entity', content_rowid='id',
            tokenize='unicode61 remove_diacritics 2', prefix='2 3 4'
        )
        """,
        """
        CREATE VIRTUAL TABLE lyrics_fts USING fts5(
            norm_text, norm_translated,
            content='lyrics', content_rowid='id',
            tokenize='unicode61 remove_diacritics 2'
        )
        """
    ]

    private static let tokenStatements = [
        """
        CREATE TABLE entity_token(
            token TEXT NOT NULL,
            entity_rowid INTEGER NOT NULL,
            PRIMARY KEY(token, entity_rowid)
        ) WITHOUT ROWID
        """
    ]

    private static let phoneticStatements = [
        """
        CREATE TABLE phonetic_token(
            token TEXT NOT NULL,
            entity_rowid INTEGER NOT NULL,
            PRIMARY KEY(token, entity_rowid)
        ) WITHOUT ROWID
        """
    ]

    private static let learningStatements = [
        """
        CREATE TABLE learned_selection(
            query_key TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            kind INTEGER NOT NULL,
            artist_key TEXT NOT NULL,
            count INTEGER NOT NULL DEFAULT 1,
            last_at REAL NOT NULL,
            payload BLOB NOT NULL,
            PRIMARY KEY(query_key, entity_id)
        )
        """,
        "CREATE INDEX learned_selection_age ON learned_selection(last_at)"
    ]

    private static let migrations: [Int: [String]] = [
        2: learningStatements,
        3: phoneticStatements + ["UPDATE entity SET content_hash = content_hash || '#v3'"],
    ]

    static func prepare(_ database: SearchDatabase) throws -> Bool {
        let version = Int(try database.scalarInteger("PRAGMA user_version"))
        if version == 0 {
            return try install(in: database)
        }
        guard version > 0, version <= currentVersion else {
            throw SearchDatabaseError(code: SQLITE_SCHEMA, message: "version")
        }
        if version < currentVersion {
            try migrate(database, from: version)
        }
        let usesFullText = try database.meta(MetaKey.fullText) == "1"
        let probe = usesFullText ? "SELECT rowid FROM entity_fts LIMIT 1" : "SELECT entity_rowid FROM entity_token LIMIT 1"
        _ = try database.scalarInteger(probe)
        _ = try database.scalarInteger("SELECT id FROM lyrics LIMIT 1")
        return usesFullText
    }

    static func validate(_ database: SearchDatabase) throws {
        let launches = (try database.meta(MetaKey.launches)).flatMap(Int.init) ?? 0
        let wasDirty = try database.meta(MetaKey.dirty) == "1"
        if wasDirty || (launches > 0 && launches % integrityCheckInterval == 0) {
            let result = try database.scalarText("PRAGMA quick_check(1)")
            guard result == "ok" else {
                throw SearchDatabaseError(code: SQLITE_CORRUPT, message: "integrity")
            }
        }
        try database.transaction {
            try database.setMeta(MetaKey.launches, String(launches + 1))
            try database.setMeta(MetaKey.dirty, "0")
        }
    }

    private static func install(in database: SearchDatabase) throws -> Bool {
        let existing = try database.scalarInteger("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table'")
        guard existing == 0 else {
            throw SearchDatabaseError(code: SQLITE_SCHEMA, message: "unversioned")
        }
        let supportsFullText = fullTextAvailable(in: database)
        try database.transaction {
            for statement in baseStatements {
                try database.execute(statement)
            }
            for statement in supportsFullText ? fullTextStatements : tokenStatements {
                try database.execute(statement)
            }
            try database.setMeta(MetaKey.fullText, supportsFullText ? "1" : "0")
            try database.execute("PRAGMA user_version = \(currentVersion)")
        }
        return supportsFullText
    }

    private static func migrate(_ database: SearchDatabase, from version: Int) throws {
        try database.transaction {
            for target in (version + 1)...currentVersion {
                guard let steps = migrations[target] else {
                    throw SearchDatabaseError(code: SQLITE_SCHEMA, message: "migration")
                }
                for statement in steps {
                    try database.execute(statement)
                }
            }
            try database.execute("PRAGMA user_version = \(currentVersion)")
        }
    }

    private static func fullTextAvailable(in database: SearchDatabase) -> Bool {
        do {
            try database.execute("CREATE VIRTUAL TABLE temp.searchkit_fts_probe USING fts5(value, prefix='2')")
            try database.execute("DROP TABLE temp.searchkit_fts_probe")
            return true
        } catch {
            return false
        }
    }
}

extension SearchDatabase {
    func meta(_ key: String) throws -> String? {
        try scalarText("SELECT value FROM meta WHERE key = ?1", [.text(key)])
    }

    func setMeta(_ key: String, _ value: String) throws {
        try run("INSERT INTO meta(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)])
    }

    func removeMeta(_ key: String) throws {
        try run("DELETE FROM meta WHERE key = ?1", [.text(key)])
    }
}
