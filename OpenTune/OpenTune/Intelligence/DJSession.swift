import Combine
import Foundation
import OpenTuneCore

@MainActor
final class DJSession: ObservableObject {
    static let shared = DJSession()
    static let explanationsKey = "dj.showExplanations"
    static let preferencesKey = "dj.preferences"
    static let feedbackKey = "dj.feedback"
    nonisolated static let stateKey = "dj-session"

    @Published private(set) var isActive = false
    @Published private(set) var isGenerating = false
    @Published private(set) var direction = DJEngine.direction(for: DJIntent(), current: nil, memory: .empty)
    @Published private(set) var mode: DJListeningMode = .forYou
    @Published private(set) var preferences = DJSession.loadPreferences()
    @Published private(set) var feedback = DJSession.loadFeedback()
    @Published private(set) var startedAt: Date?
    @Published private(set) var current: Song?
    @Published private(set) var upcoming: [Song] = []
    @Published private(set) var message: String?
    @Published private(set) var restorableDirection: DJDirection?
    @Published private(set) var restorablePicks: [DJPick] = []

    var hasRestorableSession: Bool { !isActive && !restorablePicks.isEmpty }
    @Published var showsExplanations: Bool = UserDefaults.standard.object(forKey: DJSession.explanationsKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsExplanations, forKey: Self.explanationsKey) }
    }

    private static let segmentBacklogTarget = 10
    private static let segmentRefillThreshold = 4
    private static let initialPoolSize = 90
    private static let refillPoolSize = 45

    let axState = AXSessionStateMachine()
    private let narrationContext = AXNarrationContextEngine()
    private let narration = AXNarrationEngine()
    private var transitionEngine = AXSessionTransitionEngine()
    private let queuePreparation = AXQueuePreparationEngine.shared

    private weak var player: Player?
    private weak var library: Library?
    private var picks: [String: DJPick] = [:]
    private var sessionIds: Set<String> = []
    private var played: [Song] = []
    private var pendingSegments: [DJPlannedSegment] = []
    private var activeSegmentIds: Set<String> = []
    private var signals = SessionSignals()
    private var variation = 0
    private var generation = 0
    private var voiceObserver: AnyCancellable?
    private var task: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var deferredStartTask: Task<Void, Never>?
    private var queueObserver: AnyCancellable?
    private var radioObserver: AnyCancellable?
    private var restored = false
    private var preDJSnapshot: Player.PlaybackSnapshot?
    private var offlineOnly = false

    private enum Request: Sendable {
        case instruction(String)
        case direction(DJDirection)
    }

    private enum Mode {
        case replaceUpcoming
        case extend
    }

    private struct Outcome: Sendable {
        var direction: DJDirection
        var picks: [DJPick]
        var online: Bool
    }

    private init() {}

    func attach(library: Library, player: Player) {
        self.library = library
        self.player = player
        radioObserver = RadioPlaybackManager.shared.$station
            .compactMap { $0 }
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isActive else { return }
                    self.stop(restorePreviousPlayback: false)
                    self.message = "Internet Radio is live. DJ stopped so it cannot replace the station."
                }
            }
        DJVoicePlaybackCoordinator.shared.attach(player: player)
        voiceObserver = DJVoicePlaybackCoordinator.shared.$voiceState
            .sink { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.axState.setVoice(AXVoiceSubstate(state))
                }
            }
    }

    var canSave: Bool { isActive && (current != nil || !upcoming.isEmpty) }

    func reason(for song: Song) -> DJReason? { picks[song.videoId]?.reason }

    func isNew(_ song: Song) -> Bool { picks[song.videoId]?.isNew ?? false }

    func restoreIfNeeded() {
        guard !restored, !isActive else { return }
        restored = true
        Task { [weak self] in
            guard let state = await IntelligenceFeatureCache.shared.load(DJSessionState.self, key: Self.stateKey)?.value,
                  let self, !self.isActive, self.task == nil else { return }
            self.direction = state.direction
            self.mode = state.direction.mode
            self.variation = state.variation
            guard !state.picks.isEmpty, Date().timeIntervalSince(state.savedAt) < 7 * 86_400 else { return }
            self.restorableDirection = state.direction
            self.restorablePicks = state.picks
            self.restorableSegments = state.segments
        }
    }

    func resumeRestoredSession() {
        guard !isActive, let player, !restorablePicks.isEmpty else { return }
        let picks = restorablePicks
        let songs = picks.map(\.song).filter { !$0.isLocalTrack }
        if let direction = restorableDirection {
            self.direction = direction
            self.mode = direction.mode
        }
        restorablePicks = []
        restorableDirection = nil
        for pick in picks { self.picks[pick.id] = pick }
        sessionIds = Set(songs.map(\.videoId))
        pendingSegments = stateSegments
        activeSegmentIds = sessionIds
        preDJSnapshot = player.snapshotPlaybackState()
        player.play(songs.filter { !$0.isLocalTrack }, source: .dj)
        isActive = true
        observeSession()
        DJVoicePlaybackCoordinator.shared.sessionStarted(mode: mode, segmentsDriven: true)
        syncQueue()
        persistState()
    }

    private var restorableSegments: [DJPlannedSegment] = []

    private var stateSegments: [DJPlannedSegment] {
        let segments = restorableSegments
        restorableSegments = []
        return segments.filter { !$0.songs.isEmpty }
    }

    func dismissRestoredSession() {
        restorablePicks = []
        restorableDirection = nil
        restorableSegments = []
        Task.detached(priority: .utility) {
            await IntelligenceFeatureCache.shared.remove(key: DJSession.stateKey)
        }
    }

    func start(mode selected: DJListeningMode? = nil, offlineOnly: Bool = false) {
        guard !isGenerating else { return }
        guard !RadioPlaybackManager.shared.isActive else {
            message = "Internet Radio is playing. Stop the station to start DJ."
            return
        }
        self.offlineOnly = offlineOnly
        if let selected { mode = selected }
        MusicIntelligenceRuntime.shared.noteDJ(mode: String(describing: mode), started: true)
        variation += 1
        let base = DJIntent()
        let made = DJEngine.direction(
            for: base, current: player?.current, memory: MusicMemoryManager.shared.snapshot,
            variation: variation, mode: mode, preferences: preferences
        )
        run(.direction(made), mode: .replaceUpcoming)
    }

    func setMode(_ newMode: DJListeningMode, offlineOnly: Bool? = nil) {
        let constraintChanged = offlineOnly != nil && offlineOnly != self.offlineOnly
        if let offlineOnly { self.offlineOnly = offlineOnly }
        guard newMode != mode || constraintChanged else { return }
        mode = newMode
        MusicIntelligenceRuntime.shared.noteDJ(mode: String(describing: newMode), started: true)
        variation += 1
        if isActive || isGenerating {
            let made = DJEngine.direction(
                for: DJIntent(), current: player?.current, memory: MusicMemoryManager.shared.snapshot,
                variation: variation, mode: newMode, preferences: preferences
            )
            run(.direction(made), mode: .replaceUpcoming)
        } else {
            direction = DJEngine.direction(
                for: DJIntent(), current: player?.current, memory: MusicMemoryManager.shared.snapshot,
                variation: variation, mode: newMode, preferences: preferences
            )
        }
    }

    func instruct(_ text: String, offlineOnly: Bool? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let offlineOnly {
            self.offlineOnly = offlineOnly
        } else if !isActive {
            self.offlineOnly = false
        }
        variation += 1
        run(.instruction(trimmed), mode: .replaceUpcoming)
    }

    func regenerate() {
        variation += 1
        run(.direction(DJEngine.direction(
            for: direction.intent, current: direction.seed ?? player?.current, memory: MusicMemoryManager.shared.snapshot,
            variation: variation, modelPlan: direction.usedModel ? DJModelPlan(title: direction.title, queries: direction.queries) : nil,
            mode: mode, preferences: preferences
        )), mode: .replaceUpcoming)
    }

    func refreshQueue() { regenerate() }

    func resetDirection() {
        variation += 1
        let base = mode == .forYou ? DJIntent() : direction.intent
        run(.direction(DJEngine.direction(
            for: base, current: player?.current, memory: MusicMemoryManager.shared.snapshot,
            variation: variation, mode: mode, preferences: preferences
        )), mode: .replaceUpcoming)
    }

    func updatePreferences(_ update: DJPreferences) {
        preferences = update
        Self.savePreferences(update)
        guard isActive || isGenerating else { return }
        variation += 1
        let base = direction.intent
        run(.direction(DJEngine.direction(
            for: base, current: direction.seed ?? player?.current, memory: MusicMemoryManager.shared.snapshot,
            variation: variation, mode: mode, preferences: preferences
        )), mode: .replaceUpcoming)
    }

    func changeMood(_ mood: MoodStationKind) {
        var updated = preferences
        updated.mood = mood
        preferences = updated
        Self.savePreferences(updated)
        mode = .mood
        variation += 1
        let made = DJEngine.direction(
            for: DJIntent(), current: player?.current, memory: MusicMemoryManager.shared.snapshot,
            variation: variation, mode: .mood, preferences: preferences
        )
        run(.direction(made), mode: .replaceUpcoming)
    }

    func stop(restorePreviousPlayback: Bool = true) {
        MusicIntelligenceRuntime.shared.noteDJ(mode: String(describing: mode), started: false)
        let wasActive = isActive
        let snapshot = preDJSnapshot
        preDJSnapshot = nil
        generation += 1
        task?.cancel()
        task = nil
        eventTask?.cancel()
        eventTask = nil
        deferredStartTask?.cancel()
        deferredStartTask = nil
        queueObserver = nil
        isActive = false
        isGenerating = false
        startedAt = nil
        sessionIds.removeAll()
        played.removeAll()
        pendingSegments.removeAll()
        activeSegmentIds.removeAll()
        restorableSegments.removeAll()
        picks.removeAll()
        signals = SessionSignals()
        upcoming = []
        current = nil
        message = nil
        restorablePicks = []
        restorableDirection = nil
        offlineOnly = false
        transitionEngine = AXSessionTransitionEngine()
        queuePreparation.reset()
        axState.end()
        if restorePreviousPlayback, wasActive {
            player?.restorePlaybackState(snapshot)
        }
        DJVoicePlaybackCoordinator.shared.sessionEnded()
    }

    func more(like song: Song) {
        signals.more(like: song)
        if AXPrivacyController.shared.shouldRecordBehavior {
            feedback.moreLike(song)
            Self.saveFeedback(feedback)
            MusicMemoryManager.shared.setFeedback(1, for: song)
            Task {
                await UserMusicRecommendationManager.shared.recordDJFeedback(for: song, liked: true)
            }
        }
        if isActive {
            var intent = direction.intent
            intent.action = .moreLikeThis
            variation += 1
            let moreLikeDirection = DJEngine.direction(
                for: intent, current: song, memory: MusicMemoryManager.shared.snapshot,
                variation: variation, mode: mode, preferences: preferences
            )
            run(.direction(moreLikeDirection), mode: .replaceUpcoming)
        }
        persistState()
    }

    func less(like song: Song) {
        signals.less(like: song)
        if AXPrivacyController.shared.shouldRecordBehavior {
            feedback.lessLike(song)
            Self.saveFeedback(feedback)
            MusicMemoryManager.shared.setFeedback(-1, for: song)
            Task {
                await UserMusicRecommendationManager.shared.recordDJFeedback(for: song, liked: false)
            }
        }
        pruneBlocked()
        if isActive {
            variation += 1
            run(.direction(refreshedDirection(using: player?.current)), mode: .replaceUpcoming)
        }
        persistState()
    }

    func isSessionPick(_ song: Song) -> Bool {
        picks[song.videoId] != nil && player?.isManuallyQueued(song) == false
    }

    func notThisSong(_ song: Song) {
        signals.skippedIds.insert(song.videoId)
        if AXPrivacyController.shared.shouldRecordBehavior {
            feedback.reject(song)
            Self.saveFeedback(feedback)
        }
        announce("Removed \(song.title) from this session")
        pruneBlocked()
        if isActive { run(.direction(direction), mode: .replaceUpcoming) }
    }

    func avoidArtist(_ song: Song) {
        let artist = MusicMemorySnapshot.primaryArtist(song.artist)
        if AXPrivacyController.shared.shouldRecordBehavior {
            feedback.avoid(artistOf: song)
            Self.saveFeedback(feedback)
        }
        if !direction.avoidArtists.contains(MusicMemorySnapshot.artistKey(for: song)) {
            direction.avoidArtists.append(MusicMemorySnapshot.artistKey(for: song))
        }
        announce("Avoiding \(artist) in this session")
        pruneBlocked()
        if isActive { run(.direction(direction), mode: .replaceUpcoming) }
    }

    func resetPersonalization() {
        feedback.reset()
        Self.saveFeedback(feedback)
        signals = SessionSignals()
        message = "DJ personalization reset. Your listening history is untouched."
        persistState()
    }

    func explanation(for song: Song) -> String? {
        guard let pick = picks[song.videoId] else { return nil }
        var parts = [pick.reason.text]
        parts.append(pick.isNew ? "New to your library" : "Already in your library")
        parts.append("\(mode.title) session")
        if feedback.likedSongIds.contains(song.videoId) { parts.append("You asked for more like this") }
        if pick.confidence >= 0.72 {
            parts.append("Strong match")
        } else if pick.confidence <= 0.34 {
            parts.append("Exploratory pick")
        }
        return parts.joined(separator: " · ")
    }

    func announce(_ text: String) {
        message = text
    }

    private static func loadPreferences() -> DJPreferences {
        guard let data = UserDefaults.standard.data(forKey: preferencesKey),
              let value = try? JSONDecoder().decode(DJPreferences.self, from: data) else { return .default }
        return value
    }

    private static func savePreferences(_ value: DJPreferences) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: preferencesKey)
    }

    private static func loadFeedback() -> DJFeedback {
        guard let data = UserDefaults.standard.data(forKey: feedbackKey),
              let value = try? JSONDecoder().decode(DJFeedback.self, from: data) else { return DJFeedback() }
        return value
    }

    private static func saveFeedback(_ value: DJFeedback) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: feedbackKey)
    }

    @discardableResult
    func saveAsPlaylist() -> String? {
        guard let library else { return nil }
        var songs = played
        if let current { songs.append(current) }
        songs += upcoming
        var seen = Set<String>()
        songs = songs.filter { seen.insert($0.videoId).inserted }
        guard !songs.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        let name = "DJ · \(direction.title)"
        return library.createPlaylist(name, description: "\(direction.detail) — saved \(formatter.string(from: Date()))", songs: songs)
    }

    private func run(_ request: Request, mode: Mode) {
        guard let player, let library else { return }
        guard !RadioPlaybackManager.shared.isActive else {
            isGenerating = false
            message = "DJ does not take over Internet Radio. Stop the station first."
            return
        }
        restorablePicks = []
        restorableDirection = nil
        restorableSegments = []
        generation += 1
        let token = generation
        task?.cancel()
        isGenerating = true
        if !isActive {
            axState.beginSession()
            _ = axState.transition(to: .analyzingContext)
            _ = axState.transition(to: .generatingQueue)
        } else if mode == .extend {
            _ = axState.transition(to: .replenishingQueue)
            _ = axState.transition(to: .preparingNextSession)
        } else {
            _ = axState.transition(to: .generatingQueue)
        }
        axState.setQueue(.generating)
        message = nil
        let playing = player.current
        let queue = player.queue
        let upNext = Array(player.upNext)
        var exclude = Set(played.map(\.videoId)).union(signals.playedIds)
        if let playing { exclude.insert(playing.videoId) }
        if mode == .extend { exclude.formUnion(queue.map(\.videoId)) }
        let poolSize = mode == .extend ? Self.refillPoolSize : Self.initialPoolSize
        let planContext = segmentPlanContext(isOpening: mode == .replaceUpcoming && !isActive)
        let librarySongs = library.allLibrarySongs
        let store = library.intelligenceStore
        let signals = signals
        let variation = variation
        let excluded = exclude
        let after = mode == .extend ? upNext.last ?? playing : playing
        let listeningMode = direction.mode
        let preferences = preferences
        let feedback = feedback
        let offlineOnly = offlineOnly
        task = Task { [weak self] in
            let outcome = await Self.build(
                request: request, current: playing, after: after,
                librarySongs: librarySongs, store: store, signals: signals, exclude: excluded, variation: variation,
                mode: listeningMode, preferences: preferences, feedback: feedback, offlineOnly: offlineOnly,
                count: poolSize
            )
            if outcome.online, let first = outcome.picks.first {
                self?.axState.transition(to: .preparingTracks)
                _ = await MusicRepository.prefetchStream(for: first.song)
            }
            self?.axState.transition(to: .preparingNarration)
            var narrationPlanContext = planContext
            if FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
               let musicBrainz = MusicBrainzRuntime.shared.engine {
                let metadataFacts = await musicBrainz.djContext.facts(for: outcome.picks.map(\.song))
                narrationPlanContext.facts.append(contentsOf: metadataFacts)
            }
            let segments = await AXNarrationPlanner.segments(for: outcome.picks, context: narrationPlanContext)
            guard let self, token == self.generation, !Task.isCancelled else { return }
            self.isGenerating = false
            self.task = nil
            guard player.current?.videoId == playing?.videoId else {
                if self.isActive { self.syncQueue() }
                return
            }
            self.apply(outcome, segments: segments, mode: mode)
        }
    }

    private func segmentPlanContext(isOpening: Bool) -> DJSegmentPlanContext {
        let profile = DJVoiceProfileManager.shared.activeProfile
        return narrationContext.segmentPlanContext(
            direction: direction,
            profile: profile,
            memory: MusicMemoryManager.shared.snapshot,
            segmentCount: Self.segmentBacklogTarget,
            isOpening: isOpening
        )
    }

    private func apply(_ outcome: Outcome, segments: [DJPlannedSegment], mode: Mode) {
        guard let player else { return }
        if mode == .replaceUpcoming {
            direction = outcome.direction
            self.mode = outcome.direction.mode
        }
        guard !outcome.picks.isEmpty else {
            if mode == .replaceUpcoming {
                message = outcome.online
                    ? "Nothing playable matched “\(outcome.direction.title)”. Try another direction."
                    : "You're offline, so DJ can only use downloaded music — and nothing downloaded fits this direction."
            }
            return
        }
        if !outcome.online {
            message = "You're offline. DJ is using downloaded music only."
        }
        for pick in outcome.picks { picks[pick.id] = pick }
        let wasActive = isActive
        var openingSegment: DJPlannedSegment?
        if mode == .replaceUpcoming {
            pendingSegments = segments
            if !pendingSegments.isEmpty {
                openingSegment = pendingSegments.removeFirst()
            }
        } else {
            pendingSegments += segments
            trimPendingSegments()
        }
        var queued = openingSegment?.songs.filter { !$0.isLocalTrack } ?? []
        if mode == .replaceUpcoming, queued.isEmpty {
            queued = outcome.picks.map(\.song).filter { !$0.isLocalTrack }
        }
        sessionIds.formUnion(queued.map(\.videoId))
        if mode == .replaceUpcoming {
            activeSegmentIds = Set(queued.map(\.videoId))
        }
        if !wasActive {
            preDJSnapshot = player.snapshotPlaybackState()
        }
        var deferredStart: [Song]?
        if player.current == nil {
            guard !queued.isEmpty else {
                if mode == .replaceUpcoming {
                    message = outcome.online
                        ? "Nothing playable matched “\(outcome.direction.title)”. Try another direction."
                        : "You're offline, so DJ can only use downloaded music — and nothing downloaded fits this direction."
                }
                return
            }
            deferredStart = queued
        } else {
            if let playing = player.current { sessionIds.insert(playing.videoId) }
            if mode == .replaceUpcoming, !queued.isEmpty {
                let automatic = IndexSet(player.upNext.enumerated().compactMap { offset, song in
                    player.isManuallyQueued(song) ? nil : offset
                })
                player.remove(at: automatic)
                player.appendAutomatic(queued)
            }
        }
        if !isActive {
            isActive = true
            startedAt = Date()
            observeSession()
            DJVoicePlaybackCoordinator.shared.sessionStarted(mode: self.mode, segmentsDriven: true)
        }
        axState.setQueue(.ready)
        var narrationScheduled = false
        if let openingSegment, !queued.isEmpty {
            let canGreet = narration.shouldNarrate(
                .sessionOpening,
                frequency: DJVoiceProfileManager.shared.activeProfile.commentaryFrequency,
                sessionGreetingEnabled: DJVoiceProfileManager.shared.activeProfile.sessionGreeting
            )
            if canGreet {
                narrationScheduled = DJVoicePlaybackCoordinator.shared.speakSegmentText(
                    openingSegment.userText,
                    targetSongId: queued.first?.videoId,
                    isOpening: !wasActive
                )
            }
            prefetchSegmentStart(queued)
        }
        if let deferredStart {
            // The DJ speaks first; the first song starts when the line ends.
            if narrationScheduled {
                playAfterNarration(deferredStart)
            } else {
                player.play(deferredStart, source: .dj)
            }
        }
        if !queued.isEmpty, axState.state != .speaking {
            _ = axState.transition(to: .playing)
        }
        queuePreparation.updateQueue(
            current: player.current,
            upNext: Array(player.upNext),
            nextSegmentSongs: pendingSegments.first?.songs ?? []
        )
        prepareNextSegmentAudio()
        syncQueue()
        persistState()
    }

    private func prefetchSegmentStart(_ songs: [Song]) {
        guard let first = songs.first else { return }
        Task { _ = await MusicRepository.prefetchStream(for: first) }
    }

    /// Holds the songs back until the DJ finishes the current narration line,
    /// so no track ever plays under or alongside the voice. Falls back to
    /// starting playback anyway if the voice pipeline gets stuck.
    private func playAfterNarration(_ songs: [Song], timeout: TimeInterval = 20) {
        deferredStartTask?.cancel()
        deferredStartTask = Task { @MainActor [weak self] in
            guard let self, let player else { return }
            defer { self.deferredStartTask = nil }
            let deadline = Date().addingTimeInterval(timeout)
            var settled = false
            while !settled, Date() < deadline, !Task.isCancelled {
                switch DJVoicePlaybackCoordinator.shared.voiceState {
                case .preparing, .generating, .ready, .speaking, .paused:
                    try? await Task.sleep(for: .milliseconds(120))
                case .idle, .failed, .cancelled:
                    settled = true
                }
            }
            guard !Task.isCancelled, self.isActive, player.current == nil else { return }
            player.play(songs, source: .dj)
        }
    }

    private func prepareNextSegmentAudio() {
        guard let next = pendingSegments.first else { return }
        DJVoicePlaybackCoordinator.shared.prepareSegmentText(next.userText)
    }

    private func trimPendingSegments() {
        if pendingSegments.count > Self.segmentBacklogTarget + 4 {
            pendingSegments = Array(pendingSegments.suffix(Self.segmentBacklogTarget + 4))
        }
    }

    private func advanceSegment() {
        guard isActive, let player else { return }
        _ = axState.transition(to: .transitioning)
        while let segment = pendingSegments.first {
            pendingSegments.removeFirst()
            guard case let .ready(songs, narrationText) = transitionEngine.promote(segment) else { continue }
            activeSegmentIds = Set(songs.map(\.videoId))
            sessionIds.formUnion(songs.map(\.videoId))
            player.appendAutomatic(songs)
            let profile = DJVoiceProfileManager.shared.activeProfile
            if narration.shouldNarrate(.segmentBoundary, frequency: profile.commentaryFrequency, sessionGreetingEnabled: profile.sessionGreeting) {
                DJVoicePlaybackCoordinator.shared.speakSegmentText(
                    narrationText, targetSongId: songs.first?.videoId
                )
            }
            prefetchSegmentStart(songs)
            prepareNextSegmentAudio()
            axState.setQueue(.ready)
            return
        }
        if !isGenerating {
            run(.direction(refreshedDirection(using: player.current)), mode: .extend)
        }
    }

    private func observeSession() {
        guard let player else { return }
        queueObserver = Publishers.Merge(player.$queue.map { _ in () }, player.$index.map { _ in () })
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] in
                Task { @MainActor in self?.syncQueue() }
            }
        eventTask?.cancel()
        let events = ListeningEventBus.shared.events()
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self, self.isActive else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: ListeningEvent) {
        guard signals.record(event) else { return }
        guard case let .session(session) = event else { return }
        if session.countsAsPlay, !played.contains(where: { $0.videoId == session.song.videoId }), sessionIds.contains(session.song.videoId) {
            played.append(session.song)
            if played.count > 200 { played.removeFirst(played.count - 200) }
        }
        guard session.isSkip else { return }
        DJVoicePlaybackCoordinator.shared.songSkipped()
        pruneBlocked()
        if signals.consecutiveSkips >= 2, !isGenerating {
            signals.consecutiveSkips = 0
            variation += 1
            axState.recover()
            let refreshed = refreshedDirection(using: player?.current)
            run(.direction(refreshed), mode: .replaceUpcoming)
            message = "Adjusting after your skips"
        }
    }

    private func refreshedDirection(using currentSong: Song?) -> DJDirection {
        var refreshed = DJEngine.direction(
            for: direction.intent,
            current: direction.seed ?? currentSong,
            memory: MusicMemoryManager.shared.snapshot,
            variation: variation,
            modelPlan: direction.usedModel ? DJModelPlan(title: direction.title, queries: direction.queries) : nil,
            mode: mode,
            preferences: preferences
        )
        for artist in direction.avoidArtists where !refreshed.avoidArtists.contains(artist) {
            refreshed.avoidArtists.append(artist)
        }
        return refreshed
    }

    private func pruneBlocked() {
        guard isActive, let player else { return }
        let offsets = IndexSet(player.upNext.enumerated().compactMap { offset, song in
            sessionIds.contains(song.videoId) && !player.isManuallyQueued(song)
                && (signals.isBlocked(song) || feedback.isDisliked(song)) ? offset : nil
        })
        if !offsets.isEmpty { player.remove(at: offsets) }
    }

    private func syncQueue() {
        guard isActive, let player else { return }
        guard !RadioPlaybackManager.shared.isActive else {
            stop(restorePreviousPlayback: false)
            return
        }
        guard let playing = player.current else {
            // A deferred start is already waiting for narration to finish —
            // don't start music underneath the DJ's voice.
            guard deferredStartTask == nil else { return }
            if player.queue.isEmpty {
                if let segment = pendingSegments.first {
                    pendingSegments.removeFirst()
                    if case let .ready(songs, narrationText) = transitionEngine.promote(segment) {
                        _ = axState.transition(to: .transitioning)
                        activeSegmentIds = Set(songs.map(\.videoId))
                        sessionIds.formUnion(songs.map(\.videoId))
                        let profile = DJVoiceProfileManager.shared.activeProfile
                        let narrating = narration.shouldNarrate(
                            .segmentBoundary,
                            frequency: profile.commentaryFrequency,
                            sessionGreetingEnabled: profile.sessionGreeting
                        ) && DJVoicePlaybackCoordinator.shared.speakSegmentText(
                            narrationText, targetSongId: songs.first?.videoId
                        )
                        if narrating {
                            playAfterNarration(songs)
                        } else {
                            player.play(songs, source: .dj)
                        }
                        prefetchSegmentStart(songs)
                        prepareNextSegmentAudio()
                        axState.setQueue(.ready)
                    }
                } else if !isGenerating {
                    run(.direction(direction), mode: .extend)
                }
            }
            return
        }
        if !sessionIds.contains(playing.videoId) {
            sessionIds.insert(playing.videoId)
        }
        if current?.videoId != playing.videoId {
            if let previous = current { queuePreparation.markCompleted(previous) }
            queuePreparation.markPlaying(playing)
        }
        axState.setMusic(player.isPlaying ? .playing : .paused)
        let next = Array(player.upNext)
        if current != playing { current = playing }
        if upcoming != next { upcoming = next }
        DJVoicePlaybackCoordinator.shared.upcomingSongsChanged(
            current: playing, upcoming: next, picks: picks,
            memory: MusicMemoryManager.shared.snapshot, mode: mode
        )
        queuePreparation.updateQueue(
            current: playing,
            upNext: next,
            nextSegmentSongs: pendingSegments.first?.songs ?? []
        )
        let remainingActive = next.filter { activeSegmentIds.contains($0.videoId) }
        if remainingActive.isEmpty {
            advanceSegment()
        } else if pendingSegments.count <= Self.segmentRefillThreshold, !isGenerating {
            variation += 1
            let refreshed = refreshedDirection(using: playing)
            run(.direction(refreshed), mode: .extend)
        }
        persistState()
    }

    private func persistState() {
        var storedPicks = upcoming.compactMap { picks[$0.videoId] }
        storedPicks += pendingSegments.flatMap { $0.songs.compactMap { picks[$0.videoId] } }
        if let current, let pick = picks[current.videoId], !storedPicks.contains(where: { $0.id == pick.id }) {
            storedPicks.insert(pick, at: 0)
        }
        var seen = Set<String>()
        storedPicks = storedPicks.filter { seen.insert($0.id).inserted }
        let state = DJSessionState(
            direction: direction, picks: storedPicks, signals: signals, variation: variation, savedAt: Date(),
            segments: pendingSegments
        )
        Task.detached(priority: .utility) {
            await IntelligenceFeatureCache.shared.store(state, key: Self.stateKey)
        }
    }

    private nonisolated static func build(
        request: Request, current: Song?, after: Song?, librarySongs: [Song], store: LibraryStore,
        signals: SessionSignals, exclude: Set<String>, variation: Int,
        mode: DJListeningMode, preferences: DJPreferences, feedback: DJFeedback, offlineOnly: Bool,
        count: Int
    ) async -> Outcome {
        let now = Date()
        let memory = await MusicMemoryStore.shared.snapshot()
        let online = await IntelligenceInputs.isOnline()
        let direction: DJDirection
        switch request {
        case let .direction(existing):
            direction = existing
        case let .instruction(text):
            var artists = memory.topArtists(limit: 60)
            var seenArtists = Set(artists.map(MusicMemorySnapshot.key))
            for song in librarySongs.prefix(2_000) {
                let name = MusicMemorySnapshot.primaryArtist(song.artist)
                if artists.count < 400, seenArtists.insert(MusicMemorySnapshot.key(name)).inserted { artists.append(name) }
            }
            let intent = DJIntentParser.parse(text, knownArtists: artists)
            var modelPlan: DJModelPlan?
            if intent.action == .steer, !intent.isFullyRecognized {
                modelPlan = await DJModelPlanner.plan(instruction: text, current: current, memory: memory)
            }
            direction = DJEngine.direction(
                for: intent, current: current, memory: memory, variation: variation, modelPlan: modelPlan,
                mode: mode, preferences: preferences
            )
        }
        guard !Task.isCancelled else { return Outcome(direction: direction, picks: [], online: online) }

        var plan = DJEngine.plan(
            for: direction, library: librarySongs, memory: memory, signals: signals, variation: variation, now: now,
            preferences: preferences
        )
        let downloaded = Set(store.downloads.map(\.song.videoId))
        var candidateDirection = direction
        if offlineOnly {
            plan.queries = []
            plan.radioSeeds = []
            plan.newOnly = false
            if candidateDirection.intent.action == .discover || candidateDirection.intent.action == .somethingDifferent {
                candidateDirection.intent.action = .steer
            }
        }
        var analyzedSongs = librarySongs.filter { $0.isLocalTrack || downloaded.contains($0.videoId) }
        for anchor in [current, after].compactMap({ $0 }) where !analyzedSongs.contains(where: { $0.videoId == anchor.videoId }) {
            analyzedSongs.append(anchor)
        }
        let analyses = await IntelligenceInputs.analyses(for: analyzedSongs)
        var candidates = DJEngine.libraryCandidates(
            for: candidateDirection, library: librarySongs, memory: memory, analyses: analyses, now: now,
            preferences: preferences, feedback: feedback, offlineSongIDs: offlineOnly ? downloaded : nil
        )
        if online && !offlineOnly {
            if plan.usesCatalog {
                candidates += await catalogCandidates(for: plan)
            }
            let kitRecommendations = await UserMusicRecommendationManager.shared.djRecommendations(
                seed: direction.seed ?? after ?? current,
                excluding: exclude,
                limit: DJEngine.batchSize * 2
            )
            candidates += kitRecommendations.enumerated().map { index, recommendation in
                CatalogCandidate(
                    song: recommendation.song,
                    source: .search(query: direction.title),
                    rank: index,
                    poolSize: kitRecommendations.count
                )
            }
        } else {
            candidates = candidates.filter { $0.song.isLocalTrack || downloaded.contains($0.song.videoId) }
        }
        guard !Task.isCancelled else { return Outcome(direction: direction, picks: [], online: online) }

        var libraryIds = Set(librarySongs.map(\.videoId))
        libraryIds.formUnion(store.history.map(\.song.videoId))
        let recent = (direction.intent.action == .moreLikeThis || preferences.repetition == .allow)
            ? [] : IntelligenceInputs.recentlyPlayedIds(in: memory, now: now)
        var selected = DJEngine.select(
            candidates: candidates, direction: direction, plan: plan, memory: memory, signals: signals, libraryIds: libraryIds,
            exclude: exclude.union(recent), analyses: analyses, after: after, count: count, now: now, seed: UInt64.random(in: 0...UInt64.max),
            preferences: preferences, feedback: feedback,
            prioritizeUnplayed: offlineOnly && direction.intent.action == .discover
        )
        if plan.newOnly {
            let allowed = Set(RecommendationEngine.filterNewRecommendations(selected.map(\.song), excluding: store, now: now).map(\.videoId))
            selected = selected.filter { allowed.contains($0.id) }
        }
        return Outcome(direction: direction, picks: selected, online: online)
    }

    private nonisolated static func catalogCandidates(for plan: DJPlan) async -> [CatalogCandidate] {
        let signature = (plan.queries + plan.radioSeeds.map(\.videoId)).joined(separator: "|")
        let key = "dj-pool-" + CacheStorage.fnv1a(signature)
        if let cached = await IntelligenceFeatureCache.shared.load(DJPool.self, key: key, allowStale: false)?.value {
            return cached.candidates
        }
        let fetched = await IntelligenceCatalog.candidates(queries: plan.queries, radioSeeds: plan.radioSeeds)
        if !fetched.isEmpty, !Task.isCancelled {
            await IntelligenceFeatureCache.shared.store(DJPool(candidates: fetched), key: key)
        }
        return fetched
    }
}

private struct DJPool: Codable, Sendable {
    struct Entry: Codable, Sendable {
        var song: Song
        var query: String?
        var seed: Song?
        var rank: Int
        var poolSize: Int
    }

    var entries: [Entry]

    init(candidates: [CatalogCandidate]) {
        entries = candidates.map { candidate in
            switch candidate.source {
            case let .search(query):
                return Entry(song: candidate.song, query: query, seed: nil, rank: candidate.rank, poolSize: candidate.poolSize)
            case let .radio(seed):
                return Entry(song: candidate.song, query: nil, seed: seed, rank: candidate.rank, poolSize: candidate.poolSize)
            case .library:
                return Entry(song: candidate.song, query: nil, seed: nil, rank: candidate.rank, poolSize: candidate.poolSize)
            }
        }
    }

    var candidates: [CatalogCandidate] {
        entries.map { entry in
            let source: CatalogCandidate.Source = entry.query.map { .search(query: $0) } ?? entry.seed.map { .radio(seed: $0) } ?? .library
            return CatalogCandidate(song: entry.song, source: source, rank: entry.rank, poolSize: entry.poolSize)
        }
    }
}
