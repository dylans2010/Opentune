import Foundation

/// Typed accessor over the index database's `meta` key-value table. Keeps
/// ad-hoc stringly-typed reads behind `SearchDatabase.meta(_:)` out of callers
/// and gives bookkeeping keys a typed get/set/remove surface.
///
/// Not `Sendable`: it wraps `SearchDatabase`, which is a connection owned by
/// whichever serial context opened it (the index actor).
struct SearchMetaStore {
    let database: SearchDatabase

    init(database: SearchDatabase) {
        self.database = database
    }

    func string(_ key: String) throws -> String? {
        try database.meta(key)
    }

    func setString(_ key: String, _ value: String) throws {
        try database.setMeta(key, value)
    }

    func integer(_ key: String) throws -> Int64? {
        try database.meta(key).flatMap { Int64($0) }
    }

    func setInteger(_ key: String, _ value: Int64) throws {
        try database.setMeta(key, String(value))
    }

    func double(_ key: String) throws -> Double? {
        try database.meta(key).flatMap { Double($0) }
    }

    func setDouble(_ key: String, _ value: Double) throws {
        try database.setMeta(key, String(value))
    }

    /// Dates are stored as seconds since 1970, matching the `REAL` columns.
    func date(_ key: String) throws -> Date? {
        try database.meta(key).flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
    }

    func setDate(_ key: String, _ value: Date) throws {
        try database.setMeta(key, String(value.timeIntervalSince1970))
    }

    func flag(_ key: String) throws -> Bool {
        try database.meta(key) == "1"
    }

    func setFlag(_ key: String, _ value: Bool) throws {
        try database.setMeta(key, value ? "1" : "0")
    }

    func remove(_ key: String) throws {
        try database.removeMeta(key)
    }

    /// All meta keys sharing a prefix — e.g. every `"learning."` key.
    func keys(withPrefix prefix: String) throws -> [String] {
        try database.query("SELECT key FROM meta WHERE key LIKE ?1 ORDER BY key", [.text(prefix + "%")]) {
            $0.text(0)
        }
    }

    /// Removes every key sharing a prefix inside one transaction.
    func removeAll(withPrefix prefix: String) throws -> Int {
        let keys = try keys(withPrefix: prefix)
        try database.transaction {
            for key in keys {
                try database.removeMeta(key)
            }
        }
        return keys.count
    }
}
