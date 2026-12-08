import Foundation
import SQLite3

struct SearchDatabaseError: Error, Sendable {
    var code: Int32
    var message: String

    var isCorruption: Bool {
        let primary = code & 0xFF
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }

    static let closed = SearchDatabaseError(code: SQLITE_MISUSE, message: "closed")
}

enum SearchDatabaseValue: Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    static func int(_ value: Int) -> SearchDatabaseValue { .integer(Int64(value)) }

    static func optionalInt(_ value: Int?) -> SearchDatabaseValue {
        value.map { .integer(Int64($0)) } ?? .null
    }

    static func date(_ value: Date?) -> SearchDatabaseValue {
        value.map { .real($0.timeIntervalSince1970) } ?? .null
    }
}

struct SearchDatabaseRow {
    fileprivate let statement: OpaquePointer

    func isNull(_ column: Int32) -> Bool {
        sqlite3_column_type(statement, column) == SQLITE_NULL
    }

    func integer(_ column: Int32) -> Int64 {
        sqlite3_column_int64(statement, column)
    }

    func int(_ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }

    func real(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    func date(_ column: Int32) -> Date? {
        isNull(column) ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, column))
    }

    func text(_ column: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: pointer)
    }

    func optionalText(_ column: Int32) -> String? {
        isNull(column) ? nil : text(column)
    }

    func blob(_ column: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard count > 0, let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }
}

final class SearchDatabase {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private var transactionDepth = 0
    private let statementLimit = 96

    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    init(url: URL) throws {
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(url.path, &connection, flags, nil)
        guard code == SQLITE_OK, let connection else {
            let message = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "open"
            if let connection { sqlite3_close_v2(connection) }
            throw SearchDatabaseError(code: code == SQLITE_OK ? SQLITE_CANTOPEN : code, message: message)
        }
        handle = connection
        sqlite3_extended_result_codes(connection, 1)
        sqlite3_busy_timeout(connection, 2_000)
    }

    deinit {
        close()
    }

    var isOpen: Bool { handle != nil }

    var isInTransaction: Bool { transactionDepth > 0 }

    var lastInsertRowID: Int64 {
        handle.map { sqlite3_last_insert_rowid($0) } ?? 0
    }

    var changes: Int {
        handle.map { Int(sqlite3_changes($0)) } ?? 0
    }

    func close() {
        clearStatementCache()
        if let handle { sqlite3_close_v2(handle) }
        handle = nil
        transactionDepth = 0
    }

    func clearStatementCache() {
        for statement in statements.values {
            sqlite3_finalize(statement)
        }
        statements.removeAll(keepingCapacity: false)
    }

    func releaseMemory() {
        guard transactionDepth == 0 else { return }
        clearStatementCache()
        if let handle { sqlite3_db_release_memory(handle) }
    }

    func configure() throws {
        try execute("PRAGMA auto_vacuum = INCREMENTAL")
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA cache_size = -1536")
        try execute("PRAGMA temp_store = MEMORY")
        try execute("PRAGMA wal_autocheckpoint = 400")
        try execute("PRAGMA journal_size_limit = 4194304")
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw SearchDatabaseError.closed }
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw failure(code) }
    }

    func run(_ sql: String, _ values: [SearchDatabaseValue] = []) throws {
        let statement = try prepared(sql)
        defer { recycle(statement) }
        try bind(values, to: statement)
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            code = sqlite3_step(statement)
        }
        guard code == SQLITE_DONE else { throw failure(code) }
    }

    func query<T>(_ sql: String, _ values: [SearchDatabaseValue] = [], map: (SearchDatabaseRow) -> T?) throws -> [T] {
        let statement = try prepared(sql)
        defer { recycle(statement) }
        try bind(values, to: statement)
        var results: [T] = []
        let row = SearchDatabaseRow(statement: statement)
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw failure(code) }
            if let value = map(row) { results.append(value) }
        }
        return results
    }

    func first<T>(_ sql: String, _ values: [SearchDatabaseValue] = [], map: (SearchDatabaseRow) -> T?) throws -> T? {
        let statement = try prepared(sql)
        defer { recycle(statement) }
        try bind(values, to: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure(code) }
        return map(SearchDatabaseRow(statement: statement))
    }

    func scalarInteger(_ sql: String, _ values: [SearchDatabaseValue] = []) throws -> Int64 {
        try first(sql, values) { $0.integer(0) } ?? 0
    }

    func scalarText(_ sql: String, _ values: [SearchDatabaseValue] = []) throws -> String? {
        try first(sql, values) { $0.optionalText(0) }
    }

    func transaction(_ body: () throws -> Void) throws {
        if transactionDepth > 0 {
            try body()
            return
        }
        try execute("BEGIN IMMEDIATE")
        transactionDepth = 1
        do {
            try body()
            transactionDepth = 0
            try execute("COMMIT")
        } catch {
            transactionDepth = 0
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        guard let handle else { throw SearchDatabaseError.closed }
        if let cached = statements[sql] {
            if sqlite3_stmt_busy(cached) == 0 { return cached }
            statements[sql] = nil
            sqlite3_finalize(cached)
        }
        if statements.count >= statementLimit {
            for (key, statement) in statements where sqlite3_stmt_busy(statement) == 0 {
                sqlite3_finalize(statement)
                statements[key] = nil
            }
        }
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil)
        guard code == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            throw failure(code)
        }
        statements[sql] = statement
        return statement
    }

    private func recycle(_ statement: OpaquePointer) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
    }

    private func bind(_ values: [SearchDatabaseValue], to statement: OpaquePointer) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case .null:
                code = sqlite3_bind_null(statement, index)
            case let .integer(number):
                code = sqlite3_bind_int64(statement, index, number)
            case let .real(number):
                code = sqlite3_bind_double(statement, index, number)
            case let .text(text):
                code = sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case let .blob(data):
                code = data.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(buffer.count), Self.transient)
                }
            }
            guard code == SQLITE_OK else { throw failure(code) }
        }
    }

    private func failure(_ code: Int32) -> SearchDatabaseError {
        let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed"
        return SearchDatabaseError(code: code, message: message)
    }
}
