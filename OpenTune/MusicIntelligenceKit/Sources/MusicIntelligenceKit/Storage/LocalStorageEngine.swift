import Foundation
import CryptoKit
import SQLite3
import MusicIntelligencePlatform

/// A device-only encryption key for learned intelligence. The Keychain item is
/// non-synchronisable; when the Keychain is unavailable the key lives in a
/// 0600 file inside the backup-excluded private directory.
struct IntelligenceEncryption {
    private let key: SymmetricKey

    init(identifier: String, directory: URL) {
        // Test hosts have no Keychain entitlement; the 0600 key file is used so
        // `swift test` never blocks on a system prompt.
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isTesting, let data = MIKeychainKey("app.listenify.intelligence", identifier), data.count >= 32 {
            key = SymmetricKey(data: data.prefix(32))
            return
        }
        let file = directory.appendingPathComponent("intelligence.key")
        if let data = try? Data(contentsOf: file), data.count >= 32 {
            key = SymmetricKey(data: data.prefix(32))
            return
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        if !MISecureRandom(&bytes, bytes.count) {
            // Last resort: deterministic fallback would be worse; use random API.
            for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        }
        let data = Data(bytes)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        _ = MIFileProtect(file)
        key = SymmetricKey(data: data)
    }

    func seal(_ data: Data) throws -> Data {
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else { throw MIStorageError.corrupt("seal") }
        return combined
    }

    func open(_ data: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: key)
    }
}

