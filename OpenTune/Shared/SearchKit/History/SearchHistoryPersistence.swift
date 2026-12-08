import Foundation

actor SearchHistoryPersistence {
    private struct Envelope: Codable {
        var version: Int
        var entries: [SearchHistoryEntry]
    }

    static let version = 1

    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func load() -> [SearchHistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.version == Self.version else {
            try? FileManager.default.removeItem(at: fileURL)
            return []
        }
        return envelope.entries
    }

    @discardableResult
    func save(_ entries: [SearchHistoryEntry]) -> Bool {
        guard !entries.isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            return !FileManager.default.fileExists(atPath: fileURL.path)
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(Envelope(version: Self.version, entries: entries))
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
}
