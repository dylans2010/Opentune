import Foundation
import SQLite3
import AEFoundation

// MARK: - Records

/// One recording's cached analysis and optimization metadata.
///
/// Profile payloads are stored opaquely (`Data`) plus a schema/state string so this tier never has
/// to depend on the optimization engine's evolving profile type.
public struct AECatalogTrackRecord: Sendable, Codable, Hashable {
    public var contentSHA256: String
    public var trackID: String
    public var analysisVersion: String
    public var analysisBlob: Data?
    public var profileBlob: Data?
    public var profileState: String
    public var updatedAt: Date

    public init(
        contentSHA256: String,
        trackID: String,
        analysisVersion: String = "",
        analysisBlob: Data? = nil,
        profileBlob: Data? = nil,
        profileState: String = "notAnalyzed",
        updatedAt: Date = Date()
    ) {
        self.contentSHA256 = contentSHA256
        self.trackID = trackID
        self.analysisVersion = analysisVersion
        self.analysisBlob = analysisBlob
        self.profileBlob = profileBlob
        self.profileState = profileState
        self.updatedAt = updatedAt
    }
}

/// A durable optimization/analysis job.
public struct AECatalogQueueItem: Sendable, Codable, Hashable, Identifiable {
    public enum State: String, Sendable, Codable, Hashable {
        case pending
        case claimed
        case completed
        case failed
    }

    public var id: Int64
    public var kind: String
    public var priority: Int
    public var payload: Data
    public var dedupeKey: String?
    public var attempts: Int
    public var nextAttemptAt: Date
    public var state: State
    public var lastError: String?

    public init(
        id: Int64 = 0,
        kind: String,
        priority: Int,
        payload: Data,
        dedupeKey: String? = nil,
        attempts: Int = 0,
        nextAttemptAt: Date = Date(),
        state: State = .pending,
        lastError: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        self.payload = payload
        self.dedupeKey = dedupeKey
        self.attempts = attempts
        self.nextAttemptAt = nextAttemptAt
        self.state = state
        self.lastError = lastError
    }
}

// MARK: - Catalog