/// The local persistence layer for intelligence. One SQLite file, WAL mode,
/// secure delete, backup exclusion, file protection and encrypted snapshots.
public actor LocalStorageEngine {
    public struct Snapshot: Sendable {
        public var eventCount: Int
        public var oldestEvent: Date?
        public var newestEvent: Date?
        public var storageBytes: Int
        public var isEncrypted: Bool
    }

    private let directory: URL
    private let databaseURL: URL
    private var database: SQLiteDatabase
    private let encryption: IntelligenceEncryption

    public init(directory: URL) throws {
        self.directory = directory
        let prepared = MIPreparePrivateDirectory(directory)
        if !prepared {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        self.databaseURL = directory.appendingPathComponent("intelligence.sqlite")
        self.encryption = IntelligenceEncryption(identifier: "music-intelligence", directory: directory)
        self.database = try SQLiteDatabase(path: databaseURL.path)
        _ = MIFileProtect(databaseURL)
        _ = MIFileProtect(directory.appendingPathComponent("intelligence.sqlite-wal"))
        try Self.migrate(database)
    }

    private static func migrate(_ database: SQLiteDatabase) throws {
        try database.execute("""
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS events(
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            at REAL NOT NULL,
            session TEXT,
            item TEXT,
            artist TEXT,
            album TEXT,
            playlist TEXT,
            genre TEXT,
            year INTEGER,
            surface TEXT,
            origin TEXT,
            position INTEGER,
            duration_ms INTEGER,
            strength REAL NOT NULL,
            confidence REAL NOT NULL,
            hour INTEGER NOT NULL,
            weekday INTEGER NOT NULL,
            output TEXT,
            offline INTEGER NOT NULL,
            private INTEGER NOT NULL,
            query TEXT,
            version INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS events_at ON events(at DESC);
        CREATE INDEX IF NOT EXISTS events_item ON events(item, at DESC);
        CREATE INDEX IF NOT EXISTS events_kind ON events(kind, at DESC);
        CREATE INDEX IF NOT EXISTS events_artist ON events(artist, at DESC);
        CREATE TABLE IF NOT EXISTS preferences(
            dimension TEXT PRIMARY KEY,
            value REAL NOT NULL,
            confidence REAL NOT NULL,
            updated REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS edges(
            source TEXT NOT NULL,
            target TEXT NOT NULL,
            kind TEXT NOT NULL,
            weight REAL NOT NULL,
            updated REAL NOT NULL,
            PRIMARY KEY(source, target, kind)
        );
        CREATE TABLE IF NOT EXISTS exposures(
            item TEXT PRIMARY KEY,
            shown INTEGER NOT NULL,
            selected INTEGER NOT NULL,
            ignored INTEGER NOT NULL,
            dismissed INTEGER NOT NULL,
            last REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS counters(
            name TEXT PRIMARY KEY,
            value REAL NOT NULL
        );
        """)
        let current = try database.scalarInt("PRAGMA user_version;")
        if current < MusicIntelligenceVersion.schema {
            try database.execute("PRAGMA user_version=\(MusicIntelligenceVersion.schema);")
        }
    }

    // MARK: Events

    public func append(_ events: [MIEvent]) throws -> Int {
        guard !events.isEmpty else { return 0 }
        var inserted = 0
        try database.transaction {
            let statement = try database.prepare("""
            INSERT OR IGNORE INTO events(
                id, kind, at, session, item, artist, album, playlist, genre, year, surface, origin,
                position, duration_ms, strength, confidence, hour, weekday, output, offline, private,
                query, version
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?);
            """)
            defer { statement.finalize() }
            for event in events {
                statement.reset()
                statement.bind(1, event.id.uuidString)
                statement.bind(2, event.kind.rawValue)
                statement.bind(3, event.at.timeIntervalSince1970)
                statement.bind(4, event.sessionID?.uuidString)
                statement.bind(5, event.itemID)
                statement.bind(6, event.artistKey)
                statement.bind(7, event.albumID)
                statement.bind(8, event.playlistID)
                statement.bind(9, event.genreKey)
                statement.bind(10, event.releaseYear)
                statement.bind(11, event.surface)
                statement.bind(12, event.origin)
                statement.bind(13, event.position)
                statement.bind(14, event.durationMs)
                statement.bind(15, event.strength)
                statement.bind(16, event.confidence)
                statement.bind(17, event.context.hour)
                statement.bind(18, event.context.weekday)
                statement.bind(19, event.context.output.rawValue)
                statement.bind(20, event.context.isOffline ? 1 : 0)
                statement.bind(21, event.context.isPrivateSession ? 1 : 0)
                statement.bind(22, event.query)
                statement.bind(23, event.schemaVersion)
                if statement.step() == SQLITE_DONE {
                    inserted += 1
                }
            }
        }
        return inserted
    }

    public func count() throws -> Int {
        try database.scalarInt("SELECT COUNT(*) FROM events;")
    }

    public func recent(limit: Int) throws -> [MIEvent] {
        try database.query(
            "SELECT * FROM events ORDER BY at DESC LIMIT ?;",
            bind: { $0.bind(1, limit) }
        ) { row in
            MIEvent(
                id: UUID(uuidString: row.string(0) ?? "") ?? UUID(),
                kind: MIEventKind(rawValue: row.string(1) ?? "") ?? .itemOpened,
                at: Date(timeIntervalSince1970: row.double(2)),
                sessionID: (row.string(3)).flatMap(UUID.init(uuidString:)),
                itemID: row.string(4),
                artistKey: row.string(5),
                albumID: row.string(6),
                playlistID: row.string(7),
                genreKey: row.string(8),
                releaseYear: Int(row.int(9)),
                surface: row.string(10),
                origin: row.string(11),
                position: Int(row.int(12)),
                durationMs: row.int(13),
                strength: row.double(14),
                confidence: row.double(15),
                context: MIContext(
                    hour: Int(row.int(16)),
                    weekday: Int(row.int(17)),
                    output: MIContext.Output(rawValue: row.string(18) ?? "") ?? .unknown,
                    isOffline: row.int(19) != 0,
                    isPrivateSession: row.int(20) != 0
                ),
                query: row.string(21)
            )
        }
    }

    /// Groups plays per item in a time window; used for fast preference rebuilds.
    public func playCounts(since: Date) throws -> [String: Int] {
        var result: [String: Int] = [:]
        let rows = try database.query(
            "SELECT item, COUNT(*) FROM events WHERE kind IN ('playbackStarted','playbackCompleted') AND at >= ? AND item IS NOT NULL GROUP BY item;",
            bind: { $0.bind(1, since.timeIntervalSince1970) }
        ) { ($0.string(0) ?? "", Int($0.int(1))) }
        for (item, count) in rows where !item.isEmpty { result[item] = count }
        return result
    }

    public func kindCounts(since: Date) throws -> [MIEventKind: Int] {
        var result: [MIEventKind: Int] = [:]
        let rows = try database.query(
            "SELECT kind, COUNT(*) FROM events WHERE at >= ? GROUP BY kind;",
            bind: { $0.bind(1, since.timeIntervalSince1970) }
        ) { ($0.string(0) ?? "", Int($0.int(1))) }
        for (kind, count) in rows {
            if let kind = MIEventKind(rawValue: kind) { result[kind] = count }
        }
        return result
    }

    // MARK: Preferences

    public func loadPreferences() throws -> [String: (value: Double, confidence: Double)] {
        var result: [String: (Double, Double)] = [:]
        let rows = try database.query("SELECT dimension, value, confidence FROM preferences;") {
            ($0.string(0) ?? "", $0.double(1), $0.double(2))
        }
        for (key, value, confidence) in rows where !key.isEmpty {
            result[key] = (value, confidence)
        }
        return result
    }

    public func savePreferences(_ entries: [String: (value: Double, confidence: Double)]) throws {
        guard !entries.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        try database.transaction {
            let statement = try database.prepare("""
            INSERT INTO preferences(dimension, value, confidence, updated) VALUES(?,?,?,?)
            ON CONFLICT(dimension) DO UPDATE SET value=excluded.value,
                confidence=excluded.confidence, updated=excluded.updated;
            """)
            defer { statement.finalize() }
            for (key, entry) in entries {
                statement.reset()
                statement.bind(1, key)
                statement.bind(2, entry.value)
                statement.bind(3, entry.confidence)
                statement.bind(4, now)
                _ = statement.step()
            }
        }
    }

    // MARK: Graph

    public struct Edge: Sendable, Hashable {
        public var source: String
        public var target: String
        public var kind: String
        public var weight: Double
        public init(source: String, target: String, kind: String, weight: Double) {
            self.source = source
            self.target = target
            self.kind = kind
            self.weight = weight
        }
    }

    public func loadEdges() throws -> [Edge] {
        try database.query("SELECT source, target, kind, weight FROM edges;") {
            Edge(source: $0.string(0) ?? "", target: $0.string(1) ?? "", kind: $0.string(2) ?? "", weight: $0.double(3))
        }
    }

    public func saveEdges(_ edges: [Edge]) throws {
        guard !edges.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        try database.transaction {
            let statement = try database.prepare("""
            INSERT INTO edges(source, target, kind, weight, updated) VALUES(?,?,?,?,?)
            ON CONFLICT(source, target, kind) DO UPDATE SET weight=excluded.weight, updated=excluded.updated;
            """)
            defer { statement.finalize() }
            for edge in edges where !edge.source.isEmpty && !edge.target.isEmpty {
                statement.reset()
                statement.bind(1, edge.source)
                statement.bind(2, edge.target)
                statement.bind(3, edge.kind)
                statement.bind(4, edge.weight)
                statement.bind(5, now)
                _ = statement.step()
            }
        }
    }

    // MARK: Exposure ledger

    public func recordExposure(_ itemID: String, selected: Bool, dismissed: Bool) throws {
        try database.run("""
        INSERT INTO exposures(item, shown, selected, ignored, dismissed, last) VALUES(?,1,?,0,?,?)
        ON CONFLICT(item) DO UPDATE SET
            shown = exposures.shown + 1,
            selected = exposures.selected + excluded.selected,
            ignored = exposures.ignored + excluded.ignored,
            dismissed = exposures.dismissed + excluded.dismissed,
            last = excluded.last;
        """, bind: { statement in
            statement.bind(1, itemID)
            statement.bind(2, selected ? 1 : 0)
            statement.bind(3, dismissed ? 1 : 0)
            statement.bind(4, Date().timeIntervalSince1970)
        })
    }

    public func exposureCounts() throws -> [String: (shown: Int, selected: Int, ignored: Int, dismissed: Int, last: Date)] {
        var result: [String: (Int, Int, Int, Int, Date)] = [:]
        let rows = try database.query("SELECT item, shown, selected, ignored, dismissed, last FROM exposures;") {
            (
                $0.string(0) ?? "", Int($0.int(1)), Int($0.int(2)), Int($0.int(3)), Int($0.int(4)),
                Date(timeIntervalSince1970: $0.double(5))
            )
        }
        for (item, shown, selected, ignored, dismissed, last) in rows where !item.isEmpty {
            result[item] = (shown, selected, ignored, dismissed, last)
        }
        return result
    }

    // MARK: Counters

    public func setCounter(_ name: String, _ value: Double) throws {
        try database.run("""
        INSERT INTO counters(name, value) VALUES(?,?)
        ON CONFLICT(name) DO UPDATE SET value=excluded.value;
        """, bind: { $0.bind(1, name); $0.bind(2, value) })
    }

    public func counters() throws -> [String: Double] {
        var result: [String: Double] = [:]
        for (name, value) in try database.query("SELECT name, value FROM counters;", map: { ($0.string(0) ?? "", $0.double(1)) })
        where !name.isEmpty {
            result[name] = value
        }
        return result
    }

    // MARK: Snapshots (encrypted)

    public func saveEncrypted(_ data: Data, as name: String) throws {
        let sealed = try encryption.seal(data)
        let url = directory.appendingPathComponent("\(name).bin")
        try sealed.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        _ = MIFileProtect(url)
    }

    public func loadEncrypted(_ name: String) throws -> Data? {
        let url = directory.appendingPathComponent("\(name).bin")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try encryption.open(data)
    }

    // MARK: Maintenance

    public func prune(olderThan date: Date, keepingKinds: Set<MIEventKind> = []) throws -> Int {
        let protected = keepingKinds.isEmpty
            ? ""
            : " AND kind NOT IN (\(keepingKinds.map { "'\($0.rawValue)'" }.joined(separator: ",")))"
        let before = try count()
        try database.execute("DELETE FROM events WHERE at < \(date.timeIntervalSince1970)\(protected);")
        let after = try count()
        return before - after
    }

    public func enforceEventLimit(_ limit: Int) throws {
        guard limit > 0 else { return }
        let total = try count()
        guard total > limit else { return }
        try database.execute("""
        DELETE FROM events WHERE id IN (
            SELECT id FROM events ORDER BY at ASC LIMIT \(total - limit)
        );
        """)
    }

    public func reset() throws {
        try database.execute("""
        DELETE FROM events; DELETE FROM preferences; DELETE FROM edges;
        DELETE FROM exposures; DELETE FROM counters;
        """)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("model.bin"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("profile.bin"))
        vacuum()
    }

    public func vacuum() {
        try? database.execute("PRAGMA wal_checkpoint(TRUNCATE);")
        try? database.execute("VACUUM;")
    }

    public func storageBytes() -> Int {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total = 0
        for url in contents {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += size
        }
        return total
    }

    public func snapshot() throws -> Snapshot {
        let count = try self.count()
        let oldest = try database.query("SELECT MIN(at) FROM events;") { $0.double(0) }.first
        let newest = try database.query("SELECT MAX(at) FROM events;") { $0.double(0) }.first
        return Snapshot(
            eventCount: count,
            oldestEvent: oldest.map { Date(timeIntervalSince1970: $0) },
            newestEvent: newest.map { Date(timeIntervalSince1970: $0) },
            storageBytes: storageBytes(),
            isEncrypted: FileManager.default.fileExists(atPath: directory.appendingPathComponent("model.bin").path)
        )
    }

    /// Runs SQLite's integrity check; used by `IntelligenceRecoveryEngine`.
    public func integrityCheck() -> Bool {
        (try? database.query("PRAGMA integrity_check;") { $0.string(0) == "ok" }.allSatisfy { $0 }) ?? false
    }

    public func backupCorruptDatabase() {
        let stamp = Int(Date().timeIntervalSince1970)
        let target = directory.appendingPathComponent("intelligence-corrupt-\(stamp).sqlite")
        try? FileManager.default.copyItem(at: databaseURL, to: target)
        _ = MIFileProtect(target)
    }

    public func rebuild(from events: [MIEvent]) throws {
        try reset()
        _ = try append(events)
    }
}

/// Convenience factory matching Listenify's folder conventions.
public enum MIDefaultLocation {
    public static func directory(appGroupSupport: URL?) -> URL {
        let base = appGroupSupport
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("OpenTune/MusicIntelligence", isDirectory: true)
    }
}
