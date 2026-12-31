import Combine
import Foundation
import OpenTuneCore

/// Owns the Mood Stations session: building a real batch from the library and
/// the catalogue, keeping it filled while it plays, and adapting to feedback.
/// Every async step is tied to a session generation so stale starts and fills
/// can never overwrite a newer station or end one that is still playing.
@MainActor
final class MoodStationManager: ObservableObject {
    static let shared = MoodStationManager()

    @Published private(set) var library = MoodStationLibrary()
    @Published private(set) var previews: [String: [Song]] = [:]
    @Published private(set) var activeStationID: String?
    @Published private(set) var startingStationID: String?
    @Published private(set) var upcoming: [Song] = []
    @Published private(set) var current: Song?
    @Published private(set) var isExtending = false
    @Published var errorMessage: String?

    private weak var player: Player?
    private weak var musicLibrary: Library?
    private var loaded = false
    private var loadTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var fillTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var queueObserver: AnyCancellable?
    private var signals = SessionSignals()
    private var stationQueueIds: Set<String> = []
    private var round = 0
    private var saveTask: Task<Void, Never>?

    /// The active playback session. Bumped on every start/end so callbacks
    /// from a previous station cannot touch the current one.
    private var sessionGeneration = UUID()
    /// The in-flight start request, used to reject cancelled or superseded starts.
    private var startGeneration = UUID()
    private var fillToken = UUID()

    /// Refill a few songs before the queue runs dry. Six queued songs leave
    /// plenty of time for the next catalogue round even on a slow network.
    private let refillThreshold = 6

    private struct Build: Sendable {
        var songs: [Song]
        var pool: [Song]
        var online: Bool
    }

    private init() {}

    private nonisolated static var fileURL: URL {
        IntelligenceDocument.directory("MoodStations").appendingPathComponent("stations.json")
    }

    private nonisolated static func poolKey(_ id: String) -> String { "station-pool-\(id)" }

    func attach(library: Library, player: Player) {
        musicLibrary = library
        self.player = player
    }

    var stations: [MoodStation] {
        let all = library.all
        let suggested = MoodStationKind.suggested(forHour: Calendar.current.component(.hour, from: Date()))
        guard let index = all.firstIndex(where: { $0.kind == suggested }), index > 0 else { return all }
        return [all[index]] + all[..<index] + all[(index + 1)...]
    }

    func station(_ id: String) -> MoodStation? { library.station(id) }

    func activate() {
        guard !loaded, loadTask == nil else { return }
        loadTask = Task { [weak self] in
            let stored = await Self.loadLibrary()
            let ids = stored.all.map(\.id)
            let previews = await Self.loadPreviews(ids)
            guard let self else { return }
            self.library = stored
            self.previews = previews
            self.loaded = true
            self.loadTask = nil
        }
    }

    func ensureLoaded() async {
        activate()
        await loadTask?.value
    }

    private nonisolated static func loadLibrary() async -> MoodStationLibrary {
        IntelligenceDocument.load(MoodStationLibrary.self, from: fileURL) ?? MoodStationLibrary()
    }

    private nonisolated static func loadPreviews(_ ids: [String]) async -> [String: [Song]] {
        var result: [String: [Song]] = [:]
        for id in ids {
            if let pool = await IntelligenceFeatureCache.shared.load([Song].self, key: poolKey(id))?.value, !pool.isEmpty {
                result[id] = Array(pool.prefix(4))
            }
        }
        return result
    }

