import Foundation

public actor SearchSessionIntelligenceEngine {
    private struct StoredAnchor: Codable, Sendable {
        var schemaVersion: Int
        var anchor: SearchSessionAnchor
    }

    private let storage: any RecommendationStorageLocation
    private let scopeIdentifier: String
    private var current: SearchSessionAnchor?
    private var generation: UInt64 = 0
    private var didRestore = false

    public init(storage: any RecommendationStorageLocation, scopeIdentifier: String = "default") {
        self.storage = storage
        self.scopeIdentifier = IndividualPersonalizationSystem.sanitize(scopeIdentifier)
    }

    public func establish(
        anchor item: MusicItem,
        origin originInput: PlaybackOriginMetadata,
        at date: Date = Date()
    ) -> SearchSessionAnchor {
        restoreIfNeeded()
        generation += 1
        var origin = originInput
        let sessionID = originInput.sessionID ?? UUID()
        origin.sessionID = sessionID
        if origin.kind != .siri { origin.kind = .search }
        origin.isUserInitiated = true
        origin.recommendationPolicy = .search
        let anchor = SearchSessionAnchor(
            item: item,
            origin: origin,
            sessionID: sessionID,
            generation: generation,
            establishedAt: date
        )
        current = anchor
        persist(anchor)
        return anchor
    }

    public func establishIfNeeded(
        anchor item: MusicItem,
        origin originInput: PlaybackOriginMetadata,
        at date: Date = Date()
    ) -> SearchSessionAnchor {
        restoreIfNeeded()
        if let current,
           let sessionID = originInput.sessionID,
           current.sessionID == sessionID {
            return current
        }
        return establish(anchor: item, origin: originInput, at: date)
    }

    public func currentAnchor() -> SearchSessionAnchor? {
        restoreIfNeeded()
        return current
    }

    /// Records a meaningful rejection of a session-generated recommendation.
    /// Returns the session's total rejection count (0 when the session is not
    /// current or unknown).
    @discardableResult
    public func noteRecommendationRejection(sessionID: UUID) -> Int {
        restoreIfNeeded()
        guard var anchor = current, anchor.sessionID == sessionID else { return 0 }
        anchor.rejectionCount += 1
        current = anchor
        persist(anchor)
        return anchor.rejectionCount
    }

    public func isCurrent(sessionID: UUID?, generation: UInt64?) -> Bool {
        restoreIfNeeded()
        guard let current else { return false }
        if let sessionID, current.sessionID != sessionID { return false }
        if let generation, current.generation != generation { return false }
        return true
    }

    public func clearIfCurrent(sessionID: UUID) {
        restoreIfNeeded()
        guard current?.sessionID == sessionID else { return }
        clear()
    }

    public func clear() {
        current = nil
        didRestore = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    private var directory: URL {
        storage.persistentRoot
            .appendingPathComponent("RecommendationKit", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(scopeIdentifier, isDirectory: true)
    }

    private var fileURL: URL {
        directory.appendingPathComponent("search-session-anchor.json")
    }

    private func restoreIfNeeded() {
        guard !didRestore else { return }
        didRestore = true
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let stored = try? JSONDecoder().decode(StoredAnchor.self, from: data),
              stored.schemaVersion <= SearchSessionAnchor.currentSchemaVersion,
              stored.anchor.item.isTrack,
              !stored.anchor.item.id.isEmpty
        else {
            quarantineUnreadableFile()
            return
        }
        current = stored.anchor
        generation = max(generation, stored.anchor.generation)
    }

    private func persist(_ anchor: SearchSessionAnchor) {
        let stored = StoredAnchor(schemaVersion: SearchSessionAnchor.currentSchemaVersion, anchor: anchor)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Persistence failure must never interrupt playback or recommendation generation.
        }
    }

    private func quarantineUnreadableFile() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let quarantined = directory.appendingPathComponent("search-session-anchor.unreadable.json")
        try? FileManager.default.removeItem(at: quarantined)
        try? FileManager.default.moveItem(at: fileURL, to: quarantined)
    }
}
