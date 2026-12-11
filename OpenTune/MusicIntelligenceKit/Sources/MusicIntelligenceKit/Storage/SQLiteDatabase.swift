import Foundation
import SQLite3

private let MI_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Minimal, non-Sendable SQLite wrapper. Kept inside `LocalStorageEngine`'s
/// actor so no connection ever crosses an isolation boundary.
final class SQLiteDatabase {
    private var handle: OpaquePointer?

    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &db, flags, nil)
        guard status == SQLITE_OK, let db else {
            throw MIStorageError.open(status: status, message: String(cString: sqlite3_errmsg(db)))
        }
        handle = db
        sqlite3_busy_timeout(db, 3_000)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA synchronous=NORMAL;")
        try execute("PRAGMA secure_delete=ON;")
        try execute("PRAGMA temp_store=MEMORY;")
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    var lastError: String {
        guard let handle else { return "closed" }
        return String(cString: sqlite3_errmsg(handle))
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw MIStorageError.closed }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        guard status == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) } ?? lastError
            if let errorMessage { sqlite3_free(errorMessage) }
            throw MIStorageError.sql(status: status, message: message)
        }
    }

    func run(_ sql: String, bind: (Statement) -> Void = { _ in }) throws {
        let statement = try prepare(sql)
        defer { statement.finalize() }
        bind(statement)
        let status = statement.step()
        guard status == SQLITE_DONE || status == SQLITE_ROW else {
            throw MIStorageError.sql(status: status, message: lastError)
        }
    }

    func query<T>(_ sql: String, bind: (Statement) -> Void = { _ in }, map: (Statement) -> T) throws -> [T] {
        let statement = try prepare(sql)
        defer { statement.finalize() }
        bind(statement)
        var rows: [T] = []
        while true {
            let status = statement.step()
            if status == SQLITE_ROW {
                rows.append(map(statement))
            } else if status == SQLITE_DONE {
                break
            } else {
                throw MIStorageError.sql(status: status, message: lastError)
            }
        }
        return rows
    }

    func scalarInt(_ sql: String, bind: (Statement) -> Void = { _ in }) throws -> Int {
        try query(sql, bind: bind) { Int($0.int(0)) }.first ?? 0
    }

    func scalarDouble(_ sql: String, bind: (Statement) -> Void = { _ in }) throws -> Double {
        try query(sql, bind: bind) { $0.double(0) }.first ?? 0
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    func prepare(_ sql: String) throws -> Statement {
        guard let handle else { throw MIStorageError.closed }
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw MIStorageError.sql(status: status, message: lastError)
        }
        return Statement(handle: statement)
    }

    final class Statement {
        private let handle: OpaquePointer

        init(handle: OpaquePointer) { self.handle = handle }

        func finalize() { sqlite3_finalize(handle) }

        /// Clears bindings so the statement can be reused inside a batch loop.
        func reset() { sqlite3_reset(handle); sqlite3_clear_bindings(handle) }

        @discardableResult
        func step() -> Int32 { sqlite3_step(handle) }

        func bind(_ index: Int32, _ value: String?) {
            if let value { sqlite3_bind_text(handle, index, value, -1, MI_TRANSIENT) }
            else { sqlite3_bind_null(handle, index) }
        }

        func bind(_ index: Int32, _ value: Double?) {
            if let value { sqlite3_bind_double(handle, index, value) } else { sqlite3_bind_null(handle, index) }
        }

        func bind(_ index: Int32, _ value: Int?) {
            if let value { sqlite3_bind_int64(handle, index, Int64(value)) } else { sqlite3_bind_null(handle, index) }
        }

        func bind(_ index: Int32, _ value: Int64?) {
            if let value { sqlite3_bind_int64(handle, index, value) } else { sqlite3_bind_null(handle, index) }
        }

        func string(_ index: Int32) -> String? {
            guard let cString = sqlite3_column_text(handle, index) else { return nil }
            return String(cString: cString)
        }

        func double(_ index: Int32) -> Double { sqlite3_column_double(handle, index) }
        func int(_ index: Int32) -> Int64 { sqlite3_column_int64(handle, index) }
        func blob(_ index: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(handle, index) else { return nil }
            let length = Int(sqlite3_column_bytes(handle, index))
            return Data(bytes: bytes, count: length)
        }
        func bind(_ index: Int32, data: Data) {
            _ = data.withUnsafeBytes { buffer in
                sqlite3_bind_blob(handle, index, buffer.baseAddress, Int32(data.count), MI_TRANSIENT)
            }
        }
    }
}

public enum MIStorageError: Error, CustomStringConvertible {
    case open(status: Int32, message: String)
    case sql(status: Int32, message: String)
    case closed
    case corrupt(String)

    public var description: String {
        switch self {
        case let .open(status, message): return "open failed (\(status)): \(message)"
        case let .sql(status, message): return "sql failed (\(status)): \(message)"
        case .closed: return "database is closed"
        case let .corrupt(reason): return "database is corrupt: \(reason)"
        }
    }
}
