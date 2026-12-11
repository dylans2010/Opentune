import AVFAudio
import Combine
import Foundation
import MusicIntelligenceKit
import OpenTuneCore
import SwiftUI

/// Bridges the app to the on-device intelligence kit.
///
/// Everything here stays on the device: the kit has no network code, and this
/// type only forwards local playback facts into it. Behaviour data is never
/// written to logs, analytics or cloud sync.
@MainActor
final class MusicIntelligenceRuntime: ObservableObject {
    static let shared = MusicIntelligenceRuntime()

    @Published private(set) var status: MIStatus?
    @Published private(set) var learnedPreferences: [(key: String, value: Double, confidence: Double)] = []
    @Published private(set) var isReady = false
    @Published private(set) var lastError: String?
    @Published private(set) var privateSessionActive = false

    private let kit = MusicIntelligence.shared
    private var started = false
    private var eventTask: Task<Void, Never>?
    private var maintenanceTask: Task<Void, Never>?
    private var boostTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private weak var library: Library?
    private var catalogItems: [String: MIMusicItem] = [:]
    private var originHint: (songID: String, origin: String)?

    private static let policyKey = "intelligence.privacy.policy"

    private init() {}

    // MARK: Lifecycle

    func start(library: Library, player: Player) {
        guard !started else { return }
        started = true
        self.library = library
        let policy = loadPolicy()
        Task { [weak self] in
            guard let self else { return }
            await kit.start(policy: policy)
            await kit.setPerformanceBudget(Self.budget())
            await MainActor.run {
                self.isReady = true
                self.privateSessionActive = policy.isPrivateSession
                self.registerLibrarySongs()
                self.refreshStatus()
                self.refreshSearchBoosts()
            }
        }
        observeListeningBus()
        observeLibrary(library)
        observePerformance()
        scheduleMaintenance()
    }

    private func observeListeningBus() {
        eventTask = Task { [weak self] in
            for await event in ListeningEventBus.shared.events() {
                guard let self else { return }
                switch event {
                case let .session(session):
                    await self.ingest(session)
                case let .likeChanged(song, liked, at):
                    let item = Self.item(for: song)
                    await self.kit.record(MIEvent(
                        kind: liked ? .liked : .unliked, at: at, itemID: item.id,
                        artistKey: item.artistKey, albumID: item.albumID, genreKey: item.genreKey,
                        releaseYear: item.releaseYear, surface: "player", strength: 1,
                        context: Self.context()
                    ))
                case .historyCleared:
                    break
                }
            }
        }
    }

    private func observeLibrary(_ library: Library) {
        library.$allLibrarySongs
            .removeDuplicates()
            .debounce(for: .seconds(3), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.registerLibrarySongs()
                self?.scheduleBoostRefresh()
            }
            .store(in: &cancellables)
    }

    private func observePerformance() {
        AppPerformanceSystem.shared.coordinator.observe { [weak self] policy, _ in
            guard let self else { return }
            Task { await self.kit.setPerformanceBudget(Self.budget(policy)) }
        }
    }

    private static func budget(_ policy: PerformancePolicy? = nil) -> Double {
        let policy = policy ?? AppPerformanceSystem.shared.coordinator.currentPolicy
        guard policy.allowsDiscretionaryIntelligence else { return 0.35 }
        let concurrency = Double(max(1, policy.intelligenceConcurrency)) / 4
        return min(1, max(0.35, 0.5 + concurrency * 0.5))
    }

    private func scheduleMaintenance() {
        maintenanceTask?.cancel()
        maintenanceTask = Task { [weak self] in
            // Retention and compaction run well after launch, never during it.
            try? await Task.sleep(for: .seconds(90))
            guard !Task.isCancelled, let self else { return }
            await self.kit.maintenance()
            await self.kit.flush()
            self.refreshStatus()
        }
    }

    /// Retention + compaction on demand — the background task manager calls this
    /// during the consolidated maintenance pass.
    func maintainNow() async {
        guard started else { return }
        await kit.maintenance()
        await kit.flush()
        refreshStatus()
    }

    func stop() {
        eventTask?.cancel()
        maintenanceTask?.cancel()
        boostTask?.cancel()
        eventTask = nil
        Task { await kit.flush() }
    }

    // MARK: Catalogue

    private func registerLibrarySongs() {
        guard let library else { return }
        let songs = library.allLibrarySongs
        guard !songs.isEmpty else { return }
        var items: [MIMusicItem] = []
        items.reserveCapacity(songs.count)
        for song in songs {
            let item = Self.item(for: song)
            catalogItems[item.id] = item
            items.append(item)
        }
        Task { await kit.register(items) }
    }

