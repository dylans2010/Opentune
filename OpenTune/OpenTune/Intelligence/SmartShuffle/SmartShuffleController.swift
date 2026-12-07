import Combine
import Foundation
import OpenTuneCore

/// App-side integration for Smart Shuffle. It gathers the real inputs the app
/// owns (library, Music Memory, downloads, audio analyses, RecommendationKit
/// scores), asks `SmartShuffleManager` to rank them, and feeds real playback
/// events back. No taste logic lives here.
@MainActor
final class SmartShuffleController: ObservableObject {
    static let shared = SmartShuffleController()

    static let includeKey = "player.shuffleIncludeRecommendations"
    static let preferencesKey = "smartShuffle.preferences"
    static let stateKey = "smartShuffle.state"
    static let maxRecommendations = 8
    static let recommendationExposureWindow: TimeInterval = 10 * 86_400

    @Published private(set) var preferences: SmartShufflePreferences = .default
    @Published private(set) var recommendationIds: Set<String> = []
    @Published private(set) var isPreparingDiscovery = false

    private let manager = SmartShuffleManager.shared
    private weak var player: Player?
    private weak var library: Library?
    private var cancellables: Set<AnyCancellable> = []
    private var discoveryTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var discovery: [String: (song: Song, score: Double, confidence: Double)] = [:]
    private var discoverySignature = ""
    private var lastObservedSongId: String?
    private var isOnline = true
    private var networkTask: Task<Void, Never>?

    private init() {}

    // MARK: Lifecycle

    func attach(player: Player, library: Library) {
        self.player = player
        self.library = library
        manager.configureStorage(Self.storageURL)
        loadPreferences()

        player.intelligentShuffleOrder = { [weak self] upcoming, current in
            self?.order(upcoming: upcoming, current: current) ?? upcoming
        }

        cancellables.removeAll()
        // A new list or a new track changes the context; the session follows
        // the real player rather than a timer.
        player.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in
                Task { @MainActor in self?.playerStateChanged() }
            }
            .store(in: &cancellables)

