import Foundation
import OpenTuneCore

struct STNResults: Sendable {
    var picks: [STNRecommendation]
    var feedback: STNFeedbackStore
    var pending = false
}

actor STNEngine: FeatureCacheParticipant {
    static let shared = STNEngine()
    nonisolated let cacheID = "STN"
    nonisolated var cacheDisplayName: String { String(localized: "Song to Note") }
    private var folder: URL { FeatureCacheDirectory.url("STN") }
    private var index: STNIndexStore?
    private var feedback: STNFeedbackStore?
    private var generation = 0
    private var backlog = [String]()

    private func requireActive() throws {
        try Task.checkCancellation()
        guard FeatureFlags.isEnabled(FeatureFlags.songToNote) else { throw CancellationError() }
    }

    private func profile(_ store: LibraryStore) throws -> STNFeedbackStore {
        if let feedback { return feedback }
        let saved = try STNFeedbackStore.load(from: store.directory.appendingPathComponent("STN"))
        feedback = saved
        return saved
    }

    func cached(_ store: LibraryStore) throws -> STNResults {
        try requireActive()
        let saved = try profile(store)
        let path = folder.appendingPathComponent("STNQueue\(STNSegmentAnalyzer.version)")
        guard let data = try? Data(contentsOf: path),
              let queue = try? PropertyListDecoder().decode(STNQueue.self, from: data),
              queue.revision == saved.revision else { return STNResults(picks: [], feedback: saved) }
        let songs = Set(store.allLibrarySongs().filter { !$0.isLocalTrack })
        return STNResults(picks: queue.picks.filter { songs.contains($0.song) }, feedback: saved)
    }

    func prepare(_ store: LibraryStore, force: Bool, maintenance: Bool,
                 changed: Set<String> = []) async throws -> STNResults {
        try requireActive()
        generation &+= 1
        let token = generation
        let tracks = try await STNLibraryIndexer.tracks(in: store)
        try requireActive()
        guard token == generation else { throw CancellationError() }
        if index == nil { index = STNIndexStore(directory: folder) }
        index?.reconcile(tracks)
        try index?.checkpoint()
        let ranker = STNSongRanker(store: try profile(store))
        if maintenance { return try publish(store) }
        let cutoff = Date.now.addingTimeInterval(force ? 0 : -6 * 3600)
        let entries = index?.entries.values ?? [:].values
        let priorities = entries.compactMap { entry -> (String, Double)? in
            let missingAudio = entry.track.downloadDate != nil && entry.analysis?.audioDate == nil
            guard changed.contains(entry.track.id) || (entry.checkedAt ?? .distantPast) < cutoff else { return nil }
            let priority = (entry.checkedAt == nil ? 2.0 : 0) + (missingAudio ? 1.0 : 0)
            return (entry.track.id, priority + ranker.score(entry))
        }
        backlog = priorities.sorted { $0.1 < $1.1 }.map(\.0)
        return try await advance(store, token: token)
    }

    func advance(_ store: LibraryStore, token: Int? = nil) async throws -> STNResults {
        let expected = token ?? generation
        let started = ContinuousClock.now
        for _ in 0..<32 {
            try requireActive()
            let conditions = await BackgroundWorkCoordinator.shared.currentConditions()
            let allowed = await MainActor.run {
                let policy = AppPerformanceSystem.shared.coordinator.policy
                return policy.allowsLibraryIndexing && policy.allowsDiscretionaryIntelligence
            }
            guard expected == generation else { throw CancellationError() }
            guard allowed, !conditions.isMemoryPressured, !conditions.isLowPowerModeEnabled,
                  !conditions.isThermallyConstrained, !conditions.isPlaybackStarting, !conditions.isPlaybackActive else {
                backlog.removeAll()
                break
            }
            guard let id = backlog.last, let entry = index?.entries[id] else { break }
            let updated = try await STNLibraryIndexer.inspect(entry, store: store, decode: true)
            try requireActive()
            guard expected == generation else { throw CancellationError() }
            backlog.removeLast()
            index?.update(updated)
            if started.duration(to: .now) > .milliseconds(150) { break }
        }
        try index?.checkpoint()
        return try publish(store)
    }

    private func publish(_ store: LibraryStore) throws -> STNResults {
        try requireActive()
        let saved = try profile(store)
        let picks = STNSongRanker(store: saved).queue(from: index?.entries ?? [:])
        try requireActive()
        let queue = STNQueue(revision: saved.revision, generated: .now, picks: picks)
        try index?.write(queue, "STNQueue\(STNSegmentAnalyzer.version)")
        return STNResults(picks: picks, feedback: saved, pending: !backlog.isEmpty)
    }

    func record(_ pick: STNRecommendation, feedback response: STNFeedback?, store: LibraryStore) async throws -> STNResults {
        try requireActive()
        var interpreted: STNFeedback?
        if let response { interpreted = await STNFeedbackEngine.interpret(response, for: pick) }
        try requireActive()
        var saved = try profile(store)
        try saved.record(pick, feedback: interpreted, in: store.directory.appendingPathComponent("STN"))
        feedback = saved
        if response == nil { return STNResults(picks: [], feedback: saved) }
        if index == nil { index = STNIndexStore(directory: folder) }
        return try publish(store)
    }

    func cacheMetrics() -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: folder)
        return FeatureCacheMetrics(id: cacheID, displayName: cacheDisplayName, diskBytes: usage.bytes,
                                   diskEntries: usage.entries, memoryEntries: index?.entries.count ?? 0)
    }

    func purgeCacheMemory() {
        generation &+= 1
        backlog.removeAll()
        index = nil
    }

    func clearCache() {
        purgeCacheMemory()
        try? FileManager.default.removeItem(at: folder)
    }
}
