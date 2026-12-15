import Foundation
import OpenTuneCore
import WidgetKit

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
    private var previousDailyID: String?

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
        let picks = queue.picks.filter { songs.contains($0.song) }
        if !Calendar.current.isDateInToday(queue.generated) { previousDailyID = queue.picks.first?.id }
        STNWidgetSnapshot.publish(picks.first)
        return STNResults(picks: picks, feedback: saved)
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
        let libraryChanged = index?.hasChanges ?? true
        try index?.checkpoint()
        let saved = try profile(store)
        let ranker = STNSongRanker(store: saved)
        let queue = index?.read(STNQueue.self, "STNQueue\(STNSegmentAnalyzer.version)")
        if let queue, !Calendar.current.isDateInToday(queue.generated) { previousDailyID = queue.picks.first?.id }
        if maintenance {
            backlog.removeAll()
            return try publish(store)
        }
        let cutoff = Date.now.addingTimeInterval(force ? 0 : -6 * 3600)
        let entries = index?.entries.values ?? [:].values
        let priorities = entries.compactMap { entry -> (String, Double)? in
            let missingAudio = entry.track.downloadDate != nil && entry.analysis?.audioDate == nil
            guard changed.contains(entry.track.id) || (entry.checkedAt ?? .distantPast) < cutoff else { return nil }
            let priority = (entry.checkedAt == nil ? 2.0 : 0) + (missingAudio ? 1.0 : 0)
            return (entry.track.id, priority + ranker.score(entry))
        }
        if priorities.isEmpty, !force, !libraryChanged, let queue, !queue.picks.isEmpty,
           queue.revision == saved.revision, Calendar.current.isDateInToday(queue.generated),
           STNPreferenceLearning.daypart(queue.generated) == ranker.time,
           Date.now.timeIntervalSince(queue.generated) < 3600 {
            backlog.removeAll()
            STNWidgetSnapshot.publish(queue.picks.first)
            return STNResults(picks: queue.picks, feedback: saved)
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

    func recommendations(_ store: LibraryStore, strategy: STNStrategy,
                         intent: STNExpressionSession? = nil, only: String? = nil) throws -> [STNRecommendation] {
        try requireActive()
        if index == nil { index = STNIndexStore(directory: folder) }
        let library = Set(store.allLibrarySongs().filter { !$0.isLocalTrack })
        let available = index?.entries.filter { (only == nil || only == $0.key) && library.contains($0.value.track.song) } ?? [:]
        var picks = STNSongRanker(store: try profile(store), strategy: strategy, intent: intent).queue(from: available)
        if strategy == .daily, picks.count > 1, picks.first?.id == previousDailyID {
            picks.append(picks.removeFirst())
        }
        try requireActive()
        return picks
    }

    func mutate(_ mutation: STNMutation, store: LibraryStore) throws -> STNFeedbackStore {
        try requireActive()
        var saved = try profile(store)
        try saved.apply(mutation, in: store.directory.appendingPathComponent("STN"))
        feedback = saved
        return saved
    }

    func refreshQueue(_ store: LibraryStore) throws -> STNResults {
        try requireActive()
        if index == nil { index = STNIndexStore(directory: folder) }
        return try publish(store)
    }

    private func publish(_ store: LibraryStore) throws -> STNResults {
        try requireActive()
        let saved = try profile(store)
        let picks = try recommendations(store, strategy: .daily)
        try requireActive()
        let queue = STNQueue(revision: saved.revision, generated: .now, picks: picks)
        try index?.write(queue, "STNQueue\(STNSegmentAnalyzer.version)")
        STNWidgetSnapshot.publish(picks.first)
        if backlog.isEmpty { STNNotificationManager.offer(picks.first) }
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
        return STNResults(picks: [], feedback: saved)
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
        previousDailyID = nil
    }

    func clearCache() {
        purgeCacheMemory()
        STNWidgetSnapshot.publish(nil)
        try? FileManager.default.removeItem(at: folder)
    }
}

extension STNWidgetSnapshot {
    static func publish(_ pick: STNRecommendation?) {
        let value = pick.map {
            Self(title: $0.song.title, artist: $0.song.artist, range: $0.segment.range,
                 hue: $0.color.hue, saturation: $0.color.saturation, brightness: $0.color.brightness)
        }
        guard read() != value else { return }
        if value != nil && !FeatureFlags.isEnabled(FeatureFlags.songToNote) { return }
        let defaults = SCControlStateManager.shared.groupDefaults
        if let value { defaults?.set(try? JSONEncoder().encode(value), forKey: kind) }
        else { defaults?.removeObject(forKey: kind) }
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
