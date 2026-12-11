import Foundation
import OpenTuneCore

enum AXTrackReadiness: String, Sendable {
    case unresolved
    case resolving
    case waitingForPreparation
    case preparing
    case partiallyBuffered
    case ready
    case playing
    case completed
    case failed
    case expired
}

actor AXPlaybackReadinessEngine {
    private(set) var states: [String: AXTrackReadiness] = [:]

    static let shared = AXPlaybackReadinessEngine()

    func set(_ readiness: AXTrackReadiness, for videoId: String) {
        states[videoId] = readiness
    }

    func readiness(for videoId: String) -> AXTrackReadiness {
        states[videoId] ?? .unresolved
    }

    func isReady(for videoId: String) -> Bool {
        states[videoId] == .ready || states[videoId] == .partiallyBuffered
    }

    func reset() {
        states.removeAll()
    }

    func verify(_ song: Song) async -> AXTrackReadiness {
        if song.isLocalTrack {
            return song.localFileName != nil ? .ready : .unresolved
        }
        return await Innertube.shared.cachedStream(song.videoId) != nil ? .ready : .unresolved
    }
}

struct AXPredictiveBufferEngine {
    static func windowDepth(performance: AXPerformanceController) -> Int {
        if !performance.prefetchAllowed { return 0 }
        return performance.constrainedResources ? 3 : 6
    }

    static func concurrency(performance: AXPerformanceController) -> Int {
        performance.constrainedResources ? 1 : 2
    }
}

enum AXPreloadPriority: Int, Sendable, Comparable {
    case critical = 0
    case high = 1
    case normal = 2
    case low = 3

    static func < (lhs: AXPreloadPriority, rhs: AXPreloadPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

actor AXTrackPreloadingEngine {
    private var inFlight: [String: Task<Bool, Never>] = [:]

    func preload(_ song: Song, priority: AXPreloadPriority) async -> Bool {
        if let task = inFlight[song.videoId] { return await task.value }
        let task = Task(priority: priority.taskPriority) {
            await MusicRepository.prefetchStream(for: song)
        }
        inFlight[song.videoId] = task
        let result = await task.value
        inFlight[song.videoId] = nil
        return result
    }

    func cancelAll() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    func cancelObsolete(keeping videoIds: Set<String>) {
        for (id, task) in inFlight where !videoIds.contains(id) {
            task.cancel()
            inFlight[id] = nil
        }
    }
}

private extension AXPreloadPriority {
    var taskPriority: TaskPriority {
        switch self {
        case .critical: return .high
        case .high: return .high
        case .normal: return .medium
        case .low: return .low
        }
    }
}

actor AXTemporaryCacheManager: FeatureCacheParticipant {
    nonisolated let cacheID = "dj-session"
    nonisolated let cacheDisplayName = "DJ Session"

    static let shared = AXTemporaryCacheManager()
    static let maxEntries = 60
    static let maxAge: TimeInterval = 24 * 3_600

    struct Entry: Codable, Sendable {
        var videoId: String
        var preparedAt: Date
        var ready: Bool
    }

    nonisolated let directory: URL
    private var entries: [Entry] = []
    private var protectedIds: Set<String> = []

    init(directory: URL? = nil) {
        self.directory = directory ?? FeatureCacheDirectory.url("DJSession")
    }

    func protect(_ videoId: String) {
        protectedIds.insert(videoId)
    }

    func unprotect(_ videoId: String) {
        protectedIds.remove(videoId)
    }

    func isProtected(_ videoId: String) -> Bool {
        protectedIds.contains(videoId)
    }

    func recordPrepared(_ song: Song, ready: Bool) {
        guard !song.isLocalTrack else { return }
        entries.removeAll { $0.videoId == song.videoId }
        entries.append(Entry(videoId: song.videoId, preparedAt: Date(), ready: ready))
        pruneExpired()
    }

    func preparedIds() -> Set<String> {
        Set(entries.filter(\.ready).map(\.videoId))
    }

    func storageBytes() -> Int64 {
        FeatureCacheDirectory.usage(of: directory).bytes
    }

    func evictUnprotected(currentIds: Set<String>) {
        let now = Date()
        entries.removeAll { entry in
            !protectedIds.contains(entry.videoId)
                && !currentIds.contains(entry.videoId)
                && now.timeIntervalSince(entry.preparedAt) > Self.maxAge
        }
    }

    func clearSession() {
        entries.removeAll { !protectedIds.contains($0.videoId) }
        try? FileManager.default.removeItem(at: manifestURL)
    }

    private func pruneExpired() {
        let now = Date()
        entries.removeAll { !protectedIds.contains($0.videoId) && now.timeIntervalSince($0.preparedAt) > Self.maxAge }
        if entries.count > Self.maxEntries {
            let overflow = entries.count - Self.maxEntries
            let removable = entries.filter { !protectedIds.contains($0.videoId) }.prefix(overflow)
            let removableIds = Set(removable.map(\.videoId))
            entries.removeAll { removableIds.contains($0.videoId) }
        }
        saveManifest()
    }

    private var manifestURL: URL {
        directory.appendingPathComponent("prepared.json")
    }

    private func saveManifest() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: manifestURL, options: .atomic)
        }
    }

    func loadManifest() {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = decoded
        pruneExpired()
    }

    func cacheMetrics() -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID, displayName: cacheDisplayName,
            diskBytes: usage.bytes, diskEntries: usage.entries + entries.count
        )
    }

    func purgeCacheMemory() {}

    func clearCache() {
        entries.removeAll()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func pruneCache() {
        pruneExpired()
    }

    #if os(iOS)
    @MainActor
    func registerWithGlobalCache() {
        GlobalCacheManager.shared.register(self)
    }
    #endif
}