    static func item(for song: Song) -> MIMusicItem {
        // Real analysed features only; nil stays nil rather than being guessed.
        let analysis = AudioAnalysisCoordinator.shared.analyses[song.videoId]
        return MIMusicItem(
            id: song.videoId,
            title: song.title,
            artistID: song.artistId,
            artist: song.artist,
            albumID: song.albumId,
            genre: song.genre,
            releaseYear: song.releaseYear,
            durationSeconds: song.durationMs > 0 ? Double(song.durationMs) / 1_000 : nil,
            isExplicit: song.isExplicit,
            isLocal: song.isLocalTrack,
            tempoBPM: analysis?.tempoBPM,
            energy: analysis?.energy,
            loudnessDB: analysis?.integratedLoudnessLUFS
        )
    }

    static func context() -> MIContext {
        let components = Calendar.current.dateComponents([.hour, .weekday], from: Date())
        return MIContext(
            hour: components.hour ?? 12,
            weekday: components.weekday ?? 1,
            output: Self.output(),
            isOffline: false,
            isPrivateSession: false
        )
    }

    private static func output() -> MIContext.Output {
        let port = AVAudioSession.sharedInstance().currentRoute.outputs.first
        switch port?.portType {
        case .some(.bluetoothA2DP), .some(.bluetoothLE), .some(.bluetoothHFP): return .bluetooth
        case .some(.carAudio): return .carPlay
        case .some(.airPlay): return .airPlay
        case .some(.headphones), .some(.headsetMic), .some(.usbAudio): return .headphones
        case .some(.builtInSpeaker): return .speakers
        default: return .unknown
        }
    }

    // MARK: Playback intake

    /// Called by `Player.play(_:from:source:)` so a song picked in Search keeps
    /// the session anchored to that song instead of unrelated favourites.
    func notePlaybackStarted(song: Song, source: PlaybackSource?) {
        let item = Self.item(for: song)
        catalogItems[item.id] = item
        let origin = Self.origin(for: source)
        originHint = (item.id, origin)
        Task { [kit] in
            await kit.setSessionAnchor(item, origin: origin)
        }
    }

    private static func origin(for source: PlaybackSource?) -> String {
        guard let source else { return "queue" }
        switch source {
        case .dj: return "dj"
        case .library: return "library"
        case .route: return "route"
        case let .label(title, _):
            return title.localizedCaseInsensitiveContains("search") ? "search" : "named"
        }
    }

    private func ingest(_ session: ListeningSession) async {
        let item = Self.item(for: session.song)
        catalogItems[item.id] = item
        let origin: String
        if let hint = originHint, hint.songID == item.id {
            origin = hint.origin
        } else {
            origin = session.wasShuffled ? "shuffle" : "queue"
        }
        let context = Self.context()
        var events: [MIEvent] = [
            MIEvent(
                kind: .playbackStarted, at: session.startedAt, sessionID: session.id,
                itemID: item.id, artistKey: item.artistKey, albumID: item.albumID,
                genreKey: item.genreKey, releaseYear: item.releaseYear,
                surface: "player", origin: origin,
                durationMs: session.trackDurationMs, strength: 0.5, context: context
            )
        ]
        if let hint = originHint, hint.songID == item.id { originHint = nil }

        let endKind: MIEventKind
        if session.isCompleted {
            endKind = .playbackCompleted
        } else {
            switch session.endReason {
            case .skippedNext, .skippedPrevious, .replaced:
                endKind = session.listenedFraction < 0.5 ? .playbackSkippedEarly : .playbackSkippedLate
            case .finished:
                endKind = .playbackCompleted
            case .stopped:
                endKind = .playbackStopped
            }
        }
        events.append(MIEvent(
            kind: endKind, at: session.endedAt, sessionID: session.id,
            itemID: item.id, artistKey: item.artistKey, albumID: item.albumID,
            genreKey: item.genreKey, releaseYear: item.releaseYear,
            surface: "player", origin: origin,
            durationMs: session.listenedMs, strength: session.listenedFraction,
            context: context.withOffline(session.isOffline)
        ))
        if let forwards = session.seekForwardCount, forwards > 0 {
            events.append(MIEvent(kind: .seekForward, at: session.endedAt, sessionID: session.id,
                                  itemID: item.id, artistKey: item.artistKey, context: context))
        }
        if let backwards = session.seekBackCount, backwards > 0 {
            events.append(MIEvent(kind: .sectionRepeated, at: session.endedAt, sessionID: session.id,
                                  itemID: item.id, artistKey: item.artistKey, strength: 0.8, context: context))
        }
        if session.isRepeatReplay == true {
            events.append(MIEvent(kind: .replayImmediate, at: session.endedAt, sessionID: session.id,
                                  itemID: item.id, artistKey: item.artistKey, strength: 0.9, context: context))
        }
        await kit.record(events)
        scheduleBoostRefresh()
    }

