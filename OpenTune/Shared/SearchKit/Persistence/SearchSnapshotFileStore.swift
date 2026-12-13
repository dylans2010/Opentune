import Foundation

/// Generic versioned snapshot file: a JSON envelope `{version, storedAt,
/// value}` written atomically. Unreadable files are quarantined (renamed aside
/// instead of deleted, so a bug report can still recover them) and version
/// mismatches are treated as absence rather than failure.
actor SearchSnapshotFileStore<Value: Codable & Sendable> {
    private struct Envelope: Codable {
        var version: Int
        var storedAt: Date
        var value: Value
    }

    private let fileURL: URL
    private let version: Int
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(fileURL: URL, version: Int = 1) {
        self.fileURL = fileURL
        self.version = version
    }

    /// Decoded snapshot, or nil when absent, corrupt, or written under a
    /// different schema version.
    func load() -> Value? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        guard let envelope = try? decoder.decode(Envelope.self, from: data), envelope.version == version else {
            quarantine()
            return nil
        }
        return envelope.value
    }

    /// The stored timestamp of the last successful write, if readable.
    func storedAt() -> Date? {
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? decoder.decode(Envelope.self, from: data),
              envelope.version == version else { return nil }
        return envelope.storedAt
    }

    @discardableResult
    func save(_ value: Value) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try encoder.encode(Envelope(version: version, storedAt: Date(), value: value))
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: fileURL, options: .atomic)
            #endif
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Renames an unreadable file aside rather than deleting it outright.
    private func quarantine() {
        let stamped = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: fileURL, to: stamped)
    }
}