        NotificationCenter.default
            .addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reloadSynchronizedPreferences() }
            }

        networkTask?.cancel()
        networkTask = Task { [weak self] in
            let stream = await NetworkMonitor.shared.updates()
            for await status in stream {
                guard let self, !Task.isCancelled else { return }
                let online = status.isConnected
                if self.isOnline != online {
                    self.isOnline = online
                    if online { self.refreshDiscovery() }
                }
            }
        }

        restorePortableState()
        startFeedbackLoop()
        refreshDiscovery()
    }

    var includeRecommendations: Bool {
        get { preferences.allowExternalDiscovery }
        set {
            var copy = preferences
            copy.allowExternalDiscovery = newValue
            updatePreferences(copy)
            if !newValue { removeRecommendations() }
        }
    }

    private static var storageURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenTune", isDirectory: true)
        return base.appendingPathComponent("SmartShuffle/state.json")
    }

    // MARK: Preferences

    func updatePreferences(_ update: SmartShufflePreferences) {
        guard update != preferences else { return }
        preferences = update
        manager.updatePreferences(update)
        persistPreferences()
        UserDefaults.standard.set(update.allowExternalDiscovery, forKey: Self.includeKey)
        if !update.allowExternalDiscovery {
            removeRecommendations()
        } else {
            refreshDiscovery()
        }
        flushPortableState()
        if let player, player.shuffled, player.shuffleMode == .intelligent {
            player.reshuffleUpcoming()
        }
    }

    func resetPreferences() {
        updatePreferences(.default)
    }

    private func persistPreferences() {
        guard let data = try? JSONEncoder().encode(preferences),
              let text = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(text, forKey: Self.preferencesKey)
    }

    private func loadPreferences() {
        if let text = UserDefaults.standard.string(forKey: Self.preferencesKey),
           let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(SmartShufflePreferences.self, from: data) {
            preferences = decoded
            manager.updatePreferences(decoded)
        } else {
            preferences = manager.preferences
        }
        rememberIncludeFlag()
    }

    /// The cloud settings system writes UserDefaults; re-read when it does so a
    /// preference changed on another device reaches this device's manager.
    private func reloadSynchronizedPreferences() {
        // Learned state and preferences are separate keys; restore the state
        // first so a device that only learned new signals still picks it up.
        restorePortableState()
        guard let text = UserDefaults.standard.string(forKey: Self.preferencesKey),
              let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SmartShufflePreferences.self, from: data),
              decoded != preferences else { return }
        preferences = decoded
        manager.updatePreferences(decoded)
        rememberIncludeFlag()
        if let player, player.shuffled, player.shuffleMode == .intelligent {
            player.reshuffleUpcoming()
        }
    }

    /// Writes the portable Smart Shuffle document into the synchronized
    /// settings key, so learning from this device reaches the account's other
    /// devices through the existing cloud-settings pipeline.
    func flushPortableState() {
        guard let data = try? JSONEncoder().encode(manager.portableState()),
              let text = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(text, forKey: Self.stateKey)
    }

    private func restorePortableState() {
        guard let text = UserDefaults.standard.string(forKey: Self.stateKey),
              let data = text.data(using: .utf8),
              let state = try? JSONDecoder().decode(SmartShufflePortableState.self, from: data) else { return }
        manager.restore(state)
        preferences = manager.preferences
    }

    private func rememberIncludeFlag() {
        UserDefaults.standard.set(preferences.allowExternalDiscovery, forKey: Self.includeKey)
    }

    // MARK: Ranking

    private func order(upcoming: [Song], current: Song?) -> [Song] {
        guard FeatureFlags.isEnabled(FeatureFlags.smartShuffle), let library else { return upcoming }
        let now = Date()
        manager.endSessionIfIdle(now: now)
        let context = makeContext(current: current)
        let pool = candidateSongs(upcoming: upcoming, context: context)
        guard !pool.isEmpty else { return upcoming }

        let memory = MusicMemoryManager.shared.snapshot
        var externalScores: [String: (score: Double, confidence: Double)] = [:]
        var externalIds: Set<String> = []
        for (id, entry) in discovery where preferences.allowExternalDiscovery && !context.isOffline {
            externalScores[id] = (entry.score, entry.confidence)
            externalIds.insert(id)
        }
        let candidates = SmartShuffleCandidateFactory.candidates(
            songs: pool,
            context: context,
            memory: memory,
            now: now,
            downloadedIds: library.downloadedIds,
            addedDates: library.addedDates,
            analyses: analyses(for: pool),
            externalScores: externalScores,
            externalIds: externalIds,
            libraryPlayCounts: library.playCounts,
            libraryLikedIds: library.likedIds
        )
        let result = manager.rank(
            candidates: candidates,
            current: current,
            context: context,
            memory: memory,
            now: now
        )
        guard !result.songs.isEmpty else { return upcoming }
        recommendationIds = Set(result.ranked.filter { $0.candidate.origin == .recommendation }.map(\.candidate.song.videoId))
        // A song filtered for a real restriction (explicit, offline, playlist
        // only) is intentionally left out of this shuffle.
        return result.songs
    }

    private func candidateSongs(upcoming: [Song], context: SmartShuffleContext) -> [Song] {
        var seen = Set(upcoming.map(\.videoId))
        var songs = upcoming
        if preferences.allowExternalDiscovery, !context.isOffline,
           !(preferences.playlistOnly && (context.source == .playlist || context.source == .album || context.source == .artist)) {
            for entry in discovery.values where seen.insert(entry.song.videoId).inserted {
                songs.append(entry.song)
            }
        }
        return songs
    }

    private func analyses(for songs: [Song]) -> [String: TrackAudioAnalysis] {
        var result: [String: TrackAudioAnalysis] = [:]
        let coordinator = AudioAnalysisCoordinator.shared
        for song in songs {
            if let analysis = coordinator.analysis(for: song.videoId) {
                result[song.videoId] = analysis
            }
        }
        return result
    }

    private func makeContext(current: Song?) -> SmartShuffleContext {
        guard let player else {
            return SmartShuffleContext()
        }
        let queueSongs = player.queue
        let source: SmartShufflePlaybackSource
        switch player.playbackSource {
        case .dj:
            source = .mix
        case let .route(title, _, _), let .label(title, _):
            source = Self.source(fromTitle: title)
        case let .library(title, _, destination):
            source = Self.source(fromTitle: title, destination: destination)
        case nil:
            source = .library
        }
        let artists = Set(queueSongs.prefix(40).map { MusicMemorySnapshot.artistKey(for: $0) })
        let genres = Set(queueSongs.prefix(40).compactMap { $0.genre.map(MusicMemorySnapshot.key) })
        return SmartShuffleContext(
            source: source,
            playlistName: player.playbackSource?.title,
            hour: Calendar.current.component(.hour, from: Date()),
            weekday: Calendar.current.component(.weekday, from: Date()) - 1,
            isOffline: !isOnline,
            contextArtistKeys: artists,
            contextGenreKeys: genres,
            contextVideoIds: Set(queueSongs.map(\.videoId)),
            downloadedIds: library?.downloadedIds ?? []
        )
    }

    private static func source(fromTitle title: String, destination: LibraryDestination? = nil) -> SmartShufflePlaybackSource {
        switch destination {
        case .likedSongs: return .favorites
        case .imported: return .downloads
        case .collections: return .library
        default: break
        }
        let lower = title.lowercased()
        if lower.contains("playlist") { return .playlist }
        if lower.contains("album") { return .album }
        if lower.contains("artist") { return .artist }
        if lower.contains("station") { return .station }
        if lower.contains("radio") { return .radio }
        if lower.contains("mix") { return .mix }
        return .other
    }

    // MARK: Discovery

    private func playerStateChanged() {
        guard let player else { return }
        let id = player.current?.videoId
        if id != lastObservedSongId {
            lastObservedSongId = id
            if let song = player.current,
               player.shuffled, player.shuffleMode == .intelligent {
                let energy = AudioAnalysisCoordinator.shared.analysis(for: song.videoId)?.energy
                manager.recordPlayback(song: song, energy: energy)
            }
        }
    }

    private func refreshDiscovery() {
        guard FeatureFlags.isEnabled(FeatureFlags.smartShuffle),
              preferences.allowExternalDiscovery,
              let player,
              isOnline,
              !preferences.offlineOnly else { return }
        let seed = player.current
        let excluding = Set(player.queue.map(\.videoId))
        guard discoverySignature != "\(seed?.videoId ?? "none")|\(excluding.count)" else { return }
        discoverySignature = "\(seed?.videoId ?? "none")|\(excluding.count)"
        discoveryTask?.cancel()
        isPreparingDiscovery = true
        discoveryTask = Task { [weak self] in
            let results = await UserMusicRecommendationManager.shared.automaticQueueRecommendations(
                seed: seed,
                excluding: excluding,
                limit: Self.maxRecommendations
            )
            guard let self, !Task.isCancelled else { return }
            self.isPreparingDiscovery = false
            var fresh: [String: (song: Song, score: Double, confidence: Double)] = [:]
            for result in results {
                guard result.song.videoId != seed?.videoId else { continue }
                if self.manager.wasRecentlyExposed(
                    result.song.videoId,
                    within: Self.recommendationExposureWindow
                ) { continue }
                fresh[result.song.videoId] = (
                    result.song,
                    min(1, max(0, result.result.score)),
                    result.result.confidence
                )
            }
            self.discovery = fresh
            if !fresh.isEmpty {
                self.insertRecommendations()
            }
        }
    }

    /// Recommendations only ever join the playback queue; playlists are not
    /// edited. Manual queue entries keep their order.
    private func insertRecommendations() {
        guard let player, player.shuffled, player.shuffleMode == .intelligent,
              preferences.allowExternalDiscovery,
              !player.upNext.contains(where: player.isManuallyQueued) else { return }
        let upcoming = Array(player.upNext)
        guard upcoming.count >= 2 else { return }
        let picks = discovery.values
            .map(\.song)
            .filter { song in !player.queue.contains { $0.videoId == song.videoId } }
        guard !picks.isEmpty else { return }
        let merged = SmartShuffleQueueBuilder.interleave(
            recommendations: Array(picks.prefix(3)),
            into: upcoming
        )
        guard merged.map(\.videoId) != upcoming.map(\.videoId) else { return }
        recommendationIds.formUnion(picks.prefix(3).map(\.videoId))
        player.replaceUpcomingWithRadio(merged)
    }

    private func removeRecommendations() {
        discoveryTask?.cancel()
        discoveryTask = nil
        isPreparingDiscovery = false
        discovery.removeAll()
        discoverySignature = ""
        guard let player, !recommendationIds.isEmpty else {
            recommendationIds = []
            return
        }
        let offsets = IndexSet(player.upNext.enumerated().compactMap {
            recommendationIds.contains($1.videoId) ? $0 : nil
        })
        recommendationIds = []
        if !offsets.isEmpty { player.remove(at: offsets) }
    }

    // MARK: Feedback

    private func startFeedbackLoop() {
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            for await event in ListeningEventBus.shared.events() {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case let .session(session):
                    self.handle(session)
                case let .likeChanged(song, liked, at):
                    let kind: SmartShuffleFeedbackKind = liked ? .favorited : .unfavorited
                    self.manager.record(SmartShuffleFeedbackEvent(kind: kind, song: song, at: at))
                    Task {
                        await UserMusicRecommendationManager.shared.recordPreference(
                            for: song,
                            event: liked ? .favorited : .unfavorited
                        )
                    }
                case .historyCleared:
                    self.removeRecommendations()
                }
            }
        }
    }

    private func handle(_ session: ListeningSession) {
        let song = session.song
        let at = session.endedAt
        let kind: SmartShuffleFeedbackKind
        switch session.endReason {
        case .finished:
            kind = .completed
        case .skippedNext, .skippedPrevious:
            kind = session.countsAsPlay ? .completed : (session.listenedFraction < 0.25 ? .earlySkipped : .skipped)
        case .replaced:
            kind = .skipped
        case .stopped:
            kind = session.countsAsPlay ? .completed : .skipped
        }
        manager.record(SmartShuffleFeedbackEvent(kind: kind, song: song, at: at))
        flushPortableState()
        // Keep RecommendationKit's own feedback loop authoritative for taste
        // when this song was one of its suggestions.
        if recommendationIds.contains(song.videoId) {
            Task {
                await UserMusicRecommendationManager.shared.recordOutcome(
                    for: song,
                    outcome: kind == .completed ? .completed : .skipped
                )
            }
        }
        if kind != .completed { refreshDiscovery() }
    }

    // MARK: Diagnostics

    var diagnosticsSummary: String {
        manager.diagnosticsSnapshot().summary()
    }
}