    private func persist() {
        let snapshot = library
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            await Task.detached(priority: .utility) {
                _ = IntelligenceDocument.save(snapshot, to: Self.fileURL)
            }.value
        }
    }

    // MARK: - Creation

    func createStation(describing prompt: String) async -> MoodStation? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "Describe your station first, for example “Rainy day jazz”.")
            return nil
        }
        errorMessage = nil
        await ensureLoaded()

        var queries: [String] = []
        var name: String?
        var usedModel = false
        // Apple Intelligence is an optional refinement; the deterministic
        // parser always produces usable catalogue queries when it is absent.
        if DJModelPlanner.isModelAvailable {
            let memory = await MusicMemoryStore.shared.snapshot()
            if let plan = await DJModelPlanner.plan(instruction: trimmed, current: nil, memory: memory), !plan.queries.isEmpty {
                queries = plan.queries
                name = plan.title
                usedModel = true
            }
        }
        let station = MoodStation.custom(prompt: trimmed, queries: queries, name: name, usedModel: usedModel)
        library.update(station)
        persist()
        return station
    }

    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var station = library.station(id), station.isCustom else { return }
        station.name = trimmed
        library.update(station)
        persist()
    }

    func delete(_ id: String) {
        guard library.station(id)?.isCustom == true else { return }
        if activeStationID == id || startingStationID == id { endStation() }
        library.remove(id)
        previews[id] = nil
        persist()
        Task { await IntelligenceFeatureCache.shared.remove(key: Self.poolKey(id)) }
    }

    func resetFeedback(_ id: String) {
        guard var station = library.station(id) else { return }
        station.boostedArtists = []
        station.blockedArtists = []
        station.blockedIds = []
        library.update(station)
        persist()
    }

    func hasFeedback(_ id: String) -> Bool {
        guard let station = library.station(id) else { return false }
        return !(station.boostedArtists.isEmpty && station.blockedArtists.isEmpty && station.blockedIds.isEmpty)
    }

    // MARK: - Starting and stopping

    /// Starts a station. `startingStationID` is set synchronously so callers
    /// such as Siri can wait for the build to finish.
    func start(_ id: String) {
        guard startingStationID == nil else { return }
        startingStationID = id
        errorMessage = nil
        startGeneration = UUID()
        let generation = startGeneration
        startTask?.cancel()
        startTask = Task { [weak self] in
            _ = await self?.performStart(id: id, generation: generation)
        }
    }

    /// Asynchronous variant for the New Station sheet: returns only when the
    /// first batch is built and playback has really started (or failed).
    @discardableResult
    func startAndWait(id: String) async -> Bool {
        guard startingStationID == nil else { return false }
        startingStationID = id
        errorMessage = nil
        startGeneration = UUID()
        let generation = startGeneration
        return await performStart(id: id, generation: generation)
    }

    @discardableResult
    private func performStart(id: String, generation: UUID) async -> Bool {
        defer {
            if startGeneration == generation {
                startingStationID = nil
                startTask = nil
            }
        }
        await ensureLoaded()
        guard !Task.isCancelled, startGeneration == generation else { return false }
        guard let player, let musicLibrary, let station = library.station(id) else {
            errorMessage = String(localized: "This station no longer exists.")
            return false
        }
        cancelSessionWork()
        activeStationID = nil
        current = nil
        upcoming = []
        stationQueueIds = []

        let build = await Self.build(
            station: station,
            librarySongs: musicLibrary.allLibrarySongs,
            store: musicLibrary.intelligenceStore,
            signals: SessionSignals(),
            exclude: [],
            after: nil,
            round: 0
        )
        guard !Task.isCancelled, startGeneration == generation else { return false }
        guard !build.songs.isEmpty else {
            errorMessage = build.online
                ? String(localized: "No playable songs were found for \(station.name). Try again in a moment.")
                : String(localized: "You're offline and nothing in your library fits \(station.name) yet.")
            return false
        }

        signals = SessionSignals()
        round = 1
        stationQueueIds = Set(build.songs.map(\.videoId))
        previews[id] = Array((build.pool.isEmpty ? build.songs : build.pool).prefix(4))
        errorMessage = nil
        sessionGeneration = UUID()
        let activeGeneration = sessionGeneration
        activeStationID = id

        player.play(build.songs, source: .named(station.name, icon: "dial.medium"))

        guard let playing = player.current, stationQueueIds.contains(playing.videoId) else {
            activeStationID = nil
            stationQueueIds = []
            errorMessage = String(localized: "Playback could not start \(station.name). Check that audio output is available and try again.")
            return false
        }
        current = playing
        upcoming = Array(player.upNext)
        observeSession(generation: activeGeneration)
        syncQueue(generation: activeGeneration)
        return true
    }

    func endStation() {
        startGeneration = UUID()
        startTask?.cancel()
        startTask = nil
        startingStationID = nil
        cancelSessionWork()
        sessionGeneration = UUID()
        activeStationID = nil
        current = nil
        upcoming = []
        isExtending = false
        stationQueueIds = []
    }

    private func cancelSessionWork() {
        fillTask?.cancel()
        fillTask = nil
        retryTask?.cancel()
        retryTask = nil
        fillToken = UUID()
        isExtending = false
        eventTask?.cancel()
        eventTask = nil
        queueObserver = nil
    }

    // MARK: - Feedback

    func more(like song: Song) {
        signals.more(like: song)
        MusicMemoryManager.shared.setFeedback(1, for: song)
        guard let id = activeStationID, var station = library.station(id) else { return }
        let key = MusicMemorySnapshot.artistKey(for: song)
        station.blockedArtists.removeAll { $0 == key }
        if !key.isEmpty, !station.boostedArtists.contains(key) { station.boostedArtists.append(key) }
        library.update(station)
        persist()
    }

    func less(like song: Song) {
        signals.less(like: song)
        MusicMemoryManager.shared.setFeedback(-1, for: song)
        if let id = activeStationID, var station = library.station(id) {
            let key = MusicMemorySnapshot.artistKey(for: song)
            station.boostedArtists.removeAll { $0 == key }
            if !key.isEmpty, !station.blockedArtists.contains(key) { station.blockedArtists.append(key) }
            if !station.blockedIds.contains(song.videoId) { station.blockedIds.append(song.videoId) }
            library.update(station)
            persist()
        }
        pruneBlocked()
        if player?.current?.videoId == song.videoId {
            player?.next()
        }
    }

    // MARK: - Previews

    func loadPreviewIfNeeded(_ id: String) async {
        await ensureLoaded()
        guard previews[id]?.isEmpty ?? true, let station = library.station(id) else { return }
        if let cached = await IntelligenceFeatureCache.shared.load([Song].self, key: Self.poolKey(id))?.value, !cached.isEmpty {
            previews[id] = Array(cached.prefix(4))
            return
        }
        guard await IntelligenceInputs.isOnline() else { return }
        let pool = await Self.refreshPool(station)
        guard !pool.isEmpty else { return }
        previews[id] = Array(pool.prefix(4))
    }

    func refreshPools(limit: Int = 2) async {
        await ensureLoaded()
        guard await IntelligenceInputs.isOnline(), await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
        let hour = Calendar.current.component(.hour, from: Date())
        let suggested = MoodStationKind.suggested(forHour: hour).rawValue
        var ids = [suggested]
        if let active = activeStationID, active != suggested { ids.append(active) }
        for id in ids.prefix(limit) {
            guard !Task.isCancelled, let station = library.station(id) else { continue }
            let pool = await Self.refreshPool(station)
            if !pool.isEmpty { previews[id] = Array(pool.prefix(4)) }
        }
    }

    private nonisolated static func refreshPool(_ station: MoodStation) async -> [Song] {
        if let cached = await IntelligenceFeatureCache.shared.load([Song].self, key: poolKey(station.id), allowStale: false), !cached.value.isEmpty {
            return cached.value
        }
        return await BackgroundWorkCoordinator.shared.run(lane: .intelligence, priority: .backgroundRefresh) {
            let memory = await MusicMemoryStore.shared.snapshot()
            var queries = MoodStationEngine.queries(for: station, memory: memory, round: 0)
            var pool = await IntelligenceCatalog.candidates(queries: queries, radioSeeds: []).map(\.song)
            if pool.count < 8 && !Task.isCancelled {
                queries = MoodStationEngine.expandedQueries(for: station, memory: memory, round: 0)
                let extra = await IntelligenceCatalog.candidates(queries: queries, radioSeeds: []).map(\.song)
                var seen = Set(pool.map(\.videoId))
                pool += extra.filter { seen.insert($0.videoId).inserted }
            }
            if !pool.isEmpty { await IntelligenceFeatureCache.shared.store(pool, key: poolKey(station.id)) }
            return pool
        }
    }

    // MARK: - Live session

    private func observeSession(generation: UUID) {
        guard let player else { return }
        queueObserver = Publishers.Merge(player.$queue.map { _ in () }, player.$index.map { _ in () })
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] in
                Task { @MainActor in self?.syncQueue(generation: generation) }
            }
        eventTask?.cancel()
        let events = ListeningEventBus.shared.events()
        eventTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { break }
                guard let self, self.sessionGeneration == generation, self.activeStationID != nil else { break }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: ListeningEvent) {
        guard signals.record(event) else { return }
        if case let .session(session) = event, session.isSkip { pruneBlocked() }
    }

    private func pruneBlocked() {
        guard activeStationID != nil, let player else { return }
        let offsets = IndexSet(player.upNext.enumerated().compactMap { offset, song in
            stationQueueIds.contains(song.videoId) && !player.isManuallyQueued(song) && signals.isBlocked(song) ? offset : nil
        })
        if !offsets.isEmpty { player.remove(at: offsets) }
    }

    private func syncQueue(generation: UUID) {
        guard activeStationID != nil, sessionGeneration == generation, let player else { return }
        guard let playing = player.current else { return }
        guard let id = activeStationID, stationQueueIds.contains(playing.videoId) else {
            // The listener moved to something outside the station.
            endStation()
            return
        }
        let next = Array(player.upNext)
        if current != playing { current = playing }
        if upcoming != next { upcoming = next }
        guard next.count <= refillThreshold, fillTask == nil, let musicLibrary,
              let station = library.station(id) else { return }
        scheduleFill(station: station, id: id, generation: generation, library: musicLibrary)
    }

    private func scheduleFill(station: MoodStation, id: String, generation: UUID, library musicLibrary: Library) {
        guard fillTask == nil else { return }
        retryTask?.cancel()
        retryTask = nil
        let token = UUID()
        fillToken = token
        isExtending = true
        let exclude = Set(player?.queue.map(\.videoId) ?? [])
        let signals = signals
        let round = round
        let next = Array(player?.upNext ?? [])
        let after = next.last ?? current ?? player?.current
        fillTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.fillToken == token {
                    self.fillToken = UUID()
                    self.fillTask = nil
                    self.isExtending = false
                }
            }
            let build = await Self.build(
                station: station,
                librarySongs: musicLibrary.allLibrarySongs,
                store: musicLibrary.intelligenceStore,
                signals: signals,
                exclude: exclude,
                after: after,
                round: round
            )
            guard !Task.isCancelled, self.fillToken == token, self.sessionGeneration == generation,
                  self.activeStationID == id else { return }
            guard !build.songs.isEmpty, let player = self.player,
                  let playing = player.current, self.stationQueueIds.contains(playing.videoId) else {
                self.scheduleRetry(id: id, generation: generation)
                return
            }
            self.round += 1
            let known = Set(player.queue.map(\.videoId))
            let additions = build.songs.filter { !known.contains($0.videoId) && !self.signals.isBlocked($0) }
            guard !additions.isEmpty else {
                self.scheduleRetry(id: id, generation: generation)
                return
            }
            let localAdds = additions.filter(\.isLocalTrack)
            let streamAdds = additions.filter { !$0.isLocalTrack }
            var added = 0
            if !streamAdds.isEmpty { added += player.appendAutomatic(streamAdds) }
            for song in localAdds {
                player.addToQueue(song)
                added += 1
            }
            guard added > 0 else {
                self.scheduleRetry(id: id, generation: generation)
                return
            }
            self.stationQueueIds.formUnion(additions.map(\.videoId))
            if self.previews[id]?.isEmpty ?? true {
                self.previews[id] = Array((build.pool.isEmpty ? additions : build.pool).prefix(4))
            }
            self.upcoming = Array(player.upNext)
            self.fillToken = UUID()
            self.fillTask = nil
            self.isExtending = false
            // If the queue is still low, ask for one more batch right away.
            if self.player?.upNext.count ?? 0 <= self.refillThreshold {
                self.syncQueue(generation: generation)
            }
        }
    }

    private func scheduleRetry(id: String, generation: UUID) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, !Task.isCancelled, self.activeStationID == id, self.sessionGeneration == generation else { return }
            self.syncQueue(generation: generation)
        }
    }

    // MARK: - Building

    private nonisolated static func build(
        station: MoodStation,
        librarySongs: [Song],
        store: LibraryStore,
        signals: SessionSignals,
        exclude: Set<String>,
        after: Song?,
        round: Int
    ) async -> Build {
        let now = Date()
        let memory = await MusicMemoryStore.shared.snapshot()
        let online = await IntelligenceInputs.isOnline()
        let downloadedIds = Set(store.downloads.map(\.song.videoId))
        func offlinePlayable(_ song: Song) -> Bool {
            song.isLocalTrack || downloadedIds.contains(song.videoId)
        }
        let blockedIds = Set(station.blockedIds)
        let blockedArtists = Set(station.blockedArtists)
        func eligible(_ song: Song) -> Bool {
            guard !song.videoId.isEmpty, !exclude.contains(song.videoId), !blockedIds.contains(song.videoId),
                  !signals.isBlocked(song) else { return false }
            return !blockedArtists.contains(MusicMemorySnapshot.artistKey(for: song))
        }

        let analyses = await IntelligenceInputs.analyses(for: librarySongs.filter(offlinePlayable))
        guard !Task.isCancelled else { return Build(songs: [], pool: [], online: online) }

        // 1. Library fits. Built-in mood stations use the strict score gate;
        // custom stations and narrow prompts get a scored fallback so a new
        // station never starts empty when the library has playable songs.
        var familiar = MoodStationEngine.familiar(
            for: station, library: librarySongs, analyses: analyses, memory: memory, signals: signals, now: now
        )
        if familiar.count < MoodStationEngine.batchSize {
            let known = Set(familiar.map(\.videoId))
            var scored: [(song: Song, score: Double)] = librarySongs.compactMap { song in
                guard eligible(song), !known.contains(song.videoId) else { return nil }
                return (song, station.score(for: song, analysis: analyses[song.videoId], memory: memory, now: now))
            }
            IntelligenceText.sortByScore(&scored)
            familiar += scored.prefix(MoodStationEngine.batchSize * 2 - familiar.count).map(\.song)
        }
        let reachableFamiliar = online ? familiar : familiar.filter(offlinePlayable)

        // 2. Catalogue discovery. The first pass is the station's own query
        // roster; if it is thin, expand to broader mood/genre searches before
        // falling back to the playable library.
        var discovered: [CatalogCandidate] = []
        var pool: [Song] = []
        if online {
            let queries = MoodStationEngine.queries(for: station, memory: memory, round: round)
            let seeds = MoodStationEngine.radioSeeds(for: station, familiar: reachableFamiliar, signals: signals)
            discovered = await IntelligenceCatalog.candidates(queries: queries, radioSeeds: seeds)
            guard !Task.isCancelled else { return Build(songs: [], pool: [], online: online) }
            if discovered.count < 8 {
                let expanded = MoodStationEngine.expandedQueries(for: station, memory: memory, round: round)
                let extra = await IntelligenceCatalog.candidates(queries: expanded, radioSeeds: [])
                guard !Task.isCancelled else { return Build(songs: [], pool: [], online: online) }
                var seen = Set(discovered.map(\.song.videoId))
                discovered += extra.filter { seen.insert($0.song.videoId).inserted }
            }
            if station.kind == .discovery {
                let allowed = Set(
                    RecommendationEngine.filterNewRecommendations(discovered.map(\.song), excluding: store, now: now)
                        .map(\.videoId)
                )
                discovered = discovered.filter { allowed.contains($0.song.videoId) }
            }
            pool = discovered.map(\.song)
            if !pool.isEmpty { await IntelligenceFeatureCache.shared.store(pool, key: poolKey(station.id)) }
        } else if let cached = await IntelligenceFeatureCache.shared.load([Song].self, key: poolKey(station.id))?.value {
            let offlinePool = cached.filter { offlinePlayable($0) && eligible($0) }
            discovered = offlinePool.enumerated().map {
                CatalogCandidate(song: $1, source: .library, rank: $0, poolSize: offlinePool.count)
            }
        }

        // 3. Offline or empty catalogue result: play the library the listener
        // already owns (local imports and downloads), ranked for the station.
        if discovered.isEmpty {
            var scored: [(song: Song, score: Double)] = librarySongs.compactMap { song in
                guard eligible(song), offlinePlayable(song) else { return nil }
                return (song, station.score(for: song, analysis: analyses[song.videoId], memory: memory, now: now))
            }
            IntelligenceText.sortByScore(&scored)
            let fallback = scored.map(\.song)
            discovered = fallback.enumerated().map {
                CatalogCandidate(song: $1, source: .library, rank: $0, poolSize: max(1, fallback.count))
            }
            if pool.isEmpty { pool = fallback }
        }
        guard !Task.isCancelled else { return Build(songs: [], pool: [], online: online) }

        let songs = MoodStationEngine.batch(
            for: station, familiar: reachableFamiliar, discovered: discovered, exclude: exclude, memory: memory, signals: signals,
            analyses: analyses, after: after, now: now, seed: UInt64.random(in: 0...UInt64.max)
        )
        return Build(songs: songs, pool: pool.isEmpty ? songs : pool, online: online)
    }
}
