import Foundation
import SQLite3

// SQLite's `SQLITE_TRANSIENT` is a C macro that Swift cannot import directly.
private let wlreSQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func wlreCheck(_ code: Int32, _ db: OpaquePointer?, _ context: String) throws {
    guard code == SQLITE_OK || code == SQLITE_DONE || code == SQLITE_ROW else {
        let message = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "sqlite error \(code)"
        throw WLREPersistentStore.StoreError.stepFailed("\(context): \(message) (\(code))")
    }
}

/// Small typed value used for SQLite binding and row access. Keeps the table
/// code readable without pulling in a third-party dependency.
public enum WLRESQLValue: Sendable, Equatable {
    case null
    case int(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

public struct WLRESQLRow: Sendable {
    let values: [WLRESQLValue]

    public func text(_ index: Int) -> String? {
        guard index < values.count else { return nil }
        if case .text(let value) = values[index] { return value }
        return nil
    }

    public func requiredText(_ index: Int) -> String {
        text(index) ?? ""
    }

    public func int64(_ index: Int) -> Int64? {
        guard index < values.count else { return nil }
        switch values[index] {
        case .int(let value): return value
        case .real(let value): return Int64(value)
        case .text(let value): return Int64(value)
        default: return nil
        }
    }

    public func double(_ index: Int) -> Double? {
        guard index < values.count else { return nil }
        switch values[index] {
        case .real(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }

    public func blob(_ index: Int) -> Data? {
        guard index < values.count else { return nil }
        if case .blob(let value) = values[index] { return value }
        return nil
    }

    public func date(_ index: Int) -> Date? {
        guard let millis = double(index) else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }
}

// MARK: - Persisted records

public struct WLRELedgerSummary: Sendable, Equatable {
    public var totalAssets: Int = 0
    public var eligibleAssets: Int = 0
    public var verifiedOfflineAssets: Int = 0
    public var awaitingPreparation: Int = 0
    public var awaitingTransport: Int = 0
    public var awaitingVerification: Int = 0
    public var temporarilyUnavailable: Int = 0
    public var restrictedAssets: Int = 0
    public var downloadedBytes: Int64 = 0
    public var remainingEligibleBytes: Int64 = 0
    public var totalExpectedBytes: Int64 = 0

    public init() {}
}

public struct WLREInventoryMeta: Sendable, Equatable {
    public var accountID: String
    public var deviceID: String
    public var digest: String
    public var libraryRevision: Int64
    public var manifestID: UUID?
    public var entryCount: Int
    public var updatedAt: Date
}

public struct WLREAssetStorageRecord: Codable, Sendable, Equatable {
    public var accountID: String
    public var deviceID: String
    public var assetID: String
    public var assetVersion: String
    public var fileName: String
    public var byteCount: Int64
    public var sha256: String
    public var installedAt: Date
    public var verifiedAt: Date?

    public init(
        accountID: String,
        deviceID: String,
        assetID: String,
        assetVersion: String,
        fileName: String,
        byteCount: Int64,
        sha256: String,
        installedAt: Date = Date(),
        verifiedAt: Date? = nil
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.fileName = fileName
        self.byteCount = byteCount
        self.sha256 = sha256
        self.installedAt = installedAt
        self.verifiedAt = verifiedAt
    }
}

public enum WLREVerificationJobState: String, Codable, Sendable {
    case pending
    case verifying
    case verified
    case installed
    case failed
}

public struct WLREVerificationJob: Codable, Sendable, Equatable {
    public var jobID: UUID
    public var accountID: String
    public var deviceID: String
    public var assetID: String
    public var assetVersion: String
    public var stagedFilePath: String
    public var operationID: UUID?
    public var manifestID: UUID?
    public var expectedByteCount: Int64?
    public var expectedSHA256: String?
    public var state: WLREVerificationJobState
    public var attempts: Int
    public var nextAttemptAt: Date?
    public var failureCategory: WLREFailureCategory?
    public var failureMessage: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        jobID: UUID = UUID(),
        accountID: String,
        deviceID: String,
        assetID: String,
        assetVersion: String,
        stagedFilePath: String,
        operationID: UUID? = nil,
        manifestID: UUID? = nil,
        expectedByteCount: Int64? = nil,
        expectedSHA256: String? = nil,
        state: WLREVerificationJobState = .pending,
        attempts: Int = 0,
        nextAttemptAt: Date? = nil,
        failureCategory: WLREFailureCategory? = nil,
        failureMessage: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.jobID = jobID
        self.accountID = accountID
        self.deviceID = deviceID
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.stagedFilePath = stagedFilePath
        self.operationID = operationID
        self.manifestID = manifestID
        self.expectedByteCount = expectedByteCount
        self.expectedSHA256 = expectedSHA256
        self.state = state
        self.attempts = attempts
        self.nextAttemptAt = nextAttemptAt
        self.failureCategory = failureCategory
        self.failureMessage = failureMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct WLREStorageReservation: Codable, Sendable, Equatable {
    public var reservationID: UUID
    public var accountID: String
    public var deviceID: String
    public var operationID: UUID?
    public var assetID: String?
    public var assetVersion: String?
    public var reservedBytes: Int64
    public var state: String
    public var createdAt: Date
    public var expiresAt: Date

    public init(
        reservationID: UUID = UUID(),
        accountID: String,
        deviceID: String,
        operationID: UUID? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        reservedBytes: Int64,
        state: String = "active",
        createdAt: Date = Date(),
        expiresAt: Date
    ) {
        self.reservationID = reservationID
        self.accountID = accountID
        self.deviceID = deviceID
        self.operationID = operationID
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.reservedBytes = max(0, reservedBytes)
        self.state = state
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }
}

public struct WLREJournalEvent: Codable, Sendable, Equatable {
    public var id: Int64
    public var timestamp: Date
    public var category: String
    public var name: String
    public var correlationID: String?
    public var assetID: String?
    public var operationID: String?
    public var number: Double?
    public var text: String?
}

public struct WLRERecoveryRecord: Codable, Sendable, Equatable {
    public var recoveryID: UUID
    public var accountID: String
    public var deviceID: String
    public var kind: String
    public var detail: String
    public var outcome: String
    public var detectedAt: Date
    public var resolvedAt: Date?
}

public struct WLREPersistedSession: Codable, Sendable, Equatable {
    public var sessionID: UUID
    public var accountID: String
    public var deviceID: String
    public var pairingGeneration: String?
    public var libraryRevision: Int64
    public var state: String
    public var createdAt: Date
    public var updatedAt: Date
}

// MARK: - Store

/// Durable, transactional storage for WatchLibraryReplicationEngine.
///
/// SQLite with WAL, foreign keys, full synchronous commits and a schema
/// migration table. Every public method serialises on one recursive lock, so
/// the store is safe to share between the main actor and background work.
/// State transitions are written inside explicit transactions.
public final class WLREPersistentStore: @unchecked Sendable {
    public enum StoreError: Error, LocalizedError {
        case openFailed(String)
        case stepFailed(String)
        case migrationFailed(String)
        case notOpen
        case encodingFailed(String)

        public var errorDescription: String? {
            switch self {
            case .openFailed(let message): return "Replication store could not be opened: \(message)"
            case .stepFailed(let message): return "Replication store error: \(message)"
            case .migrationFailed(let message): return "Replication store migration failed: \(message)"
            case .notOpen: return "Replication store is closed."
            case .encodingFailed(let message): return "Replication record could not be encoded: \(message)"
            }
        }
    }

    public static let currentSchemaVersion = 1

    public let url: URL
    private let lock = NSRecursiveLock()
    private var db: OpaquePointer?
    private var transactionDepth = 0

    public convenience init(inMemory: Bool = false) throws {
        if inMemory {
            try self.init(url: URL(fileURLWithPath: ":memory:"), createDirectories: false)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let directory = support
                .appendingPathComponent("OpenTune", isDirectory: true)
                .appendingPathComponent("WatchReplication", isDirectory: true)
            try self.init(url: directory.appendingPathComponent("node-local.sqlite"))
        }
    }

    public init(url: URL, createDirectories: Bool = true) throws {
        self.url = url
        if createDirectories, url.path != ":memory:" {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(url.path == ":memory:" ? ":memory:" : url.path, &handle, flags, nil)
        guard code == SQLITE_OK, let handle else {
            let message = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "open error \(code)"
            if let handle { sqlite3_close(handle) }
            throw StoreError.openFailed(message)
        }
        self.db = handle
        sqlite3_busy_timeout(handle, 5_000)
        do {
            try execute("PRAGMA journal_mode=WAL;")
            try execute("PRAGMA synchronous=FULL;")
            try execute("PRAGMA foreign_keys=ON;")
            try migrate()
        } catch {
            sqlite3_close(handle)
            self.db = nil
            throw error
        }
        if url.path != ":memory:" {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = url
            try? mutable.setResourceValues(values)
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
    }

    // MARK: Low-level SQL

    private func database() throws -> OpaquePointer {
        guard let db else { throw StoreError.notOpen }
        return db
    }

    private func execute(_ sql: String) throws {
        let db = try database()
        var errorPointer: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(db, sql, nil, nil, &errorPointer)
        if code != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errorPointer { sqlite3_free(errorPointer) }
            throw StoreError.stepFailed("\(message) [\(sql.prefix(80))]")
        }
    }

    private func bind(_ params: [WLRESQLValue], to statement: OpaquePointer) throws {
        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case .null:
                code = sqlite3_bind_null(statement, index)
            case .int(let number):
                code = sqlite3_bind_int64(statement, index, number)
            case .real(let number):
                code = sqlite3_bind_double(statement, index, number)
            case .text(let text):
                code = sqlite3_bind_text(statement, index, text, -1, wlreSQLiteTransient)
            case .blob(let data):
                if data.isEmpty {
                    code = sqlite3_bind_zeroblob(statement, index, 0)
                } else {
                    code = data.withUnsafeBytes { raw in
                        sqlite3_bind_blob(statement, index, raw.baseAddress, Int32(data.count), wlreSQLiteTransient)
                    }
                }
            }
            if code != SQLITE_OK {
                throw StoreError.stepFailed("bind \(offset): \(String(cString: sqlite3_errmsg(try database())))")
            }
        }
    }

    @discardableResult
    private func run(_ sql: String, _ params: [WLRESQLValue] = []) throws -> Int {
        let db = try database()
        var statement: OpaquePointer?
        try wlreCheck(sqlite3_prepare_v2(db, sql, -1, &statement, nil), db, "prepare")
        guard let statement else { throw StoreError.stepFailed("prepare returned nil") }
        defer { sqlite3_finalize(statement) }
        try bind(params, to: statement)
        let code = sqlite3_step(statement)
        try wlreCheck(code, db, String(sql.prefix(60)))
        return Int(sqlite3_changes(db))
    }

    private func query(_ sql: String, _ params: [WLRESQLValue] = []) throws -> [WLRESQLRow] {
        let db = try database()
        var statement: OpaquePointer?
        try wlreCheck(sqlite3_prepare_v2(db, sql, -1, &statement, nil), db, "prepare")
        guard let statement else { throw StoreError.stepFailed("prepare returned nil") }
        defer { sqlite3_finalize(statement) }
        try bind(params, to: statement)
        var rows: [WLRESQLRow] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                let count = sqlite3_column_count(statement)
                var values: [WLRESQLValue] = []
                values.reserveCapacity(Int(count))
                for column in 0..<count {
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER:
                        values.append(.int(sqlite3_column_int64(statement, column)))
                    case SQLITE_FLOAT:
                        values.append(.real(sqlite3_column_double(statement, column)))
                    case SQLITE_TEXT:
                        if let pointer = sqlite3_column_text(statement, column) {
                            values.append(.text(String(cString: pointer)))
                        } else {
                            values.append(.null)
                        }
                    case SQLITE_BLOB:
                        let length = Int(sqlite3_column_bytes(statement, column))
                        if length > 0, let bytes = sqlite3_column_blob(statement, column) {
                            values.append(.blob(Data(bytes: bytes, count: length)))
                        } else {
                            values.append(.blob(Data()))
                        }
                    default:
                        values.append(.null)
                    }
                }
                rows.append(WLRESQLRow(values: values))
            } else if code == SQLITE_DONE {
                break
            } else {
                try wlreCheck(code, db, String(sql.prefix(60)))
            }
        }
        return rows
    }

    /// Runs `body` inside an immediate transaction. Nested calls join the outer
    /// transaction so callers can compose store operations safely.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        if transactionDepth > 0 {
            return try body()
        }
        try execute("BEGIN IMMEDIATE;")
        transactionDepth = 1
        do {
            let value = try body()
            transactionDepth = 0
            try execute("COMMIT;")
            return value
        } catch {
            transactionDepth = 0
            try? execute("ROLLBACK;")
            throw error
        }
    }

    // MARK: Migrations

    private func migrate() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS schema_migrations (
            version INTEGER PRIMARY KEY,
            applied_at REAL NOT NULL
        );
        """)
        let existing = try query("SELECT COALESCE(MAX(version), 0) FROM schema_migrations;")
        let version = Int(existing.first?.int64(0) ?? 0)
        guard version < Self.currentSchemaVersion else { return }
        do {
            try transaction {
                if version < 1 { try migrateToV1() }
                try run("INSERT OR REPLACE INTO schema_migrations (version, applied_at) VALUES (?, ?);", [.int(Int64(Self.currentSchemaVersion)), .real(Date().timeIntervalSince1970 * 1000)])
            }
        } catch {
            throw StoreError.migrationFailed(error.localizedDescription)
        }
    }

    private func migrateToV1() throws {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS replication_sessions (
                session_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                pairing_generation TEXT,
                library_revision INTEGER NOT NULL DEFAULT 0,
                state TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                UNIQUE(account_id, device_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS library_revisions (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                library_revision INTEGER NOT NULL,
                manifest_id TEXT,
                entity_count INTEGER NOT NULL DEFAULT 0,
                asset_count INTEGER NOT NULL DEFAULT 0,
                playlist_count INTEGER NOT NULL DEFAULT 0,
                eligible_bytes INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL,
                created_at REAL NOT NULL,
                PRIMARY KEY(account_id, device_id, library_revision)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS library_entities (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                library_revision INTEGER NOT NULL,
                entity_key TEXT NOT NULL,
                entity_type TEXT NOT NULL,
                entity_id TEXT NOT NULL,
                payload TEXT NOT NULL,
                PRIMARY KEY(account_id, device_id, library_revision, entity_key)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS manifest_roots (
                manifest_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                library_revision INTEGER NOT NULL,
                root_payload TEXT NOT NULL,
                root_digest TEXT NOT NULL,
                page_count INTEGER NOT NULL,
                created_at REAL NOT NULL,
                completed_at REAL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS manifest_pages (
                manifest_id TEXT NOT NULL,
                page_index INTEGER NOT NULL,
                entity_type TEXT NOT NULL,
                digest TEXT NOT NULL,
                page_payload TEXT NOT NULL,
                byte_count INTEGER NOT NULL,
                received_digest TEXT,
                received_at REAL NOT NULL,
                PRIMARY KEY(manifest_id, page_index)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS manifest_page_receipts (
                manifest_id TEXT NOT NULL,
                page_index INTEGER NOT NULL,
                device_id TEXT NOT NULL,
                stage TEXT NOT NULL,
                digest TEXT,
                updated_at REAL NOT NULL,
                PRIMARY KEY(manifest_id, page_index, device_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS desired_assets (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                library_revision INTEGER NOT NULL,
                asset_id TEXT NOT NULL,
                track_id TEXT NOT NULL,
                asset_version TEXT NOT NULL,
                eligibility TEXT NOT NULL,
                expected_byte_count INTEGER,
                expected_sha256 TEXT,
                format TEXT,
                source_key TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY(account_id, device_id, library_revision, track_id, asset_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS asset_dependencies (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                track_id TEXT NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY(account_id, device_id, asset_id, track_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS asset_reference_counts (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                reference_count INTEGER NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY(account_id, device_id, asset_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS asset_ledger (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                track_id TEXT NOT NULL,
                desired_revision INTEGER NOT NULL,
                asset_version TEXT NOT NULL,
                eligibility TEXT NOT NULL,
                preparation_state TEXT NOT NULL,
                transport_state TEXT NOT NULL,
                verification_state TEXT NOT NULL,
                installation_state TEXT NOT NULL,
                expected_byte_count INTEGER,
                received_byte_count INTEGER,
                expected_sha256 TEXT,
                verified_sha256 TEXT,
                source_file_path TEXT,
                destination_file_path TEXT,
                attempt_count INTEGER NOT NULL DEFAULT 0,
                last_error_domain TEXT,
                last_error_code TEXT,
                next_retry_date REAL,
                format TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                verified_at REAL,
                PRIMARY KEY(account_id, device_id, asset_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS asset_preparation_jobs (
                job_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                asset_version TEXT NOT NULL,
                state TEXT NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                next_attempt_at REAL,
                source_path TEXT,
                last_error_domain TEXT,
                last_error_code TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                UNIQUE(account_id, device_id, asset_id, asset_version)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS asset_storage_records (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                asset_version TEXT NOT NULL,
                file_name TEXT NOT NULL,
                byte_count INTEGER NOT NULL,
                sha256 TEXT NOT NULL,
                installed_at REAL NOT NULL,
                verified_at REAL,
                PRIMARY KEY(account_id, device_id, asset_id, asset_version)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS transport_jobs (
                operation_id TEXT PRIMARY KEY,
                replication_session_id TEXT NOT NULL,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                manifest_id TEXT,
                kind TEXT NOT NULL,
                asset_id TEXT,
                asset_version TEXT,
                page_index INTEGER,
                dedup_key TEXT NOT NULL UNIQUE,
                state TEXT NOT NULL,
                source_file_path TEXT,
                payload_data BLOB,
                expected_byte_count INTEGER,
                sha256 TEXT,
                attempt_count INTEGER NOT NULL DEFAULT 0,
                next_retry_date REAL,
                submitted_at REAL,
                completed_at REAL,
                last_error_domain TEXT,
                last_error_code TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS transport_attempts (
                attempt_id INTEGER PRIMARY KEY AUTOINCREMENT,
                operation_id TEXT NOT NULL,
                attempted_at REAL NOT NULL,
                outcome TEXT NOT NULL,
                error_domain TEXT,
                error_code TEXT,
                message TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS transport_receipts (
                receipt_id TEXT PRIMARY KEY,
                operation_id TEXT NOT NULL,
                replication_session_id TEXT,
                manifest_id TEXT,
                asset_id TEXT,
                asset_version TEXT,
                device_id TEXT NOT NULL,
                account_id TEXT NOT NULL,
                stage TEXT NOT NULL,
                actual_byte_count INTEGER,
                verified_sha256 TEXT,
                failure_category TEXT,
                failure_message TEXT,
                committed_revision INTEGER,
                created_at REAL NOT NULL,
                received_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS verification_jobs (
                job_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                asset_version TEXT NOT NULL,
                staged_file_path TEXT NOT NULL,
                operation_id TEXT,
                manifest_id TEXT,
                expected_byte_count INTEGER,
                expected_sha256 TEXT,
                state TEXT NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                next_attempt_at REAL,
                failure_category TEXT,
                failure_message TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS verification_receipts (
                receipt_id TEXT PRIMARY KEY,
                operation_id TEXT,
                asset_id TEXT,
                asset_version TEXT,
                device_id TEXT NOT NULL,
                stage TEXT NOT NULL,
                byte_count INTEGER,
                sha256 TEXT,
                created_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS storage_reservations (
                reservation_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                operation_id TEXT,
                asset_id TEXT,
                asset_version TEXT,
                reserved_bytes INTEGER NOT NULL,
                state TEXT NOT NULL,
                created_at REAL NOT NULL,
                expires_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS device_inventories (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                asset_id TEXT NOT NULL,
                asset_version TEXT NOT NULL,
                sha256 TEXT NOT NULL,
                byte_count INTEGER NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY(account_id, device_id, asset_id, asset_version)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS device_inventory_meta (
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                digest TEXT NOT NULL,
                library_revision INTEGER NOT NULL DEFAULT 0,
                manifest_id TEXT,
                entry_count INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                PRIMARY KEY(account_id, device_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS reconciliation_jobs (
                job_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                trigger TEXT NOT NULL,
                state TEXT NOT NULL,
                requested_at REAL NOT NULL,
                started_at REAL,
                finished_at REAL,
                error_category TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS recovery_operations (
                recovery_id TEXT PRIMARY KEY,
                account_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                kind TEXT NOT NULL,
                detail TEXT NOT NULL,
                outcome TEXT NOT NULL,
                detected_at REAL NOT NULL,
                resolved_at REAL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS replication_events (
                event_id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp REAL NOT NULL,
                category TEXT NOT NULL,
                name TEXT NOT NULL,
                correlation_id TEXT,
                asset_id TEXT,
                operation_id TEXT,
                number REAL,
                text TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS kv_store (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_asset_ledger_state ON asset_ledger(account_id, device_id, installation_state, transport_state);",
            "CREATE INDEX IF NOT EXISTS idx_transport_jobs_state ON transport_jobs(account_id, device_id, state);",
            "CREATE INDEX IF NOT EXISTS idx_receipts_asset ON transport_receipts(account_id, device_id, asset_id);",
            "CREATE INDEX IF NOT EXISTS idx_events_correlation ON replication_events(correlation_id);",
            "CREATE INDEX IF NOT EXISTS idx_events_time ON replication_events(timestamp);",
            "CREATE INDEX IF NOT EXISTS idx_verification_state ON verification_jobs(account_id, device_id, state);",
        ]
        for statement in statements {
            try execute(statement)
        }
    }

    private static func millis(_ date: Date) -> Double {
        date.timeIntervalSince1970 * 1000
    }

    private static func date(_ millis: Double?) -> Date? {
        guard let millis else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }

    // MARK: Key-value state

    public func setValue(_ value: String?, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        do {
            if let value {
                try run("INSERT INTO kv_store (key, value, updated_at) VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;", [.text(key), .text(value), .real(Self.millis(Date()))])
            } else {
                try run("DELETE FROM kv_store WHERE key = ?;", [.text(key)])
            }
        } catch {
            // Key-value state is recoverable; callers persist authoritative
            // state in the tables above.
        }
    }

    public func value(forKey key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return (try? query("SELECT value FROM kv_store WHERE key = ?;", [.text(key)]))?.first?.text(0)
    }

    public func setInt(_ value: Int64, forKey key: String) {
        setValue(String(value), forKey: key)
    }

    public func intValue(forKey key: String) -> Int64? {
        value(forKey: key).flatMap(Int64.init)
    }

    // MARK: Sessions

    public func saveSession(_ session: WLREPersistedSession) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("""
        INSERT INTO replication_sessions (session_id, account_id, device_id, pairing_generation, library_revision, state, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_id, device_id) DO UPDATE SET
            session_id = excluded.session_id,
            pairing_generation = excluded.pairing_generation,
            library_revision = excluded.library_revision,
            state = excluded.state,
            updated_at = excluded.updated_at;
        """, [
            .text(session.sessionID.uuidString),
            .text(session.accountID),
            .text(session.deviceID),
            session.pairingGeneration.map { .text($0) } ?? .null,
            .int(session.libraryRevision),
            .text(session.state),
            .real(Self.millis(session.createdAt)),
            .real(Self.millis(session.updatedAt)),
        ])
    }

    public func fetchSession(accountID: String, deviceID: String) -> WLREPersistedSession? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT session_id, account_id, device_id, pairing_generation, library_revision, state, created_at, updated_at FROM replication_sessions WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)]).first else { return nil }
        guard let id = UUID(uuidString: row.requiredText(0)) else { return nil }
        return WLREPersistedSession(
            sessionID: id,
            accountID: row.requiredText(1),
            deviceID: row.requiredText(2),
            pairingGeneration: row.text(3),
            libraryRevision: row.int64(4) ?? 0,
            state: row.requiredText(5),
            createdAt: row.date(6) ?? Date(),
            updatedAt: row.date(7) ?? Date()
        )
    }

    // MARK: Ledger

    public func saveLedger(_ entry: WLREAssetLedgerEntry) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("""
        INSERT INTO asset_ledger (
            account_id, device_id, asset_id, track_id, desired_revision, asset_version, eligibility,
            preparation_state, transport_state, verification_state, installation_state,
            expected_byte_count, received_byte_count, expected_sha256, verified_sha256,
            source_file_path, destination_file_path, attempt_count, last_error_domain, last_error_code,
            next_retry_date, format, created_at, updated_at, verified_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_id, device_id, asset_id) DO UPDATE SET
            track_id = excluded.track_id,
            desired_revision = excluded.desired_revision,
            asset_version = excluded.asset_version,
            eligibility = excluded.eligibility,
            preparation_state = excluded.preparation_state,
            transport_state = excluded.transport_state,
            verification_state = excluded.verification_state,
            installation_state = excluded.installation_state,
            expected_byte_count = excluded.expected_byte_count,
            received_byte_count = excluded.received_byte_count,
            expected_sha256 = excluded.expected_sha256,
            verified_sha256 = excluded.verified_sha256,
            source_file_path = excluded.source_file_path,
            destination_file_path = excluded.destination_file_path,
            attempt_count = excluded.attempt_count,
            last_error_domain = excluded.last_error_domain,
            last_error_code = excluded.last_error_code,
            next_retry_date = excluded.next_retry_date,
            format = excluded.format,
            updated_at = excluded.updated_at,
            verified_at = excluded.verified_at;
        """, [
            .text(entry.accountID),
            .text(entry.targetDeviceID),
            .text(entry.assetID),
            .text(entry.trackID),
            .int(entry.desiredRevision),
            .text(entry.assetVersion),
            .text(entry.eligibility.rawValue),
            .text(entry.preparationState.rawValue),
            .text(entry.transportState.rawValue),
            .text(entry.verificationState.rawValue),
            .text(entry.installationState.rawValue),
            entry.expectedByteCount.map { .int($0) } ?? .null,
            entry.receivedByteCount.map { .int($0) } ?? .null,
            entry.expectedSHA256.map { .text($0) } ?? .null,
            entry.verifiedSHA256.map { .text($0) } ?? .null,
            entry.sourceFilePath.map { .text($0) } ?? .null,
            entry.destinationFilePath.map { .text($0) } ?? .null,
            .int(Int64(entry.attemptCount)),
            entry.lastErrorDomain.map { .text($0) } ?? .null,
            entry.lastErrorCode.map { .text($0) } ?? .null,
            entry.nextRetryDate.map { .real(Self.millis($0)) } ?? .null,
            entry.format.map { .text($0) } ?? .null,
            .real(Self.millis(entry.createdAt)),
            .real(Self.millis(entry.updatedAt)),
            entry.verifiedAt.map { .real(Self.millis($0)) } ?? .null,
        ])
    }

    private static let ledgerColumns = """
    account_id, device_id, asset_id, track_id, desired_revision, asset_version, eligibility, \
    preparation_state, transport_state, verification_state, installation_state, \
    expected_byte_count, received_byte_count, expected_sha256, verified_sha256, \
    source_file_path, destination_file_path, attempt_count, last_error_domain, last_error_code, \
    next_retry_date, format, created_at, updated_at, verified_at
    """

    private func decodeLedger(_ row: WLRESQLRow) -> WLREAssetLedgerEntry {
        WLREAssetLedgerEntry(
            assetID: row.requiredText(2),
            trackID: row.requiredText(3),
            accountID: row.requiredText(0),
            targetDeviceID: row.requiredText(1),
            desiredRevision: row.int64(4) ?? 0,
            assetVersion: row.requiredText(5),
            eligibility: WLREAssetEligibility(rawValue: row.requiredText(6)) ?? .temporarilyUnavailable,
            preparationState: WLREPreparationState(rawValue: row.requiredText(7)) ?? .none,
            transportState: WLRETransportState(rawValue: row.requiredText(8)) ?? .none,
            verificationState: WLREVerificationState(rawValue: row.requiredText(9)) ?? .none,
            installationState: WLREInstallationState(rawValue: row.requiredText(10)) ?? .none,
            expectedByteCount: row.int64(11),
            receivedByteCount: row.int64(12),
            expectedSHA256: row.text(13),
            verifiedSHA256: row.text(14),
            sourceFilePath: row.text(15),
            destinationFilePath: row.text(16),
            attemptCount: Int(row.int64(17) ?? 0),
            lastErrorDomain: row.text(18),
            lastErrorCode: row.text(19),
            nextRetryDate: row.date(20),
            format: row.text(21),
            createdAt: row.date(22) ?? Date(),
            updatedAt: row.date(23) ?? Date(),
            verifiedAt: row.date(24)
        )
    }

    public func fetchLedger(accountID: String, deviceID: String, assetID: String) -> WLREAssetLedgerEntry? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT \(Self.ledgerColumns) FROM asset_ledger WHERE account_id = ? AND device_id = ? AND asset_id = ?;", [.text(accountID), .text(deviceID), .text(assetID)]).first else { return nil }
        return decodeLedger(row)
    }

    public func fetchLedger(accountID: String, deviceID: String) -> [WLREAssetLedgerEntry] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT \(Self.ledgerColumns) FROM asset_ledger WHERE account_id = ? AND device_id = ? ORDER BY asset_id;", [.text(accountID), .text(deviceID)])) ?? []
        return rows.map { decodeLedger($0) }
    }

    public func ledgerSummary(accountID: String, deviceID: String, revision: Int64) -> WLRELedgerSummary {
        lock.lock()
        defer { lock.unlock() }
        let entries = (try? query("SELECT \(Self.ledgerColumns) FROM asset_ledger WHERE account_id = ? AND device_id = ? AND desired_revision = ?;", [.text(accountID), .text(deviceID), .int(revision)])) ?? []
        var summary = WLRELedgerSummary()
        for row in entries {
            let entry = decodeLedger(row)
            summary.totalAssets += 1
            let bytes = entry.expectedByteCount ?? 0
            summary.totalExpectedBytes = WLREStorageMath.addingClamped(summary.totalExpectedBytes, bytes)
            if entry.eligibility.isEligible { summary.eligibleAssets += 1 }
            if entry.eligibility.isPermanentlyUnavailable { summary.restrictedAssets += 1 }
            if entry.eligibility == .temporarilyUnavailable || entry.eligibility == .requiresSourceResolution || entry.eligibility == .authorizationRequired {
                summary.temporarilyUnavailable += 1
            }
            if entry.isAvailableOfflineOnWatch {
                summary.verifiedOfflineAssets += 1
                summary.downloadedBytes = WLREStorageMath.addingClamped(summary.downloadedBytes, entry.receivedByteCount ?? bytes)
            } else if entry.eligibility.isEligible {
                summary.remainingEligibleBytes = WLREStorageMath.addingClamped(summary.remainingEligibleBytes, bytes)
                if entry.preparationState != .prepared {
                    summary.awaitingPreparation += 1
                } else if entry.transportState != .submitted && entry.transportState != .completed {
                    summary.awaitingTransport += 1
                } else {
                    summary.awaitingVerification += 1
                }
            }
        }
        return summary
    }

    /// Replaces the desired asset set for one library revision and reconciles
    /// the ledger without losing the verified state of unchanged assets.
    public func replaceDesiredAssets(
        accountID: String,
        deviceID: String,
        revision: Int64,
        assets: [WLREDesiredAsset],
        now: Date = Date()
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try transaction {
            let millis = Self.millis(now)
            try run("DELETE FROM desired_assets WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)])
            try run("DELETE FROM asset_dependencies WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)])
            try run("DELETE FROM asset_reference_counts WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)])

            var tracksByAsset: [String: [String]] = [:]
            var representative: [String: WLREDesiredAsset] = [:]
            var order: [String] = []
            for asset in assets {
                try run("""
                INSERT OR REPLACE INTO desired_assets (account_id, device_id, library_revision, asset_id, track_id, asset_version, eligibility, expected_byte_count, expected_sha256, format, source_key, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """, [
                    .text(accountID), .text(deviceID), .int(revision), .text(asset.assetID), .text(asset.trackID),
                    .text(asset.assetVersion), .text(asset.eligibility.rawValue),
                    asset.expectedByteCount.map { .int($0) } ?? .null,
                    asset.expectedSHA256.map { .text($0) } ?? .null,
                    asset.format.map { .text($0) } ?? .null,
                    asset.sourceKey.map { .text($0) } ?? .null,
                    .real(millis), .real(millis),
                ])
                if tracksByAsset[asset.assetID] == nil {
                    representative[asset.assetID] = asset
                    order.append(asset.assetID)
                }
                if !(tracksByAsset[asset.assetID]?.contains(asset.trackID) ?? false) {
                    tracksByAsset[asset.assetID, default: []].append(asset.trackID)
                }
            }
            for assetID in order {
                guard let asset = representative[assetID] else { continue }
                for trackID in tracksByAsset[assetID] ?? [] {
                    try run("INSERT OR REPLACE INTO asset_dependencies (account_id, device_id, asset_id, track_id, updated_at) VALUES (?, ?, ?, ?, ?);", [.text(accountID), .text(deviceID), .text(assetID), .text(trackID), .real(millis)])
                }
                try run("INSERT OR REPLACE INTO asset_reference_counts (account_id, device_id, asset_id, reference_count, updated_at) VALUES (?, ?, ?, ?, ?);", [.text(accountID), .text(deviceID), .text(assetID), .int(Int64(tracksByAsset[assetID]?.count ?? 1)), .real(millis)])

                if let existing = fetchLedger(accountID: accountID, deviceID: deviceID, assetID: asset.assetID) {
                    var updated = existing
                    updated.trackID = asset.trackID
                    updated.desiredRevision = revision
                    updated.eligibility = asset.eligibility
                    if existing.assetVersion == asset.assetVersion {
                        if let bytes = asset.expectedByteCount { updated.expectedByteCount = bytes }
                        if let sha = asset.expectedSHA256 { updated.expectedSHA256 = sha }
                        if let format = asset.format { updated.format = format }
                        // Unchanged asset version: keep preparation, transport,
                        // verification and installation states (including a
                        // fully verified offline install on the watch).
                        if asset.eligibility.isPermanentlyUnavailable, !existing.isAvailableOfflineOnWatch {
                            updated.preparationState = .unavailable
                        }
                        updated.updatedAt = now
                        try saveLedger(updated)
                    } else {
                        // Content or encoding changed: this is a new asset
                        // version. Keep the old verified state out of the new
                        // ledger entry; the old file is replaced only after the
                        // new one is verified and installed.
                        var fresh = WLREAssetLedgerEntry(
                            assetID: asset.assetID,
                            trackID: asset.trackID,
                            accountID: accountID,
                            targetDeviceID: deviceID,
                            desiredRevision: revision,
                            assetVersion: asset.assetVersion,
                            eligibility: asset.eligibility,
                            expectedByteCount: asset.expectedByteCount,
                            expectedSHA256: asset.expectedSHA256,
                            format: asset.format,
                            createdAt: existing.createdAt,
                            updatedAt: now
                        )
                        if asset.eligibility.isPermanentlyUnavailable { fresh.preparationState = .unavailable }
                        try saveLedger(fresh)
                    }
                } else {
                    var entry = WLREAssetLedgerEntry(
                        assetID: asset.assetID,
                        trackID: asset.trackID,
                        accountID: accountID,
                        targetDeviceID: deviceID,
                        desiredRevision: revision,
                        assetVersion: asset.assetVersion,
                        eligibility: asset.eligibility,
                        expectedByteCount: asset.expectedByteCount,
                        expectedSHA256: asset.expectedSHA256,
                        format: asset.format,
                        createdAt: now,
                        updatedAt: now
                    )
                    if asset.eligibility.isPermanentlyUnavailable { entry.preparationState = .unavailable }
                    try saveLedger(entry)
                }
            }
            // Assets no longer desired for this revision leave the ledger so
            // they are never counted as remaining work or as offline-ready.
            let desired = Set(order)
            let existingRows = try query("SELECT asset_id FROM asset_ledger WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)])
            for row in existingRows {
                let assetID = row.requiredText(0)
                if !desired.contains(assetID) {
                    try run("DELETE FROM asset_ledger WHERE account_id = ? AND device_id = ? AND asset_id = ?;", [.text(accountID), .text(deviceID), .text(assetID)])
                }
            }
        }
    }

    public func desiredAssets(accountID: String, deviceID: String, revision: Int64) -> [WLREDesiredAsset] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("""
        SELECT asset_id, track_id, asset_version, eligibility, expected_byte_count, expected_sha256, format, source_key
        FROM desired_assets WHERE account_id = ? AND device_id = ? AND library_revision = ? ORDER BY asset_id, track_id;
        """, [.text(accountID), .text(deviceID), .int(revision)])) ?? []
        return rows.map { row in
            WLREDesiredAsset(
                assetID: row.requiredText(0),
                trackID: row.requiredText(1),
                assetVersion: row.requiredText(2),
                eligibility: WLREAssetEligibility(rawValue: row.requiredText(3)) ?? .temporarilyUnavailable,
                expectedByteCount: row.int64(4),
                expectedSHA256: row.text(5),
                format: row.text(6),
                sourceKey: row.text(7)
            )
        }
    }

    // MARK: Manifest roots and pages

    public func saveManifestRoot(_ root: WLREManifestRoot) throws {
        lock.lock()
        defer { lock.unlock() }
        let payload = try WLRECodec.encode(root)
        guard let text = String(data: payload, encoding: .utf8) else { throw StoreError.encodingFailed("manifest root") }
        try run("""
        INSERT INTO manifest_roots (manifest_id, account_id, device_id, library_revision, root_payload, root_digest, page_count, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(manifest_id) DO UPDATE SET
            root_payload = excluded.root_payload,
            root_digest = excluded.root_digest,
            page_count = excluded.page_count;
        """, [
            .text(root.manifestID.uuidString), .text(root.accountID), .text(root.targetDeviceID),
            .int(root.libraryRevision), .text(text), .text(root.rootDigest), .int(Int64(root.expectedPageCount)),
            .real(Self.millis(root.createdAt)),
        ])
        try run("INSERT OR REPLACE INTO library_revisions (account_id, device_id, library_revision, manifest_id, entity_count, asset_count, playlist_count, eligible_bytes, status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", [
            .text(root.accountID), .text(root.targetDeviceID), .int(root.libraryRevision), .text(root.manifestID.uuidString),
            .int(Int64(root.expectedEntityCount)), .int(Int64(root.expectedUniqueAssetCount)), .int(Int64(root.expectedPlaylistCount)),
            .int(root.expectedEligibleAudioBytes), .text("manifest_ready"), .real(Self.millis(root.createdAt)),
        ])
    }

    private func decodeRoot(_ text: String) -> WLREManifestRoot? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? WLRECodec.decode(WLREManifestRoot.self, from: data)
    }

    public func fetchManifestRoot(manifestID: UUID) -> WLREManifestRoot? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT root_payload FROM manifest_roots WHERE manifest_id = ?;", [.text(manifestID.uuidString)]).first else { return nil }
        return decodeRoot(row.requiredText(0))
    }

    public func latestManifestRoot(accountID: String, deviceID: String) -> WLREManifestRoot? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT root_payload FROM manifest_roots WHERE account_id = ? AND device_id = ? ORDER BY library_revision DESC, created_at DESC LIMIT 1;", [.text(accountID), .text(deviceID)]).first else { return nil }
        return decodeRoot(row.requiredText(0))
    }

    public func saveManifestPage(_ page: WLREManifestPage, payload: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let text = String(data: payload, encoding: .utf8) else { throw StoreError.encodingFailed("manifest page") }
        try run("""
        INSERT INTO manifest_pages (manifest_id, page_index, entity_type, digest, page_payload, byte_count, received_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(manifest_id, page_index) DO UPDATE SET
            entity_type = excluded.entity_type,
            digest = excluded.digest,
            page_payload = excluded.page_payload,
            byte_count = excluded.byte_count;
        """, [
            .text(page.manifestID.uuidString), .int(Int64(page.pageIndex)), .text(page.entityType.rawValue),
            .text(page.digest), .text(text), .int(Int64(payload.count)), .real(Self.millis(Date())),
        ])
    }

    public func fetchManifestPagePayload(manifestID: UUID, pageIndex: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT page_payload FROM manifest_pages WHERE manifest_id = ? AND page_index = ?;", [.text(manifestID.uuidString), .int(Int64(pageIndex))]).first else { return nil }
        return row.requiredText(0).data(using: .utf8)
    }

    public func manifestPageIndices(manifestID: UUID) -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT page_index FROM manifest_pages WHERE manifest_id = ? ORDER BY page_index;", [.text(manifestID.uuidString)])) ?? []
        return rows.compactMap { row in row.int64(0).map(Int.init) }
    }

    public func deleteManifestPages(manifestID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM manifest_pages WHERE manifest_id = ?;", [.text(manifestID.uuidString)])
        try? run("DELETE FROM manifest_page_receipts WHERE manifest_id = ?;", [.text(manifestID.uuidString)])
    }

    public func recordManifestPageReceipt(manifestID: UUID, pageIndex: Int, deviceID: String, stage: String, digest: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("INSERT OR REPLACE INTO manifest_page_receipts (manifest_id, page_index, device_id, stage, digest, updated_at) VALUES (?, ?, ?, ?, ?, ?);", [
            .text(manifestID.uuidString), .int(Int64(pageIndex)), .text(deviceID), .text(stage), digest.map { .text($0) } ?? .null, .real(Self.millis(Date())),
        ])
    }

    public func manifestPageReceiptStage(manifestID: UUID, pageIndex: Int, deviceID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return (try? query("SELECT stage FROM manifest_page_receipts WHERE manifest_id = ? AND page_index = ? AND device_id = ?;", [.text(manifestID.uuidString), .int(Int64(pageIndex)), .text(deviceID)]))?.first?.text(0)
    }

    public func markManifestCompleted(manifestID: UUID, at date: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("UPDATE manifest_roots SET completed_at = ? WHERE manifest_id = ?;", [.real(Self.millis(date)), .text(manifestID.uuidString)])
    }

    public func manifestCompletedAt(manifestID: UUID) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        let row = (try? query("SELECT completed_at FROM manifest_roots WHERE manifest_id = ?;", [.text(manifestID.uuidString)]))?.first
        return row?.date(0)
    }

    public func pruneManifestRoots(accountID: String, deviceID: String, keeping: Int = WLREConstants.retainedLibraryRevisions) {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT manifest_id FROM manifest_roots WHERE account_id = ? AND device_id = ? ORDER BY library_revision DESC, created_at DESC;", [.text(accountID), .text(deviceID)])) ?? []
        for row in rows.dropFirst(max(1, keeping)) {
            let id = row.requiredText(0)
            try? run("DELETE FROM manifest_roots WHERE manifest_id = ?;", [.text(id)])
            try? run("DELETE FROM manifest_pages WHERE manifest_id = ?;", [.text(id)])
            try? run("DELETE FROM manifest_page_receipts WHERE manifest_id = ?;", [.text(id)])
        }
    }

    // MARK: Library entities (watch independent library / sender archive)

    public func replaceLibraryEntities(
        accountID: String,
        deviceID: String,
        revision: Int64,
        entities: [WLRELibraryEntityRecord],
        manifestID: UUID?,
        eligibleBytes: Int64,
        now: Date = Date()
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        let millis = Self.millis(now)
        try transaction {
            let oldRows = try query("SELECT DISTINCT library_revision FROM library_entities WHERE account_id = ? AND device_id = ? AND library_revision != ?;", [.text(accountID), .text(deviceID), .int(revision)])
            for row in oldRows {
                if let old = row.int64(0) {
                    try run("DELETE FROM library_entities WHERE account_id = ? AND device_id = ? AND library_revision = ?;", [.text(accountID), .text(deviceID), .int(old)])
                }
            }
            try run("DELETE FROM library_entities WHERE account_id = ? AND device_id = ? AND library_revision = ?;", [.text(accountID), .text(deviceID), .int(revision)])
            for entity in entities {
                guard let payload = try? WLRECodec.encodeString(entity) else { continue }
                try run("INSERT OR REPLACE INTO library_entities (account_id, device_id, library_revision, entity_key, entity_type, entity_id, payload) VALUES (?, ?, ?, ?, ?, ?, ?);", [
                    .text(accountID), .text(deviceID), .int(revision), .text(entity.canonicalKey), .text(entity.entityType.rawValue), .text(entity.entityID), .text(payload),
                ])
            }
            let assets = Set(entities.filter { $0.entityType == .audioAsset }.compactMap(\.entityID))
            let playlists = entities.filter { $0.entityType == .playlist }.count
            try run("INSERT OR REPLACE INTO library_revisions (account_id, device_id, library_revision, manifest_id, entity_count, asset_count, playlist_count, eligible_bytes, status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", [
                .text(accountID), .text(deviceID), .int(revision), manifestID.map { .text($0.uuidString) } ?? .null,
                .int(Int64(entities.count)), .int(Int64(assets.count)), .int(Int64(playlists)), .int(eligibleBytes), .text("committed"), .real(millis),
            ])
        }
    }

    public func libraryEntities(accountID: String, deviceID: String, revision: Int64) -> [WLRELibraryEntityRecord] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT payload FROM library_entities WHERE account_id = ? AND device_id = ? AND library_revision = ? ORDER BY entity_type, entity_key;", [.text(accountID), .text(deviceID), .int(revision)])) ?? []
        return rows.compactMap { row in
            row.requiredText(0).data(using: .utf8).flatMap { try? WLRECodec.decode(WLRELibraryEntityRecord.self, from: $0) }
        }
    }

    public func committedLibraryRevision(accountID: String, deviceID: String) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        let row = (try? query("SELECT MAX(library_revision) FROM library_revisions WHERE account_id = ? AND device_id = ? AND status = 'committed';", [.text(accountID), .text(deviceID)]))?.first
        return row?.int64(0)
    }

    // MARK: Transport jobs

    public func saveTransportJob(_ job: WLRETransportJob) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("""
        INSERT INTO transport_jobs (
            operation_id, replication_session_id, account_id, device_id, manifest_id, kind, asset_id, asset_version, page_index,
            dedup_key, state, source_file_path, payload_data, expected_byte_count, sha256, attempt_count, next_retry_date,
            submitted_at, completed_at, last_error_domain, last_error_code, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(operation_id) DO UPDATE SET
            state = excluded.state,
            source_file_path = excluded.source_file_path,
            payload_data = excluded.payload_data,
            expected_byte_count = excluded.expected_byte_count,
            sha256 = excluded.sha256,
            attempt_count = excluded.attempt_count,
            next_retry_date = excluded.next_retry_date,
            submitted_at = excluded.submitted_at,
            completed_at = excluded.completed_at,
            last_error_domain = excluded.last_error_domain,
            last_error_code = excluded.last_error_code,
            updated_at = excluded.updated_at;
        """, [
            .text(job.operationID.uuidString), .text(job.replicationSessionID.uuidString), .text(job.accountID), .text(job.targetDeviceID),
            job.manifestID.map { .text($0.uuidString) } ?? .null, .text(job.kind.rawValue),
            job.assetID.map { .text($0) } ?? .null, job.assetVersion.map { .text($0) } ?? .null,
            job.pageIndex.map { .int(Int64($0)) } ?? .null, .text(job.dedupKey), .text(job.state.rawValue),
            job.sourceFilePath.map { .text($0) } ?? .null, job.payloadData.map { .blob($0) } ?? .null,
            job.expectedByteCount.map { .int($0) } ?? .null, job.sha256.map { .text($0) } ?? .null,
            .int(Int64(job.attemptCount)), job.nextRetryDate.map { .real(Self.millis($0)) } ?? .null,
            job.submittedAt.map { .real(Self.millis($0)) } ?? .null, job.completedAt.map { .real(Self.millis($0)) } ?? .null,
            job.lastErrorDomain.map { .text($0) } ?? .null, job.lastErrorCode.map { .text($0) } ?? .null,
            .real(Self.millis(job.createdAt)), .real(Self.millis(job.updatedAt)),
        ])
    }

    private static let transportColumns = """
    operation_id, replication_session_id, account_id, device_id, manifest_id, kind, asset_id, asset_version, page_index, \
    state, source_file_path, payload_data, expected_byte_count, sha256, attempt_count, next_retry_date, \
    submitted_at, completed_at, last_error_domain, last_error_code, created_at, updated_at
    """

    private func decodeTransportJob(_ row: WLRESQLRow) -> WLRETransportJob? {
        guard let operationID = UUID(uuidString: row.requiredText(0)),
              let sessionID = UUID(uuidString: row.requiredText(1)),
              let kind = WLREMessageKind(rawValue: row.requiredText(5)),
              let state = WLRETransportState(rawValue: row.requiredText(9)) else { return nil }
        return WLRETransportJob(
            operationID: operationID,
            replicationSessionID: sessionID,
            accountID: row.requiredText(2),
            targetDeviceID: row.requiredText(3),
            manifestID: row.text(4).flatMap(UUID.init(uuidString:)),
            kind: kind,
            assetID: row.text(6),
            assetVersion: row.text(7),
            pageIndex: row.int64(8).map(Int.init),
            state: state,
            sourceFilePath: row.text(10),
            payloadData: row.blob(11),
            expectedByteCount: row.int64(12),
            sha256: row.text(13),
            attemptCount: Int(row.int64(14) ?? 0),
            nextRetryDate: row.date(15),
            submittedAt: row.date(16),
            completedAt: row.date(17),
            lastErrorDomain: row.text(18),
            lastErrorCode: row.text(19),
            createdAt: row.date(20) ?? Date(),
            updatedAt: row.date(21) ?? Date()
        )
    }

    public func fetchTransportJob(operationID: UUID) -> WLRETransportJob? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT \(Self.transportColumns) FROM transport_jobs WHERE operation_id = ?;", [.text(operationID.uuidString)]).first else { return nil }
        return decodeTransportJob(row)
    }

    public func fetchTransportJob(dedupKey: String) -> WLRETransportJob? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT \(Self.transportColumns) FROM transport_jobs WHERE dedup_key = ?;", [.text(dedupKey)]).first else { return nil }
        return decodeTransportJob(row)
    }

    public func fetchTransportJobs(accountID: String, deviceID: String) -> [WLRETransportJob] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT \(Self.transportColumns) FROM transport_jobs WHERE account_id = ? AND device_id = ? ORDER BY created_at;", [.text(accountID), .text(deviceID)])) ?? []
        return rows.compactMap { decodeTransportJob($0) }
    }

    public func deleteTransportJob(operationID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM transport_jobs WHERE operation_id = ?;", [.text(operationID.uuidString)])
    }

    public func pruneCompletedTransportJobs(olderThan date: Date) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM transport_jobs WHERE state IN ('completed', 'cancelled', 'failed') AND updated_at < ?;", [.real(Self.millis(date))])
    }

    public func recordTransportAttempt(operationID: UUID, outcome: String, errorDomain: String? = nil, errorCode: String? = nil, message: String? = nil, at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        try? run("INSERT INTO transport_attempts (operation_id, attempted_at, outcome, error_domain, error_code, message) VALUES (?, ?, ?, ?, ?, ?);", [
            .text(operationID.uuidString), .real(Self.millis(date)), .text(outcome),
            errorDomain.map { .text($0) } ?? .null, errorCode.map { .text($0) } ?? .null, message.map { .text(String($0.prefix(200))) } ?? .null,
        ])
    }

    public func transportAttemptCount(operationID: UUID) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return Int((try? query("SELECT COUNT(*) FROM transport_attempts WHERE operation_id = ?;", [.text(operationID.uuidString)]))?.first?.int64(0) ?? 0)
    }

    // MARK: Receipts

    /// Inserts a receipt idempotently. Returns false when the same receipt id
    /// arrived before, so duplicate delivery is harmless.
    @discardableResult
    public func insertReceipt(_ receipt: WLREReceipt, receivedAt: Date = Date()) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let existing = try query("SELECT 1 FROM transport_receipts WHERE receipt_id = ?;", [.text(receipt.receiptID.uuidString)])
        if !existing.isEmpty { return false }
        try run("""
        INSERT INTO transport_receipts (receipt_id, operation_id, replication_session_id, manifest_id, asset_id, asset_version, device_id, account_id, stage, actual_byte_count, verified_sha256, failure_category, failure_message, committed_revision, created_at, received_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """, [
            .text(receipt.receiptID.uuidString), .text(receipt.operationID.uuidString),
            receipt.replicationSessionID.map { .text($0.uuidString) } ?? .null,
            receipt.manifestID.map { .text($0.uuidString) } ?? .null,
            receipt.assetID.map { .text($0) } ?? .null, receipt.assetVersion.map { .text($0) } ?? .null,
            .text(receipt.deviceID), .text(receipt.accountID), .text(receipt.stage.rawValue),
            receipt.actualByteCount.map { .int($0) } ?? .null, receipt.verifiedSHA256.map { .text($0) } ?? .null,
            receipt.failureCategory.map { .text($0.rawValue) } ?? .null,
            receipt.failureMessage.map { .text(String($0.prefix(300))) } ?? .null,
            receipt.committedRevision.map { .int($0) } ?? .null,
            .real(Self.millis(receipt.createdAt)), .real(Self.millis(receivedAt)),
        ])
        try run("INSERT OR IGNORE INTO verification_receipts (receipt_id, operation_id, asset_id, asset_version, device_id, stage, byte_count, sha256, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);", [
            .text(receipt.receiptID.uuidString), .text(receipt.operationID.uuidString),
            receipt.assetID.map { .text($0) } ?? .null, receipt.assetVersion.map { .text($0) } ?? .null,
            .text(receipt.deviceID), .text(receipt.stage.rawValue),
            receipt.actualByteCount.map { .int($0) } ?? .null, receipt.verifiedSHA256.map { .text($0) } ?? .null,
            .real(Self.millis(receipt.createdAt)),
        ])
        return true
    }

    public func fetchReceipts(accountID: String, deviceID: String, assetID: String? = nil) -> [WLREReceipt] {
        lock.lock()
        defer { lock.unlock() }
        let rows: [WLRESQLRow]
        if let assetID {
            rows = (try? query("SELECT receipt_id, operation_id, replication_session_id, manifest_id, asset_id, asset_version, device_id, account_id, stage, actual_byte_count, verified_sha256, failure_category, failure_message, committed_revision, created_at FROM transport_receipts WHERE account_id = ? AND device_id = ? AND asset_id = ? ORDER BY created_at;", [.text(accountID), .text(deviceID), .text(assetID)])) ?? []
        } else {
            rows = (try? query("SELECT receipt_id, operation_id, replication_session_id, manifest_id, asset_id, asset_version, device_id, account_id, stage, actual_byte_count, verified_sha256, failure_category, failure_message, committed_revision, created_at FROM transport_receipts WHERE account_id = ? AND device_id = ? ORDER BY created_at;", [.text(accountID), .text(deviceID)])) ?? []
        }
        return rows.compactMap { row in
            guard let id = UUID(uuidString: row.requiredText(0)),
                  let operationID = UUID(uuidString: row.requiredText(1)),
                  let stage = WLREReceiptStage(rawValue: row.requiredText(8)) else { return nil }
            return WLREReceipt(
                receiptID: id,
                operationID: operationID,
                replicationSessionID: row.text(2).flatMap(UUID.init(uuidString:)),
                manifestID: row.text(3).flatMap(UUID.init(uuidString:)),
                assetID: row.text(4),
                assetVersion: row.text(5),
                deviceID: row.requiredText(6),
                accountID: row.requiredText(7),
                stage: stage,
                actualByteCount: row.int64(9),
                verifiedSHA256: row.text(10),
                failureCategory: row.text(11).flatMap(WLREFailureCategory.init(rawValue:)),
                failureMessage: row.text(12),
                committedRevision: row.int64(13),
                createdAt: row.date(14) ?? Date()
            )
        }
    }

    public func pruneReceipts(olderThan date: Date) {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = Self.millis(date)
        try? run("DELETE FROM transport_receipts WHERE received_at < ?;", [.real(cutoff)])
        try? run("DELETE FROM verification_receipts WHERE created_at < ?;", [.real(cutoff)])
    }

    // MARK: Inventory

    public func replaceInventory(
        accountID: String,
        deviceID: String,
        entries: [WLREInventoryEntry],
        manifestID: UUID?,
        libraryRevision: Int64,
        digest: String,
        now: Date = Date()
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        let millis = Self.millis(now)
        try transaction {
            try run("DELETE FROM device_inventories WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)])
            for entry in entries {
                try run("INSERT OR REPLACE INTO device_inventories (account_id, device_id, asset_id, asset_version, sha256, byte_count, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);", [
                    .text(accountID), .text(deviceID), .text(entry.assetID), .text(entry.assetVersion), .text(entry.sha256), .int(entry.byteCount), .real(millis),
                ])
            }
            try run("INSERT OR REPLACE INTO device_inventory_meta (account_id, device_id, digest, library_revision, manifest_id, entry_count, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);", [
                .text(accountID), .text(deviceID), .text(digest), .int(libraryRevision), manifestID.map { .text($0.uuidString) } ?? .null, .int(Int64(entries.count)), .real(millis),
            ])
        }
    }

    public func upsertInventoryEntry(accountID: String, deviceID: String, entry: WLREInventoryEntry, now: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("INSERT OR REPLACE INTO device_inventories (account_id, device_id, asset_id, asset_version, sha256, byte_count, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);", [
            .text(accountID), .text(deviceID), .text(entry.assetID), .text(entry.assetVersion), .text(entry.sha256), .int(entry.byteCount), .real(Self.millis(now)),
        ])
    }

    public func inventoryEntries(accountID: String, deviceID: String) -> [WLREInventoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT asset_id, asset_version, sha256, byte_count FROM device_inventories WHERE account_id = ? AND device_id = ? ORDER BY asset_id, asset_version;", [.text(accountID), .text(deviceID)])) ?? []
        return rows.map { row in
            WLREInventoryEntry(assetID: row.requiredText(0), assetVersion: row.requiredText(1), sha256: row.requiredText(2), byteCount: row.int64(3) ?? 0)
        }
    }

    public func inventoryMeta(accountID: String, deviceID: String) -> WLREInventoryMeta? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT digest, library_revision, manifest_id, entry_count, updated_at FROM device_inventory_meta WHERE account_id = ? AND device_id = ?;", [.text(accountID), .text(deviceID)]).first else { return nil }
        return WLREInventoryMeta(
            accountID: accountID,
            deviceID: deviceID,
            digest: row.requiredText(0),
            libraryRevision: row.int64(1) ?? 0,
            manifestID: row.text(2).flatMap(UUID.init(uuidString:)),
            entryCount: Int(row.int64(3) ?? 0),
            updatedAt: row.date(4) ?? Date()
        )
    }

    public func deleteInventoryEntry(accountID: String, deviceID: String, assetID: String, assetVersion: String) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM device_inventories WHERE account_id = ? AND device_id = ? AND asset_id = ? AND asset_version = ?;", [.text(accountID), .text(deviceID), .text(assetID), .text(assetVersion)])
    }

    // MARK: Asset storage records

    public func saveAssetStorageRecord(_ record: WLREAssetStorageRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("""
        INSERT INTO asset_storage_records (account_id, device_id, asset_id, asset_version, file_name, byte_count, sha256, installed_at, verified_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_id, device_id, asset_id, asset_version) DO UPDATE SET
            file_name = excluded.file_name,
            byte_count = excluded.byte_count,
            sha256 = excluded.sha256,
            installed_at = excluded.installed_at,
            verified_at = excluded.verified_at;
        """, [
            .text(record.accountID), .text(record.deviceID), .text(record.assetID), .text(record.assetVersion),
            .text(record.fileName), .int(record.byteCount), .text(record.sha256),
            .real(Self.millis(record.installedAt)), record.verifiedAt.map { .real(Self.millis($0)) } ?? .null,
        ])
    }

    public func assetStorageRecord(accountID: String, deviceID: String, assetID: String, assetVersion: String) -> WLREAssetStorageRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = try? query("SELECT file_name, byte_count, sha256, installed_at, verified_at FROM asset_storage_records WHERE account_id = ? AND device_id = ? AND asset_id = ? AND asset_version = ?;", [.text(accountID), .text(deviceID), .text(assetID), .text(assetVersion)]).first else { return nil }
        return WLREAssetStorageRecord(
            accountID: accountID, deviceID: deviceID, assetID: assetID, assetVersion: assetVersion,
            fileName: row.requiredText(0), byteCount: row.int64(1) ?? 0, sha256: row.requiredText(2),
            installedAt: row.date(3) ?? Date(), verifiedAt: row.date(4)
        )
    }

    public func assetStorageRecords(accountID: String, deviceID: String) -> [WLREAssetStorageRecord] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT asset_id, asset_version, file_name, byte_count, sha256, installed_at, verified_at FROM asset_storage_records WHERE account_id = ? AND device_id = ? ORDER BY asset_id;", [.text(accountID), .text(deviceID)])) ?? []
        return rows.map { row in
            WLREAssetStorageRecord(
                accountID: accountID, deviceID: deviceID, assetID: row.requiredText(0), assetVersion: row.requiredText(1),
                fileName: row.requiredText(2), byteCount: row.int64(3) ?? 0, sha256: row.requiredText(4),
                installedAt: row.date(5) ?? Date(), verifiedAt: row.date(6)
            )
        }
    }

    public func deleteAssetStorageRecord(accountID: String, deviceID: String, assetID: String, assetVersion: String) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM asset_storage_records WHERE account_id = ? AND device_id = ? AND asset_id = ? AND asset_version = ?;", [.text(accountID), .text(deviceID), .text(assetID), .text(assetVersion)])
    }

    public func assetStorageRecordsReferencing(fileName: String, accountID: String, deviceID: String) -> [WLREAssetStorageRecord] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT asset_id, asset_version, byte_count, sha256, installed_at, verified_at FROM asset_storage_records WHERE account_id = ? AND device_id = ? AND file_name = ?;", [.text(accountID), .text(deviceID), .text(fileName)])) ?? []
        return rows.map { row in
            WLREAssetStorageRecord(
                accountID: accountID, deviceID: deviceID, assetID: row.requiredText(0), assetVersion: row.requiredText(1),
                fileName: fileName, byteCount: row.int64(2) ?? 0, sha256: row.requiredText(3),
                installedAt: row.date(4) ?? Date(), verifiedAt: row.date(5)
            )
        }
    }

    // MARK: Verification jobs

    public func saveVerificationJob(_ job: WLREVerificationJob) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("""
        INSERT INTO verification_jobs (job_id, account_id, device_id, asset_id, asset_version, staged_file_path, operation_id, manifest_id, expected_byte_count, expected_sha256, state, attempts, next_attempt_at, failure_category, failure_message, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(job_id) DO UPDATE SET
            staged_file_path = excluded.staged_file_path,
            expected_byte_count = excluded.expected_byte_count,
            expected_sha256 = excluded.expected_sha256,
            state = excluded.state,
            attempts = excluded.attempts,
            next_attempt_at = excluded.next_attempt_at,
            failure_category = excluded.failure_category,
            failure_message = excluded.failure_message,
            updated_at = excluded.updated_at;
        """, [
            .text(job.jobID.uuidString), .text(job.accountID), .text(job.deviceID), .text(job.assetID), .text(job.assetVersion),
            .text(job.stagedFilePath), job.operationID.map { .text($0.uuidString) } ?? .null,
            job.manifestID.map { .text($0.uuidString) } ?? .null,
            job.expectedByteCount.map { .int($0) } ?? .null, job.expectedSHA256.map { .text($0) } ?? .null,
            .text(job.state.rawValue), .int(Int64(job.attempts)),
            job.nextAttemptAt.map { .real(Self.millis($0)) } ?? .null,
            job.failureCategory.map { .text($0.rawValue) } ?? .null,
            job.failureMessage.map { .text(String($0.prefix(300))) } ?? .null,
            .real(Self.millis(job.createdAt)), .real(Self.millis(job.updatedAt)),
        ])
    }

    public func verificationJobs(accountID: String, deviceID: String) -> [WLREVerificationJob] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT job_id, account_id, device_id, asset_id, asset_version, staged_file_path, operation_id, manifest_id, expected_byte_count, expected_sha256, state, attempts, next_attempt_at, failure_category, failure_message, created_at, updated_at FROM verification_jobs WHERE account_id = ? AND device_id = ? ORDER BY created_at;", [.text(accountID), .text(deviceID)])) ?? []
        return rows.compactMap { row in
            guard let id = UUID(uuidString: row.requiredText(0)),
                  let state = WLREVerificationJobState(rawValue: row.requiredText(10)) else { return nil }
            return WLREVerificationJob(
                jobID: id, accountID: row.requiredText(1), deviceID: row.requiredText(2),
                assetID: row.requiredText(3), assetVersion: row.requiredText(4), stagedFilePath: row.requiredText(5),
                operationID: row.text(6).flatMap(UUID.init(uuidString:)), manifestID: row.text(7).flatMap(UUID.init(uuidString:)),
                expectedByteCount: row.int64(8), expectedSHA256: row.text(9), state: state,
                attempts: Int(row.int64(11) ?? 0), nextAttemptAt: row.date(12),
                failureCategory: row.text(13).flatMap(WLREFailureCategory.init(rawValue:)),
                failureMessage: row.text(14), createdAt: row.date(15) ?? Date(), updatedAt: row.date(16) ?? Date()
            )
        }
    }

    public func deleteVerificationJob(jobID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM verification_jobs WHERE job_id = ?;", [.text(jobID.uuidString)])
    }

    // MARK: Storage reservations

    public func createReservation(_ reservation: WLREStorageReservation) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("INSERT OR REPLACE INTO storage_reservations (reservation_id, account_id, device_id, operation_id, asset_id, asset_version, reserved_bytes, state, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", [
            .text(reservation.reservationID.uuidString), .text(reservation.accountID), .text(reservation.deviceID),
            reservation.operationID.map { .text($0.uuidString) } ?? .null,
            reservation.assetID.map { .text($0) } ?? .null, reservation.assetVersion.map { .text($0) } ?? .null,
            .int(reservation.reservedBytes), .text(reservation.state),
            .real(Self.millis(reservation.createdAt)), .real(Self.millis(reservation.expiresAt)),
        ])
    }

    public func releaseReservations(operationID: UUID? = nil, accountID: String? = nil, deviceID: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let operationID {
            try? run("UPDATE storage_reservations SET state = 'released' WHERE operation_id = ? AND state = 'active';", [.text(operationID.uuidString)])
        }
        if let accountID, let deviceID {
            try? run("UPDATE storage_reservations SET state = 'released' WHERE account_id = ? AND device_id = ? AND state = 'active';", [.text(accountID), .text(deviceID)])
        }
    }

    public func reservedBytes(accountID: String, deviceID: String, now: Date = Date()) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT reserved_bytes FROM storage_reservations WHERE account_id = ? AND device_id = ? AND state = 'active' AND expires_at > ?;", [.text(accountID), .text(deviceID), .real(Self.millis(now))])) ?? []
        return WLREStorageMath.summingClamped(rows.compactMap { $0.int64(0) })
    }

    @discardableResult
    public func expireReservations(now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return (try? run("UPDATE storage_reservations SET state = 'expired' WHERE state = 'active' AND expires_at <= ?;", [.real(Self.millis(now))])) ?? 0
    }

    public func activeReservations(accountID: String, deviceID: String, now: Date = Date()) -> [WLREStorageReservation] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT reservation_id, operation_id, asset_id, asset_version, reserved_bytes, state, created_at, expires_at FROM storage_reservations WHERE account_id = ? AND device_id = ? AND state = 'active' AND expires_at > ? ORDER BY created_at;", [.text(accountID), .text(deviceID), .real(Self.millis(now))])) ?? []
        return rows.compactMap { row in
            guard let id = UUID(uuidString: row.requiredText(0)) else { return nil }
            return WLREStorageReservation(
                reservationID: id, accountID: accountID, deviceID: deviceID,
                operationID: row.text(1).flatMap(UUID.init(uuidString:)), assetID: row.text(2), assetVersion: row.text(3),
                reservedBytes: row.int64(4) ?? 0, state: row.requiredText(5),
                createdAt: row.date(6) ?? Date(), expiresAt: row.date(7) ?? Date()
            )
        }
    }

    // MARK: Reconciliation, recovery, events

    @discardableResult
    public func beginReconciliationJob(trigger: String, accountID: String, deviceID: String, now: Date = Date()) -> UUID {
        lock.lock()
        defer { lock.unlock() }
        let id = UUID()
        try? run("INSERT INTO reconciliation_jobs (job_id, account_id, device_id, trigger, state, requested_at, started_at) VALUES (?, ?, ?, ?, 'running', ?, ?);", [
            .text(id.uuidString), .text(accountID), .text(deviceID), .text(trigger), .real(Self.millis(now)), .real(Self.millis(now)),
        ])
        return id
    }

    public func finishReconciliationJob(_ jobID: UUID, state: String, errorCategory: String? = nil, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        try? run("UPDATE reconciliation_jobs SET state = ?, error_category = ?, finished_at = ? WHERE job_id = ?;", [
            .text(state), errorCategory.map { .text($0) } ?? .null, .real(Self.millis(now)), .text(jobID.uuidString),
        ])
    }

    public func recordRecovery(kind: String, detail: String, outcome: String, accountID: String, deviceID: String, resolved: Bool, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        let id = UUID()
        try? run("INSERT INTO recovery_operations (recovery_id, account_id, device_id, kind, detail, outcome, detected_at, resolved_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?);", [
            .text(id.uuidString), .text(accountID), .text(deviceID), .text(kind), .text(String(detail.prefix(300))), .text(outcome),
            .real(Self.millis(now)), resolved ? .real(Self.millis(now)) : .null,
        ])
    }

    public func recoveryOperations(accountID: String, deviceID: String, limit: Int = 50) -> [WLRERecoveryRecord] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT recovery_id, kind, detail, outcome, detected_at, resolved_at FROM recovery_operations WHERE account_id = ? AND device_id = ? ORDER BY detected_at DESC LIMIT ?;", [.text(accountID), .text(deviceID), .int(Int64(limit))])) ?? []
        return rows.compactMap { row in
            guard let id = UUID(uuidString: row.requiredText(0)) else { return nil }
            return WLRERecoveryRecord(
                recoveryID: id, accountID: accountID, deviceID: deviceID, kind: row.requiredText(1),
                detail: row.requiredText(2), outcome: row.requiredText(3),
                detectedAt: row.date(4) ?? Date(), resolvedAt: row.date(5)
            )
        }
    }

    public func appendEvent(
        category: String,
        name: String,
        correlationID: String? = nil,
        assetID: String? = nil,
        operationID: String? = nil,
        number: Double? = nil,
        text: String? = nil,
        at date: Date = Date()
    ) {
        lock.lock()
        defer { lock.unlock() }
        try? run("INSERT INTO replication_events (timestamp, category, name, correlation_id, asset_id, operation_id, number, text) VALUES (?, ?, ?, ?, ?, ?, ?, ?);", [
            .real(Self.millis(date)), .text(category), .text(name),
            correlationID.map { .text($0) } ?? .null, assetID.map { .text($0) } ?? .null, operationID.map { .text($0) } ?? .null,
            number.map { .real($0) } ?? .null, text.map { .text(String($0.prefix(200))) } ?? .null,
        ])
        let count = (try? query("SELECT COUNT(*) FROM replication_events;"))?.first?.int64(0) ?? 0
        if count > Int64(WLREConstants.eventJournalMaximumRows + 500) {
            try? run("DELETE FROM replication_events WHERE event_id IN (SELECT event_id FROM replication_events ORDER BY event_id ASC LIMIT ?);", [.int(Int64(count) - Int64(WLREConstants.eventJournalMaximumRows))])
        }
    }

    public func recentEvents(limit: Int = 100) -> [WLREJournalEvent] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT event_id, timestamp, category, name, correlation_id, asset_id, operation_id, number, text FROM replication_events ORDER BY event_id DESC LIMIT ?;", [.int(Int64(limit))])) ?? []
        return rows.compactMap { row in
            WLREJournalEvent(
                id: row.int64(0) ?? 0, timestamp: row.date(1) ?? Date(),
                category: row.requiredText(2), name: row.requiredText(3),
                correlationID: row.text(4), assetID: row.text(5), operationID: row.text(6),
                number: row.double(7), text: row.text(8)
            )
        }
    }

    public func events(assetID: String, limit: Int = 200) -> [WLREJournalEvent] {
        lock.lock()
        defer { lock.unlock() }
        let rows = (try? query("SELECT event_id, timestamp, category, name, correlation_id, asset_id, operation_id, number, text FROM replication_events WHERE asset_id = ? ORDER BY event_id DESC LIMIT ?;", [.text(assetID), .int(Int64(limit))])) ?? []
        return rows.compactMap { row in
            WLREJournalEvent(
                id: row.int64(0) ?? 0, timestamp: row.date(1) ?? Date(),
                category: row.requiredText(2), name: row.requiredText(3),
                correlationID: row.text(4), assetID: row.text(5), operationID: row.text(6),
                number: row.double(7), text: row.text(8)
            )
        }
    }

    public func pruneEvents(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        try? run("DELETE FROM replication_events WHERE timestamp < ?;", [.real(Self.millis(now.addingTimeInterval(-WLREConstants.eventJournalMaximumAge)))])
    }
}