    // MARK: Extra activity

    /// Search text is redacted before it reaches the kit. A query that looks like
    /// personal data is dropped, not stored.
    func noteSearchSubmitted(_ query: String) {
        guard let sanitized = MIRedaction.sanitizeQuery(query) else { return }
        Task { [kit] in
            await kit.record(MIEvent.search(.searchSubmitted, query: sanitized, context: Self.context()))
        }
    }

    func noteSearchResultSelected(_ song: Song) {
        let item = Self.item(for: song)
        Task { [kit] in
            await kit.record(.interaction(
                .searchResultSelected, item: item, surface: "search",
                strength: 0.8, context: Self.context()
            ))
        }
    }

    func noteQueued(_ song: Song, next: Bool) {
        let item = Self.item(for: song)
        Task { [kit] in
            await kit.record(.interaction(
                .queued, item: item, surface: next ? "playNext" : "queue",
                strength: 0.6, context: Self.context()
            ))
        }
    }

    func noteDownloaded(_ song: Song) {
        let item = Self.item(for: song)
        Task { [kit] in
            await kit.record(.interaction(
                .downloaded, item: item, surface: "library",
                strength: 0.9, context: Self.context()
            ))
        }
    }

    func notePlaylistCreated(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        let items = songs.prefix(20).map { Self.item(for: $0) }
        Task { [kit] in
            await kit.record(items.map {
                .interaction(.playlistCreated, item: $0, surface: "library", strength: 0.7, context: Self.context())
            })
        }
    }

    func noteLyricsOpened(_ song: Song) {
        let item = Self.item(for: song)
        Task { [kit] in
            await kit.record(.interaction(
                .lyricsOpened, item: item, surface: "lyrics",
                strength: 0.5, context: Self.context()
            ))
        }
    }

    func noteArtistOpened(_ artist: String) {
        let key = MIKey.artist(artist)
        guard !key.isEmpty else { return }
        Task { [kit] in
            await kit.record(MIEvent(
                kind: .artistOpened, artistKey: key, surface: "artist",
                strength: 0.5, context: Self.context()
            ))
        }
    }

    func noteDJ(mode: String, started: Bool) {
        Task { [kit] in
            await kit.record(MIEvent(
                kind: started ? .djSessionStarted : .djSessionEnded,
                surface: "dj", origin: mode, strength: 0.5, context: Self.context()
            ))
        }
    }

    // MARK: Exposure

    /// A recommendation card became visible. This feeds the exposure ledger only,
    /// so an item shown many times and never picked can sink in the ranking.
    func noteRecommendationShown(_ song: Song) {
        let item = Self.item(for: song)
        Task { [kit] in
            await kit.noteShown([item])
        }
    }

    /// A recommendation card was tapped. This is a real positive signal.
    func noteRecommendationSelected(_ song: Song) {
        let item = Self.item(for: song)
        Task { [kit] in
            await kit.markSelected(item, surface: "home")
        }
    }

    // MARK: Ranking

    /// Ranks the listener's library with the shared pipeline. Returns real
    /// `Song` values only; no synthetic entries.
    func rankSongs(
        candidates: [Song],
        objective: MIRequest.Objective,
        limit: Int,
        seed: Song? = nil,
        novelty: Double = 0.4
    ) async -> [(song: Song, score: Double, reasons: [String], confidence: Double)] {
        guard !candidates.isEmpty else { return [] }
        var byID: [String: Song] = [:]
        var items: [MIMusicItem] = []
        for song in candidates where byID[song.videoId] == nil {
            byID[song.videoId] = song
            items.append(Self.item(for: song))
        }
        let libraryIDs = Set(candidates.map(\.videoId))
        let request = MIRequest(
            objective: objective, limit: limit, context: Self.context(),
            seed: seed.map { Self.item(for: $0) }, exclude: [], libraryOnly: true,
            novelty: novelty, artistDiversity: 2, allowLocalFiles: true
        )
        let ranked = await kit.rank(request, pool: items, libraryIDs: libraryIDs)
        return ranked.compactMap { entry in
            guard let song = byID[entry.item.id] else { return nil }
            return (song, entry.score, entry.reasons, entry.confidence)
        }
    }