@MainActor
final class AXQueuePreparationEngine: ObservableObject {
    static let shared = AXQueuePreparationEngine()

    private let readiness = AXPlaybackReadinessEngine.shared
    private let preloader = AXTrackPreloadingEngine()
    private let tempCache = AXTemporaryCacheManager.shared
    private let performance = AXPerformanceController.shared
    private var prepareTask: Task<Void, Never>?
    private var preparedSignature = ""

    private init() {
        #if os(iOS)
        tempCache.registerWithGlobalCache()
        #endif
    }

    func updateQueue(
        current: Song?,
        upNext: [Song],
        nextSegmentSongs: [Song]
    ) {
        var prioritized: [(Song, AXPreloadPriority)] = []
        if let current {
            prioritized.append((current, .critical))
            Task { await tempCache.protect(current.videoId) }
        }
        if let next = upNext.first {
            prioritized.append((next, .critical))
        }
        let depth = AXPredictiveBufferEngine.windowDepth(performance: performance)
        for song in upNext.dropFirst().prefix(depth) {
            prioritized.append((song, .high))
        }
        if let nextFirst = nextSegmentSongs.first {
            prioritized.append((nextFirst, .high))
        }
        for song in nextSegmentSongs.dropFirst().prefix(2) {
            prioritized.append((song, .normal))
        }
        let signature = prioritized.map(\.0.videoId).joined(separator: ",")
        guard signature != preparedSignature else { return }
        preparedSignature = signature

        let protected = Set(prioritized.prefix(3).map(\.0.videoId))
        prepareTask?.cancel()
        prepareTask = Task { [weak self] in
            guard let self else { return }
            let cellular = await NetworkMonitor.shared.status.isCellular
            let allowed: [(Song, AXPreloadPriority)]
            if cellular, !DJVoiceSettings.cellularPreparation {
                allowed = prioritized.filter { $0.1 == .critical }
            } else {
                allowed = prioritized
            }
            await preloader.cancelObsolete(keeping: Set(allowed.map(\.0.videoId)))
            for (song, priority) in allowed {
                guard !Task.isCancelled else { return }
                let existing = await readiness.verify(song)
                if existing == .ready {
                    await readiness.set(.ready, for: song.videoId)
                    await tempCache.recordPrepared(song, ready: true)
                    continue
                }
                await readiness.set(.preparing, for: song.videoId)
                let ok = await preloader.preload(song, priority: priority)
                guard !Task.isCancelled else { return }
                await readiness.set(ok ? .ready : .failed, for: song.videoId)
                await tempCache.recordPrepared(song, ready: ok)
            }
            let keep = Set(allowed.map(\.0.videoId))
            await tempCache.evictUnprotected(currentIds: keep.union(protected))
        }
    }

    func markPlaying(_ song: Song) {
        preparedSignature = ""
        Task {
            await tempCache.protect(song.videoId)
            await readiness.set(.playing, for: song.videoId)
        }
    }

    func markCompleted(_ song: Song) {
        Task {
            await readiness.set(.completed, for: song.videoId)
            await tempCache.unprotect(song.videoId)
        }
    }

    func reset() {
        prepareTask?.cancel()
        prepareTask = nil
        preparedSignature = ""
        Task {
            await preloader.cancelAll()
            await readiness.reset()
            await tempCache.clearSession()
        }
    }
}
