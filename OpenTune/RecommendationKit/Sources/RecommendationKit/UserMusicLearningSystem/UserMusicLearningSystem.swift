import Foundation

/// The only writer of the user's musical profile.
///
/// It learns continuously from real interactions, independently of whether
/// a recommendation is being requested, and it never generates
/// recommendations. Its job is to collect, interpret and maintain the
/// knowledge about the user that the recommendation engines consume.
public actor UserMusicLearningSystem {
    public private(set) var profile: UserMusicProfile
    public private(set) var learnedEvents: Int
    public private(set) var rejectedEvents: Int

    private var learnedEventIDs: Set<UUID> = []
    private var learnedEventOrder: [UUID] = []
    private var countedPlays: Set<String> = []
    private var countedPlayOrder: [String] = []

    public init(profile: UserMusicProfile = UserMusicProfile()) {
        self.profile = profile
        learnedEvents = 0
        rejectedEvents = 0
    }

    public func snapshot() -> UserMusicProfile { profile }

    /// Records that these recommendations were served, so the
    /// anti-repetition penalty fires on the next request.
    public func noteRecommended(_ ids: [String], at date: Date = Date()) {
        guard !ids.isEmpty else { return }
        var updated = profile
        for id in ids { updated.noteRecommended(id, at: date) }
        profile = updated
    }

    public func replace(_ newProfile: UserMusicProfile) {
        profile = newProfile
        learnedEvents = 0
        rejectedEvents = 0
        learnedEventIDs.removeAll()
        learnedEventOrder.removeAll()
        countedPlays.removeAll()
        countedPlayOrder.removeAll()
    }

    /// Learns from one event. Returns the signals applied. A second event
    /// with the same id is rejected, and an event with no evidence is a
    /// no-op rather than a fabricated signal.
    @discardableResult
    public func learn(from event: ListeningEvent) -> [BehaviorSignal] {
        guard learnedEventIDs.insert(event.id).inserted else {
            rejectedEvents += 1
            return []
        }
        learnedEventOrder.append(event.id)
        if learnedEventOrder.count > 40_000 {
            // Drop the oldest ids in order. Rebuilding the ring from a Set
            // scrambled the recency order of every surviving event.
            learnedEventOrder.removeFirst(learnedEventOrder.count - 20_000)
            learnedEventIDs = Set(learnedEventOrder)
        }

        // Only reliable evidence may teach. An accidental or app-driven
        // skip is recorded as a skip without becoming a dislike.
        let signals = BehaviorSignalExtractor.signals(for: event).filter(\.reliable)
        if event.kind == .skipped, !BehaviorSignalExtractor.isAccidentalSkip(event) {
            profile.noteSkipped(event.item)
        }
        guard !signals.isEmpty
            || event.kind == .playbackCompleted
            || event.kind == .playbackAbandoned
        else {
            rejectedEvents += 1
            return []
        }

        // A play is counted once per session and track, and only when the
        // track was actually listened to. A start alone is not a play, so
        // start + completed cannot double count.
        let countsPlay = event.kind == .playbackCompleted
            || (event.kind == .playbackAbandoned && event.listenedSeconds > 0)
        if countsPlay {
            let key = "\(event.sessionID.uuidString)|\(event.item.id)"
            if countedPlays.insert(key).inserted {
                countedPlayOrder.append(key)
                if countedPlayOrder.count > 20_000 {
                    countedPlayOrder.removeFirst(countedPlayOrder.count - 10_000)
                    countedPlays = Set(countedPlayOrder)
                }
                profile.notePlayed(event.item, at: event.occurredAt)
            }
        }
        for signal in signals where signal.weight > 0 && !signal.key.isEmpty {
            var table = profile.affinityTable(for: signal.scope)
            table.observe(
                key: signal.key,
                target: signal.target,
                weight: signal.weight,
                at: signal.at,
                capacity: signal.scope == .track ? 4_096 : 1_024
            )
            profile.modify(signal.scope) { $0 = table }
        }

        TemporalIntelligenceEngine.record(event: event, in: &profile)
        ContextualIntelligenceSystem.record(event: event, in: &profile)
        learnExplorationTolerance(from: event)
        profile.touch(at: event.occurredAt)
        learnedEvents += 1
        return signals
    }

    public func learn(from events: [ListeningEvent]) -> Int {
        var applied = 0
        for event in events { applied += learn(from: event).isEmpty ? 0 : 1 }
        return applied
    }

    /// Sessions with many unfamiliar tracks raise the discovery tolerance;
    /// repeated familiar listening lowers it. Bounded and slow-moving so a
    /// single session never flips the preference.
    private func learnExplorationTolerance(from event: ListeningEvent) {
        guard event.kind == .playbackCompleted || event.kind == .recommendationAccepted else { return }
        let wasKnown = profile.playCounts[event.item.id, default: 0] > 1
        let target = wasKnown ? 0.4 : 0.65
        profile.discoveryTolerance = AffinityMath.blend(
            current: profile.discoveryTolerance,
            target: target,
            confidence: 0.2,
            baseRate: 0.02
        )
        profile.familiarity = AffinityMath.blend(
            current: profile.familiarity,
            target: wasKnown ? 0.7 : 0.4,
            confidence: 0.2,
            baseRate: 0.02
        )
    }

    /// Rescales learned reputation from a completed session, never from a
    /// single event: a session of completions strengthens its artists.
    public func consolidateSession(_ summary: ListeningSessionSummary) {
        guard summary.trackCount >= 3 else { return }
        let completionShare = summary.completionRate
        guard completionShare > 0.6 else { return }
        for key in summary.artistKeys where !key.isEmpty {
            var table = profile.artists
            table.observe(
                key: key,
                target: 0.5,
                weight: 0.2 * completionShare,
                at: summary.endedAt,
                capacity: 1_024
            )
            profile.artists = table
        }
        profile.touch(at: summary.endedAt)
    }

    /// Seeds a profile from an existing library when it has never been
    /// seeded: an explicit "I already have this music" anchor, never
    /// invented preferences. Returns how many items were seeded.
    @discardableResult
    public func seedIfNeeded(from items: [MusicItem], at date: Date = Date()) -> Int {
        guard !profile.seededFromLibrary else { return 0 }
        var applied = 0
        for item in items where item.isTrack {
            var tracks = profile.tracks
            tracks.observe(key: item.id, target: 0.55, weight: 0.6, at: date, capacity: 4_096)
            profile.tracks = tracks
            if !item.artistKey.isEmpty {
                var artists = profile.artists
                artists.observe(key: item.artistKey, target: 0.55, weight: 0.6, at: date, capacity: 1_024)
                profile.artists = artists
            }
            if !item.genreKey.isEmpty {
                var genres = profile.genres
                genres.observe(key: item.genreKey, target: 0.4, weight: 0.4, at: date, capacity: 512)
                profile.genres = genres
            }
            profile.playCounts[item.id, default: 0] = max(1, profile.playCounts[item.id] ?? 0)
            profile.lastPlayed[item.id] = profile.lastPlayed[item.id] ?? date
            applied += 1
        }
        profile.seededFromLibrary = applied > 0
        profile.touch(at: date)
        return applied
    }

    /// Forgets everything learned for one entity (the user's explicit
    /// preference always wins over learned state).
    public func forget(_ item: MusicItem, at date: Date = Date()) {
        profile.tracks.forget(item.id)
        if !item.artistKey.isEmpty { profile.artists.forget(item.artistKey) }
        if !item.albumKey.isEmpty { profile.albums.forget(item.albumKey) }
        if !item.genreKey.isEmpty { profile.genres.forget(item.genreKey) }
        profile.playCounts.removeValue(forKey: item.id)
        profile.skipCounts.removeValue(forKey: item.id)
        profile.lastPlayed.removeValue(forKey: item.id)
        profile.recentTrackIDs.removeAll { $0 == item.id }
        profile.touch(at: date)
    }

    public func reset(at date: Date = Date()) {
        profile = UserMusicProfile(now: date)
        learnedEvents = 0
        rejectedEvents = 0
        learnedEventIDs.removeAll()
        learnedEventOrder.removeAll()
        countedPlays.removeAll()
        countedPlayOrder.removeAll()
    }
}