/// A versioned SQLite (WAL) catalog for recording metadata and a deduplicated job queue.
///
/// All statements use bound parameters. The store is an actor so concurrent callers are serialized
/// onto one connection; no `DispatchQueue.sync` or blocking locks are involved.
public actor AECatalogStore {
    public let directory: URL
    public let databaseURL: URL
    private var db: OpaquePointer?

    public static let latestSchemaVersion = 2

    private struct Migration {
        let version: Int
        let statements: [String]
    }

    private static let migrations: [Migration] = [
        Migration(
            version: 1,
            statements: [
                """
                CREATE TABLE IF NOT EXISTS tracks (
                    content_sha256 TEXT PRIMARY KEY NOT NULL,
                    track_id TEXT NOT NULL DEFAULT '',
                    analysis_version TEXT NOT NULL DEFAULT '',
                    analysis_blob BLOB,
                    profile_blob BLOB,
                    profile_state TEXT NOT NULL DEFAULT 'notAnalyzed',
                    updated_at REAL NOT NULL DEFAULT 0
                );
                """,
                """
                CREATE TABLE IF NOT EXISTS queue (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    kind TEXT NOT NULL,
                    priority INTEGER NOT NULL,
                    payload BLOB NOT NULL,
                    dedupe_key TEXT UNIQUE,
                    attempts INTEGER NOT NULL DEFAULT 0,
                    next_attempt_at REAL NOT NULL,
                    state TEXT NOT NULL DEFAULT 'pending',
                    created_at REAL NOT NULL
                );
                """,
                "CREATE INDEX IF NOT EXISTS queue_ready ON queue(state, next_attempt_at, priority, id);",
            ]
        ),
        Migration(
            version: 2,
            statements: [
                "ALTER TABLE queue ADD COLUMN last_error TEXT;",
                "CREATE INDEX IF NOT EXISTS tracks_updated ON tracks(updated_at);",
            ]
        ),
    ]

    /// Opens (and migrates) the catalog. `migrateThrough` exists so tests and downgrade tooling can
    /// stop at an older schema without hand-writing SQL.
    public init(
        directory: URL,
        migrateThrough targetVersion: Int = AECatalogStore.latestSchemaVersion
    ) throws(AEError) {
        guard targetVersion >= 1, targetVersion <= Self.latestSchemaVersion else {
            throw .limit("Unsupported catalog schema version \(targetVersion).")
        }
        self.directory = directory
        databaseURL = directory.appendingPathComponent("catalog.sqlite")

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle { sqlite3_close(handle) }
            throw .io("Unable to open the Audio Experience catalog: \(message).")
        }
        db = handle

        do {
            try Self.execute(handle, "PRAGMA journal_mode=WAL;")
            try Self.execute(handle, "PRAGMA synchronous=NORMAL;")
            try Self.execute(handle, "PRAGMA foreign_keys=ON;")
            try Self.execute(handle, "PRAGMA busy_timeout=5000;")
            try Self.execute(
                handle,
                "CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, applied_at REAL NOT NULL);"
            )
            try Self.migrate(handle, through: targetVersion)
        } catch {
            sqlite3_close(handle)
            db = nil
            throw error
        }
    }

    /// Closes the connection; safe to call before reopening the same directory.
    ///
    /// There is deliberately no `deinit` close: Swift 6 forbids touching the non-Sendable SQLite
    /// handle from a nonisolated deinit. Callers own the lifetime and call `close()`.
    /// Reopening the same directory while an old handle is still open is safe (SQLite serializes
    /// writers with the busy timeout) but wastes a connection.
    public func close() {
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
    }

    // MARK: Introspection

    public func schemaVersion() throws(AEError) -> Int {
        try scalarInt("SELECT COALESCE(MAX(version), 0) FROM schema_migrations;")
    }

    public func journalMode() throws(AEError) -> String {
        let handle = try connection()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "PRAGMA journal_mode;", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw failure("Unable to read the journal mode.")
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
            throw failure("The journal mode query returned no row.")
        }
        return String(cString: text)
    }

    public func trackCount() throws(AEError) -> Int {
        try scalarInt("SELECT COUNT(*) FROM tracks;")
    }

    public func queueCount(state: AECatalogQueueItem.State? = nil) throws(AEError) -> Int {
        if let state {
            return try scalarInt("SELECT COUNT(*) FROM queue WHERE state = \(quoted(state.rawValue));")
        }
        return try scalarInt("SELECT COUNT(*) FROM queue;")
    }

    // MARK: Tracks

    public func upsertTrack(_ record: AECatalogTrackRecord) throws(AEError) {
        let handle = try connection()
        let sql = """
            INSERT INTO tracks (content_sha256, track_id, analysis_version, analysis_blob, profile_blob, profile_state, updated_at)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
            ON CONFLICT(content_sha256) DO UPDATE SET
                track_id = excluded.track_id,
                analysis_version = excluded.analysis_version,
                analysis_blob = COALESCE(excluded.analysis_blob, tracks.analysis_blob),
                profile_blob = COALESCE(excluded.profile_blob, tracks.profile_blob),
                profile_state = excluded.profile_state,
                updated_at = excluded.updated_at;
            """
        let statement = try prepare(sql, handle: handle)
        defer { sqlite3_finalize(statement) }
        try bindText(statement, 1, record.contentSHA256)
        try bindText(statement, 2, record.trackID)
        try bindText(statement, 3, record.analysisVersion)
        try bindData(statement, 4, record.analysisBlob)
        try bindData(statement, 5, record.profileBlob)
        try bindText(statement, 6, record.profileState)
        sqlite3_bind_double(statement, 7, record.updatedAt.timeIntervalSince1970)
        try stepDone(statement, context: "upserting a catalog track")
    }

    public func track(contentSHA256 digest: String) throws(AEError) -> AECatalogTrackRecord? {
        let handle = try connection()
        let statement = try prepare(
            """
            SELECT content_sha256, track_id, analysis_version, analysis_blob, profile_blob, profile_state, updated_at
            FROM tracks WHERE content_sha256 = ?1;
            """,
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        try bindText(statement, 1, digest)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Self.track(from: statement)
    }

    /// Tracks that still need analysis, oldest update first, with a hard bound.
    public func tracksNeedingAnalysis(limit: Int = 256) throws(AEError) -> [AECatalogTrackRecord] {
        guard limit > 0 else { return [] }
        let handle = try connection()
        let statement = try prepare(
            """
            SELECT content_sha256, track_id, analysis_version, analysis_blob, profile_blob, profile_state, updated_at
            FROM tracks WHERE analysis_blob IS NULL
            ORDER BY updated_at ASC LIMIT ?1;
            """,
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(limit))
        var records: [AECatalogTrackRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            records.append(Self.track(from: statement))
        }
        return records
    }

    public func allTracks(limit: Int = 10_000) throws(AEError) -> [AECatalogTrackRecord] {
        guard limit > 0 else { return [] }
        let handle = try connection()
        let statement = try prepare(
            """
            SELECT content_sha256, track_id, analysis_version, analysis_blob, profile_blob, profile_state, updated_at
            FROM tracks ORDER BY updated_at DESC LIMIT ?1;
            """,
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(limit))
        var records: [AECatalogTrackRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            records.append(Self.track(from: statement))
        }
        return records
    }

    public func setProfileState(
        _ state: String,
        profileBlob: Data?,
        for digest: String,
        updatedAt: Date = Date()
    ) throws(AEError) {
        let handle = try connection()
        let statement = try prepare(
            """
            UPDATE tracks SET profile_state = ?1, profile_blob = COALESCE(?2, profile_blob), updated_at = ?3
            WHERE content_sha256 = ?4;
            """,
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        try bindText(statement, 1, state)
        try bindData(statement, 2, profileBlob)
        sqlite3_bind_double(statement, 3, updatedAt.timeIntervalSince1970)
        try bindText(statement, 4, digest)
        try stepDone(statement, context: "updating a profile state")
        guard changeCount == 1 else {
            throw AEError(code: .notFound, message: "No catalog track with digest \(digest).")
        }
    }

    public func removeTrack(contentSHA256 digest: String) throws(AEError) {
        let handle = try connection()
        let statement = try prepare("DELETE FROM tracks WHERE content_sha256 = ?1;", handle: handle)
        defer { sqlite3_finalize(statement) }
        try bindText(statement, 1, digest)
        try stepDone(statement, context: "removing a catalog track")
    }

    // MARK: Queue

    /// Enqueues a job. A repeated `dedupeKey` returns the existing row's id instead of adding one.
    @discardableResult
    public func enqueue(
        kind: String,
        priority: Int,
        payload: Data,
        dedupeKey: String? = nil,
        now: Date = Date()
    ) throws(AEError) -> Int64 {
        let handle = try connection()
        let statement = try prepare(
            """
            INSERT INTO queue (kind, priority, payload, dedupe_key, attempts, next_attempt_at, state, created_at)
            VALUES (?1, ?2, ?3, ?4, 0, ?5, 'pending', ?6)
            ON CONFLICT(dedupe_key) DO NOTHING;
            """,
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        try bindText(statement, 1, kind)
        sqlite3_bind_int(statement, 2, Int32(priority))
        try bindData(statement, 3, payload)
        try bindText(statement, 4, dedupeKey)
        sqlite3_bind_double(statement, 5, now.timeIntervalSince1970)
        sqlite3_bind_double(statement, 6, now.timeIntervalSince1970)
        try stepDone(statement, context: "enqueuing a job")
        if sqlite3_changes(handle) == 0, let dedupeKey {
            guard let existing = try queueID(dedupeKey: dedupeKey) else {
                throw AEError(code: .internalFailure, message: "Deduplicated job vanished.")
            }
            return existing
        }
        return sqlite3_last_insert_rowid(handle)
    }

    public func queueItem(id: Int64) throws(AEError) -> AECatalogQueueItem? {
        let handle = try connection()
        let statement = try prepare(Self.queueSelect + " WHERE id = ?1;", handle: handle)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Self.queueItem(from: statement)
    }

    /// Atomically claims the highest-priority runnable job.
    public func claimNext(now: Date = Date()) throws(AEError) -> AECatalogQueueItem? {
        let handle = try connection()
        try begin(handle)
        do {
            let select = try prepare(
                Self.queueSelect
                    + " WHERE state = 'pending' AND next_attempt_at <= ?1 ORDER BY priority ASC, id ASC LIMIT 1;",
                handle: handle
            )
            try bindDate(select, 1, now)
            defer { sqlite3_finalize(select) }
            guard sqlite3_step(select) == SQLITE_ROW else {
                try commit(handle)
                return nil
            }
            var item = Self.queueItem(from: select)
            let update = try prepare("UPDATE queue SET state = 'claimed' WHERE id = ?1;", handle: handle)
            defer { sqlite3_finalize(update) }
            sqlite3_bind_int64(update, 1, item.id)
            try stepDone(update, context: "claiming a job")
            try commit(handle)
            item.state = .claimed
            return item
        } catch {
            try? rollback(handle)
            throw error
        }
    }

    public func complete(id: Int64, now: Date = Date()) throws(AEError) {
        let handle = try connection()
        let statement = try prepare(
            "UPDATE queue SET state = 'completed', next_attempt_at = ?1 WHERE id = ?2;",
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        try bindDate(statement, 1, now)
        sqlite3_bind_int64(statement, 2, id)
        try stepDone(statement, context: "completing a job")
    }

    /// Records a failure and applies exponential backoff. The job becomes `.failed` once
    /// `attempts` reaches `maxAttempts`.
    @discardableResult
    public func fail(
        id: Int64,
        error: String,
        now: Date = Date(),
        maxAttempts: Int = 5,
        baseDelaySeconds: Double = 30
    ) throws(AEError) -> AECatalogQueueItem.State {
        let handle = try connection()
        try begin(handle)
        do {
            let select = try prepare("SELECT attempts FROM queue WHERE id = ?1;", handle: handle)
            defer { sqlite3_finalize(select) }
            sqlite3_bind_int64(select, 1, id)
            guard sqlite3_step(select) == SQLITE_ROW else {
                try commit(handle)
                throw AEError(code: .notFound, message: "No queue job \(id).")
            }
            let attempts = Int(sqlite3_column_int(select, 0)) + 1
            let state: AECatalogQueueItem.State = attempts >= maxAttempts ? .failed : .pending
            let exponent = min(max(attempts - 1, 0), 16)
            let delay = min(baseDelaySeconds * pow(2, Double(exponent)), 3_600)
            let next = now.addingTimeInterval(state == .failed ? 0 : delay)

            let update = try prepare(
                "UPDATE queue SET attempts = ?1, last_error = ?2, state = ?3, next_attempt_at = ?4 WHERE id = ?5;",
                handle: handle
            )
            defer { sqlite3_finalize(update) }
            sqlite3_bind_int(update, 1, Int32(attempts))
            try bindText(update, 2, String(error.prefix(2_000)))
            try bindText(update, 3, state.rawValue)
            try bindDate(update, 4, next)
            sqlite3_bind_int64(update, 5, id)
            try stepDone(update, context: "failing a job")
            try commit(handle)
            return state
        } catch {
            try? rollback(handle)
            throw Self.normalized(error)
        }
    }

    public func requeue(id: Int64, now: Date = Date()) throws(AEError) {
        let handle = try connection()
        let statement = try prepare(
            "UPDATE queue SET state = 'pending', next_attempt_at = ?1 WHERE id = ?2;",
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        try bindDate(statement, 1, now)
        sqlite3_bind_int64(statement, 2, id)
        try stepDone(statement, context: "requeuing a job")
    }

    /// Startup recovery: jobs claimed by a previous process are made runnable again.
    public func recoverClaims(olderThan seconds: Double = 0, now: Date = Date()) throws(AEError) -> Int {
        let handle = try connection()
        let cutoff = now.addingTimeInterval(-max(0, seconds))
        let statement = try prepare(
            "UPDATE queue SET state = 'pending', next_attempt_at = ?1 WHERE state = 'claimed' AND created_at <= ?2;",
            handle: handle
        )
        defer { sqlite3_finalize(statement) }
        try bindDate(statement, 1, now)
        sqlite3_bind_double(statement, 2, cutoff.timeIntervalSince1970)
        try stepDone(statement, context: "recovering claimed jobs")
        return Int(sqlite3_changes(handle))
    }

    public func removeQueueItem(id: Int64) throws(AEError) {
        let handle = try connection()
        let statement = try prepare("DELETE FROM queue WHERE id = ?1;", handle: handle)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        try stepDone(statement, context: "removing a job")
    }

    /// Removes orphan temp files left by interrupted catalog writes and checkpoints the WAL.
    @discardableResult
    public func recoverJournal() throws(AEError) -> Int {
        let handle = try connection()
        try Self.execute(handle, "PRAGMA wal_checkpoint(TRUNCATE);")
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        var removed = 0
        for url in contents where url.lastPathComponent.hasPrefix("catalog.sqlite.tmp-") {
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Runs `PRAGMA integrity_check` and returns the raw verdict.
    public func integrityCheck() throws(AEError) -> String {
        let handle = try connection()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "PRAGMA integrity_check;", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw failure("Unable to run the integrity check.")
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
            throw failure("The integrity check returned no row.")
        }
        return String(cString: text)
    }

    public func databaseBytes() -> Int64 {
        var total: Int64 = 0
        for suffix in ["", "-wal", "-shm"] {
            let url = URL(fileURLWithPath: databaseURL.path + suffix)
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            total += (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        return total
    }

    // MARK: Internals

    private static let queueSelect = """
        SELECT id, kind, priority, payload, dedupe_key, attempts, next_attempt_at, state, COALESCE(last_error, '')
        FROM queue
        """

    private var changeCount: Int32 {
        guard let db else { return 0 }
        return sqlite3_changes(db)
    }

    private func connection() throws(AEError) -> OpaquePointer {
        guard let db else {
            throw AEError(code: .invalidState, message: "The catalog connection is closed.")
        }
        return db
    }

    private func failure(_ context: String) -> AEError {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "connection closed"
        return AEError(code: .ioFailure, message: "\(context) SQLite error: \(message).")
    }

    private func prepare(_ sql: String, handle: OpaquePointer) throws(AEError) -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw failure("Unable to prepare a statement")
        }
        return statement
    }

    private func stepDone(_ statement: OpaquePointer, context: String) throws(AEError) {
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw failure("Error \(context)")
        }
    }

    private func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String?) throws(AEError) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard value.withCString({ sqlite3_bind_text(statement, index, $0, -1, transient) }) == SQLITE_OK else {
            throw failure("Unable to bind text at index \(index)")
        }
    }

    private func bindData(_ statement: OpaquePointer, _ index: Int32, _ value: Data?) throws(AEError) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let status = value.withUnsafeBytes { raw -> Int32 in
            sqlite3_bind_blob(statement, index, raw.baseAddress, Int32(value.count), transient)
        }
        guard status == SQLITE_OK else { throw failure("Unable to bind data at index \(index)") }
    }

    private func bindDate(_ statement: OpaquePointer, _ index: Int32, _ value: Date) throws(AEError) {
        sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
    }

    private func begin(_ handle: OpaquePointer) throws(AEError) {
        try Self.execute(handle, "BEGIN IMMEDIATE;")
    }

    private func commit(_ handle: OpaquePointer) throws(AEError) {
        try Self.execute(handle, "COMMIT;")
    }

    private func rollback(_ handle: OpaquePointer) throws(AEError) {
        try Self.execute(handle, "ROLLBACK;")
    }

    private func scalarInt(_ sql: String) throws(AEError) -> Int {
        let handle = try connection()
        let statement = try prepare(sql, handle: handle)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func queueID(dedupeKey: String) throws(AEError) -> Int64? {
        let handle = try connection()
        let statement = try prepare("SELECT id FROM queue WHERE dedupe_key = ?1 LIMIT 1;", handle: handle)
        defer { sqlite3_finalize(statement) }
        try bindText(statement, 1, dedupeKey)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(statement, 0)
    }

    private func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private static func execute(_ handle: OpaquePointer, _ sql: String) throws(AEError) {
        var errorPointer: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(handle, sql, nil, nil, &errorPointer)
        guard status == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            sqlite3_free(errorPointer)
            throw AEError(code: .ioFailure, message: "SQLite: \(message).")
        }
        sqlite3_free(errorPointer)
    }

    private static func migrate(_ handle: OpaquePointer, through target: Int) throws(AEError) {
        var applied = Set<Int>()
        var appliedStatement: OpaquePointer?
        if sqlite3_prepare_v2(handle, "SELECT version FROM schema_migrations;", -1, &appliedStatement, nil) == SQLITE_OK,
           let appliedStatement {
            while sqlite3_step(appliedStatement) == SQLITE_ROW {
                applied.insert(Int(sqlite3_column_int(appliedStatement, 0)))
            }
            sqlite3_finalize(appliedStatement)
        } else {
            throw AEError(code: .ioFailure, message: "Unable to read applied migrations.")
        }

        for migration in migrations where migration.version <= target && !applied.contains(migration.version) {
            try execute(handle, "BEGIN IMMEDIATE;")
            do {
                for statement in migration.statements {
                    try execute(handle, statement)
                }
                var insert: OpaquePointer?
                guard sqlite3_prepare_v2(
                    handle,
                    "INSERT INTO schema_migrations(version, applied_at) VALUES (?1, ?2);",
                    -1,
                    &insert,
                    nil
                ) == SQLITE_OK, let insert else {
                    throw AEError(code: .ioFailure, message: "Unable to record a migration.")
                }
                sqlite3_bind_int(insert, 1, Int32(migration.version))
                sqlite3_bind_double(insert, 2, Date().timeIntervalSince1970)
                guard sqlite3_step(insert) == SQLITE_DONE else {
                    let message = String(cString: sqlite3_errmsg(handle))
                    sqlite3_finalize(insert)
                    throw AEError(code: .ioFailure, message: "Migration \(migration.version) failed: \(message).")
                }
                sqlite3_finalize(insert)
                try execute(handle, "COMMIT;")
            } catch {
                try? execute(handle, "ROLLBACK;")
                throw normalized(error)
            }
        }
    }

    private static func normalized(_ error: any Error) -> AEError {
        if let typed = error as? AEError { return typed }
        return AEError(code: .internalFailure, message: String(describing: error))
    }

    private static func track(from statement: OpaquePointer) -> AECatalogTrackRecord {
        AECatalogTrackRecord(
            contentSHA256: text(statement, 0) ?? "",
            trackID: text(statement, 1) ?? "",
            analysisVersion: text(statement, 2) ?? "",
            analysisBlob: blob(statement, 3),
            profileBlob: blob(statement, 4),
            profileState: text(statement, 5) ?? "notAnalyzed",
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6))
        )
    }

    private static func queueItem(from statement: OpaquePointer) -> AECatalogQueueItem {
        AECatalogQueueItem(
            id: sqlite3_column_int64(statement, 0),
            kind: text(statement, 1) ?? "",
            priority: Int(sqlite3_column_int(statement, 2)),
            payload: blob(statement, 3) ?? Data(),
            dedupeKey: text(statement, 4),
            attempts: Int(sqlite3_column_int(statement, 5)),
            nextAttemptAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6)),
            state: AECatalogQueueItem.State(rawValue: text(statement, 7) ?? "pending") ?? .pending,
            lastError: text(statement, 8).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    private static func text(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, index)
        else { return nil }
        return String(cString: pointer)
    }

    private static func blob(_ statement: OpaquePointer, _ index: Int32) -> Data? {
        guard sqlite3_column_type(statement, index) == SQLITE_BLOB,
              let pointer = sqlite3_column_blob(statement, index)
        else { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0 else { return Data() }
        return Data(bytes: pointer, count: count)
    }
}