    /// Re-ranks candidates that are not in the library, such as the Home shelves.
    /// The same taste, profile and bandit signals that order a mix also order the
    /// shelves, and nothing is dropped: items the model left out go to the end.
    func rerank(
        _ songs: [Song], objective: MIRequest.Objective, limit: Int, seed: Song? = nil
    ) async -> [Song] {
        guard songs.count > 1 else { return songs }
        var byID: [String: Song] = [:]
        var items: [MIMusicItem] = []
        for song in songs where byID[song.videoId] == nil {
            byID[song.videoId] = song
            items.append(Self.item(for: song))
        }
        let request = MIRequest(
            objective: objective, limit: limit, context: Self.context(),
            seed: seed.map { Self.item(for: $0) }, libraryOnly: false,
            novelty: 0.4, artistDiversity: 2
        )
        let ranked = await kit.rank(request, pool: items)
        var ordered = ranked.compactMap { byID[$0.item.id] }
        var seen = Set(ordered.map(\.videoId))
        for song in songs where seen.insert(song.videoId).inserted { ordered.append(song) }
        return Array(ordered.prefix(limit))
    }

    func rankDJ(
        mode: MIDJMode,
        instruction: String?,
        candidates: [Song],
        limit: Int
    ) async -> [(song: Song, reasons: [String], confidence: Double)] {
        var byID: [String: Song] = [:]
        var items: [MIMusicItem] = []
        for song in candidates {
            guard byID[song.videoId] == nil else { continue }
            byID[song.videoId] = song
            items.append(Self.item(for: song))
        }
        let segment = await kit.rankDJ(
            mode: mode, instruction: instruction, pool: items,
            libraryIDs: Set(byID.keys), limit: limit, context: Self.context()
        )
        return segment.picks.compactMap { pick in
            guard let song = byID[pick.item.id] else { return nil }
            return (song, pick.reasons, pick.confidence)
        }
    }

    func resolveQuery(_ text: String, limit: Int = 30) async -> MIResolvedQuery? {
        await kit.resolve(text, limit: limit)
    }

    func nextPredictions(limit: Int = 5) async -> [String] {
        await kit.nextPredictions(limit: limit)
    }

    func song(withID id: String) -> Song? {
        guard let library else { return nil }
        return library.allLibrarySongs.first { $0.videoId == id }
    }

    // MARK: Search personalisation

    private func scheduleBoostRefresh() {
        boostTask?.cancel()
        boostTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.refreshSearchBoosts()
        }
    }

    func refreshSearchBoosts() {
        guard let library else { return }
        let ids = library.allLibrarySongs.map(\.videoId)
        guard !ids.isEmpty else { return }
        Task { [kit] in
            let boosts = await kit.searchBoosts(for: ids)
            SearchExternalAffinity.shared.replace(boosts)
        }
    }

    // MARK: Privacy

    func loadPolicy() -> IntelligencePrivacyPolicy {
        guard let data = UserDefaults.standard.data(forKey: Self.policyKey),
              let policy = try? JSONDecoder().decode(IntelligencePrivacyPolicy.self, from: data)
        else { return .default }
        return policy
    }

    func updatePolicy(_ policy: IntelligencePrivacyPolicy) {
        if let data = try? JSONEncoder().encode(policy) {
            UserDefaults.standard.set(data, forKey: Self.policyKey)
        }
        privateSessionActive = policy.isPrivateSession
        Task { [kit] in
            await kit.updatePolicy(policy)
            if policy.isPrivateSession {
                await kit.beginPrivateSession()
            } else {
                await kit.endPrivateSession()
            }
        }
    }

    func clear(_ scope: MIScope) {
        Task { [kit] in
            await kit.clear(scope)
            if scope == .all || scope == .search {
                SearchExternalAffinity.shared.clear()
            }
        }
        refreshStatus()
    }

    func forget(_ key: String) {
        Task { [kit] in
            await kit.forget(key)
        }
        learnedPreferences.removeAll { $0.key == key }
    }

    func refreshStatus() {
        Task { [weak self] in
            guard let self else { return }
            let status = await self.kit.status()
            let preferences = await self.kit.preferenceSummary(limit: 40)
            await MainActor.run {
                self.status = status
                self.learnedPreferences = preferences
            }
        }
    }

    func diagnostics() async -> [String: String] {
        await kit.diagnosticsSnapshot()
    }

    func storedQueries(limit: Int = 20) async -> [String] {
        await kit.recentSearchQueries(limit: limit)
    }
}

private extension MIContext {
    func withOffline(_ value: Bool) -> MIContext {
        var copy = self
        copy.isOffline = value
        return copy
    }
}
