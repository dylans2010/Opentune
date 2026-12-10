import Foundation
import Testing
@testable import RecommendationKit

private func engagementTrack(
    _ id: String = "t1",
    artist: String = "artist1",
    genre: String = "rock",
    duration: Double = 200
) -> MusicItem {
    MusicItem(
        id: id,
        kind: .track,
        title: "Title",
        artistID: artist,
        artistName: "Artist",
        albumID: "album1",
        albumName: "Album",
        genreName: genre,
        durationSeconds: duration
    )
}

@Test("A repeat replay is a strong positive signal")
func replaySignal() {
    let item = engagementTrack()
    let event = ListeningEvent(
        kind: .playbackCompleted,
        item: item,
        origin: .user,
        listenedSeconds: 195,
        completionRatio: 0.97,
        isRepeatReplay: true
    )
    let signals = BehaviorSignalExtractor.signals(for: event)
    let replay = signals.filter { $0.reason == "replayed" }
    #expect(replay.isEmpty == false, "a replayed completion must emit replayed signals")
    let trackSignal = replay.first { $0.scope == .track }
    #expect(trackSignal?.weight ?? 0 >= 1, "replays must outweigh an ordinary completion")
    #expect(trackSignal?.target ?? 0 >= 0.9)
}

@Test("Rewinding to re-hear a section is positive; scrubbing forward is negative")
func seekSignals() {
    let item = engagementTrack()
    let rewound = ListeningEvent(
        kind: .playbackCompleted,
        item: item,
        origin: .automatic,
        listenedSeconds: 190,
        completionRatio: 0.95,
        seekBackCount: 2
    )
    let rewindSignals = BehaviorSignalExtractor.signals(for: rewound).filter { $0.reason == "rewound-to-relisten" }
    #expect(rewindSignals.isEmpty == false, "rewinds must teach even when playback itself was automatic")
    #expect(rewindSignals.first { $0.scope == .track }?.target ?? 0 > 0)

    let scrubbed = ListeningEvent(
        kind: .playbackAbandoned,
        item: item,
        origin: .user,
        listenedSeconds: 60,
        completionRatio: 0.3,
        seekForwardCount: 3
    )
    let scrubSignals = BehaviorSignalExtractor.signals(for: scrubbed).filter { $0.reason == "scrubbed-forward" }
    #expect(scrubSignals.isEmpty == false)
    #expect(scrubSignals.first { $0.scope == .track }?.target ?? 1 < 0)
}

@Test("A user queue insertion is positive intent")
func queueIntentSignal() {
    let item = engagementTrack()
    let event = ListeningEvent(kind: .queueModified, item: item, origin: .user)
    let signals = BehaviorSignalExtractor.signals(for: event)
    #expect(signals.contains { $0.reason == "queued-intent" && $0.scope == .track })
    let automatic = ListeningEvent(kind: .queueModified, item: item, origin: .system)
    #expect(BehaviorSignalExtractor.signals(for: automatic).isEmpty,
            "system queue maintenance must not taste like user intent")
}

@Test("Learning records replay and relisten counters in the profile")
func learningCounters() async {
    let learning = UserMusicLearningSystem()
    let item = engagementTrack()
    let replayed = ListeningEvent(
        kind: .playbackCompleted,
        item: item,
        origin: .user,
        listenedSeconds: 195,
        completionRatio: 0.97,
        seekBackCount: 2,
        isRepeatReplay: true
    )
    _ = await learning.learn(from: replayed)
    let profile = await learning.snapshot()
    #expect(profile.replayCounts[item.id] == 1)
    #expect(profile.relistenCounts[item.id] == 2)
}

@Test("Replay intensity lifts the play feature during scoring")
func scoringReplayBoost() {
    let item = engagementTrack()
    var profile = UserMusicProfile()
    profile.notePlayed(item, at: Date())
    let engine = RecommendationScoringEngine()
    let request = RecommendationRequest(consumer: .home)
    let plain = engine.features(for: item, request: request, profile: profile)

    for _ in 0..<3 { profile.noteReplayed(item) }
    let boosted = engine.features(for: item, request: request, profile: profile)
    #expect(boosted.value(for: .play) > plain.value(for: .play),
            "replays must intensify the play feature: \(boosted.value(for: .play)) vs \(plain.value(for: .play))")
}

@Test("Track-level temporal habits are recorded and preferred over artist-level ones")
func trackTemporalPreference() {
    var profile = UserMusicProfile()
    let item = engagementTrack()
    let calendar = Calendar.current
    var components = DateComponents()
    components.year = 2026; components.month = 1; components.day = 5; components.hour = 8
    let morning = calendar.date(from: components)!
    for dayOffset in 0..<10 {
        let at = morning.addingTimeInterval(Double(dayOffset) * 86_400)
        let event = ListeningEvent(
            kind: .playbackCompleted,
            item: item,
            origin: .user,
            occurredAt: at,
            listenedSeconds: 195,
            completionRatio: 0.97
        )
        TemporalIntelligenceEngine.record(event: event, in: &profile, calendar: calendar)
    }
    let now = morning.addingTimeInterval(60)
    let trackAffinity = TemporalIntelligenceEngine.neighbourAffinity(
        scope: .track, key: item.id, at: now, profile: profile, calendar: calendar
    )
    #expect(trackAffinity > 0.3, "a repeated morning track must carry a track-level temporal habit, got \(trackAffinity)")

    let engine = RecommendationScoringEngine()
    let vector = engine.features(for: item, request: RecommendationRequest(consumer: .home), profile: profile, now: now)
    #expect(vector.value(for: .temporal) > 0.2, "the temporal feature must reflect the track habit, got \(vector.value(for: .temporal))")
}

@Test("Legacy profiles without engagement counters still decode")
func legacyProfileDecoding() throws {
    let legacyJSON = """
    {"schemaVersion":2,"revision":3,"updatedAt":0,"tracks":{"halfLife":1209600,"entries":{}},
     "artists":{"halfLife":1209600,"entries":{}},"albums":{"halfLife":1209600,"entries":{}},
     "genres":{"halfLife":1209600,"entries":{}},"contexts":{"halfLife":5184000,"entries":{}},
     "hours":{},"discoveryTolerance":0.5,"familiarity":0.5,
     "playCounts":{"t1":4},"skipCounts":{},"lastPlayed":{},"lastRecommended":{},
     "recentTrackIDs":[],"recentArtistKeys":[],"seededFromLibrary":false}
    """
    let decoded = try JSONDecoder().decode(UserMusicProfile.self, from: Data(legacyJSON.utf8))
    #expect(decoded.playCounts["t1"] == 4)
    #expect(decoded.replayCounts.isEmpty)
    #expect(decoded.relistenCounts.isEmpty)
}
