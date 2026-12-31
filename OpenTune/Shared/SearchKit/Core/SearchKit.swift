import Foundation
import OpenTuneCore

@MainActor
final class SearchKit {
    static let shared = SearchKit()

    let configuration: SearchConfiguration
    let coordinator: SearchCoordinator
    let history: SearchHistoryStore
    let governor: SearchWorkloadGovernor
    let cache: SearchCacheStore

    private let libraryStore = SearchLibraryStore()
    private var librarySnapshotProvider: (@MainActor () -> SearchLibrarySnapshot)?
    private var generation: UInt64 = 0
    private var isActivated = false
    private var libraryIsDirty = true
    private var synchronizeTask: Task<Void, Never>?
    private var policyTask: Task<Void, Never>?
    private var maintenanceTask: Task<Void, Never>?

    private init() {
        var configuration = SearchConfiguration.standard
        #if os(macOS)
        configuration.enabledCategories.removeAll { $0 == .radio }
        #endif
        self.configuration = configuration
        history = .shared
        governor = .shared
        cache = .shared
        coordinator = SearchCoordinator(configuration: configuration, libraryStore: libraryStore)
    }

    func nextGeneration() -> UInt64 {
        generation &+= 1
        return generation
    }

    func makeSession() -> SearchSession {
        SearchSession(kit: self)
    }

    func setLibrarySnapshotProvider(_ provider: @escaping @MainActor () -> SearchLibrarySnapshot) {
        librarySnapshotProvider = provider
        libraryStore.update(provider())
        libraryIsDirty = true
        if isActivated { scheduleSynchronization(after: .milliseconds(200)) }
    }

    func libraryDidChange() {
        if let provider = librarySnapshotProvider { libraryStore.update(provider()) }
        libraryIsDirty = true
        if isActivated { scheduleSynchronization(after: .seconds(1)) }
    }

    func activate() {
        maintenanceTask?.cancel()
        maintenanceTask = nil
        if policyTask == nil {
            let coordinator = coordinator
            let updates = governor.updates()
            policyTask = Task { [weak self] in
                for await policy in updates {
                    await coordinator.apply(policy)
                    if policy.allowsIndexMaintenance { self?.resumeDeferredSynchronization() }
                }
            }
        }
        isActivated = true
        if libraryIsDirty {
            libraryStore.update(librarySnapshotProvider?() ?? .empty)
            scheduleSynchronization(after: .milliseconds(300))
        }
    }

    func searchDidBecomeInactive() {
        guard maintenanceTask == nil else { return }
        let coordinator = coordinator
        maintenanceTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await coordinator.performMaintenanceIfDue()
            self?.maintenanceTask = nil
        }
    }

    func noteLyrics(_ lyrics: Lyrics, translatedLines: [String]? = nil, for song: Song) {
        guard isActivated, governor.policy.allowsIndexMaintenance else { return }
        let coordinator = coordinator
        Task(priority: .utility) {
            await coordinator.ingestLyrics(lyrics, translatedLines: translatedLines, for: song)
        }
    }

    func applicationDidEnterBackground() async {
        await history.flush()
        await cache.flush()
    }

    /// The background-task entry point: syncs the freshest library snapshot into the
    /// index and runs scheduled maintenance (FTS optimize + cache prune). Deliberately
    /// incremental — a full `rebuildIndex()` would drop learned selections, so
    /// scheduled maintenance must stay on the synchronize path.
    func performBackgroundMaintenance() async {
        guard isActivated else { return }
        if let provider = librarySnapshotProvider {
            libraryStore.update(provider())
        }
        let finished = await coordinator.synchronizeLibraryIfNeeded()
        if finished { libraryIsDirty = false }
        await coordinator.performMaintenanceIfDue()
    }

    func releaseMemory(aggressive: Bool) async {
        SearchDiagnostics.shared.count(.memoryPressureResponse)
        await coordinator.releaseMemory(aggressive: aggressive)
    }

    func songs(matching text: String, limit: Int = 25) async -> [Song] {
        let snapshot = await coordinator.searchOnce(text, category: .songs, generation: nextGeneration())
        var songs: [Song] = []
        for section in snapshot.sections where section.kind == .songs {
            for result in section.results {
                if let song = result.entity.song { songs.append(song) }
                if songs.count >= limit { return songs }
            }
        }
        return songs
    }

    func frequentSelections(limit: Int = 6) async -> [SearchEntity] {
        guard history.isRecordingEnabled else { return [] }
        return await coordinator.frequentSelections(limit: limit)
    }

    /// Bounded artist lookup for non-interactive resolvers (Siri, shortcuts). Returns the
    /// catalogue's artist hits in service order; the caller decides how strictly to match.
    func artistHits(matching text: String, limit: Int = 8) async -> [(name: String, browseId: String?)] {
        let snapshot = await coordinator.searchOnce(text, category: .artists, generation: nextGeneration())
        var hits: [(name: String, browseId: String?)] = []
        for section in snapshot.sections where section.kind == .artists {
            for result in section.results {
                hits.append((result.entity.title, result.entity.browseItem?.browseId))
                if hits.count >= limit { return hits }
            }
        }
        return hits
    }

    func artistBrowseID(named name: String) async -> String? {
        let wanted = SearchText.normalizedKey(name)
        guard !wanted.isEmpty else { return nil }
        let snapshot = await coordinator.searchOnce(name, category: .artists, generation: nextGeneration())
        for section in snapshot.sections where section.kind == .artists {
            for result in section.results where SearchText.normalizedKey(result.entity.title) == wanted {
                if let browseId = result.entity.browseItem?.browseId { return browseId }
            }
        }
        return nil
    }

    func clearHistory() {
        history.clear()
        let coordinator = coordinator
        Task(priority: .utility) { await coordinator.forgetLearning() }
    }

    func learn(selection entity: SearchEntity, queryText: String) {
        let text = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard history.isRecordingEnabled, !text.isEmpty else { return }
        let coordinator = coordinator
        Task(priority: .utility) { await coordinator.learn(selection: entity, queryText: text) }
    }

    func rebuildIndex() async {
        await coordinator.resetIndex()
        libraryIsDirty = true
        if isActivated { scheduleSynchronization(after: .milliseconds(50)) }
    }

    private func resumeDeferredSynchronization() {
        if isActivated, libraryIsDirty, synchronizeTask == nil { scheduleSynchronization(after: .seconds(1)) }
    }

    private func scheduleSynchronization(after delay: Duration) {
        synchronizeTask?.cancel()
        let coordinator = coordinator
        let store = libraryStore
        synchronizeTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            if let provider = self.librarySnapshotProvider {
                store.update(provider())
            }
            self.synchronizeTask = nil
            let finished = await coordinator.synchronizeLibraryIfNeeded()
            if finished, self.synchronizeTask == nil { self.libraryIsDirty = false }
        }
    }
}
