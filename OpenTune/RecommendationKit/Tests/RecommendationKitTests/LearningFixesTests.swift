import Foundation
import Testing
@testable import RecommendationKit

private func track(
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

private let day: TimeInterval = 86_400

@Test("Blend moves established taste by a small step and new taste quickly")
func blendRateDecreasesWithConfidence() {
    let established = AffinityMath.blend(current: 0.9, target: -1, confidence: 0.9)
    #expect(established > 0.7, "established affinity must barely move on one skip, got \(established)")

    let fresh = AffinityMath.blend(current: 0, target: 1, confidence: 0)
    #expect(fresh > 0.2, "a brand-new affinity must move quickly, got \(fresh)")
}

@Test("Decay is a true half-life")
func decayHalvesAtHalfLife() {
    let now = Date()
    let value = AffinityMath.decay(1.0, from: now.addingTimeInterval(-14 * day), to: now, halfLife: 14 * day)
    #expect(abs(value - 0.5) < 1e-9, "one half-life must halve the value, got \(value)")

    let twoHalfLives = AffinityMath.decay(1.0, from: now.addingTimeInterval(-28 * day), to: now, halfLife: 14 * day)
    #expect(abs(twoHalfLives - 0.25) < 1e-9)
}

@Test("Recency is a true half-life")
func recencyHalvesAtHalfLife() {
    let now = Date()
    let value = AffinityMath.recency(lastPlayed: now.addingTimeInterval(-30 * day), now: now, halfLife: 30 * day)
    #expect(abs(value - 0.5) < 1e-9, "one half-life must halve recency, got \(value)")
}

@Test("Confidence is evidence, not magnitude")
func confidenceIsNotMagnitudeScaled() {
    let now = Date()
    var table = AffinityTable(halfLife: 30 * day)
    // Many observations with a small magnitude: the confidence must still
    // reflect the evidence rather than collapsing to zero.
    table.entries["t1"] = AffinityEntry(value: 0.05, confidence: 0.9, observations: 40, lastUpdated: now)
    let confidence = table.confidence(for: "t1", at: now)
    #expect(confidence > 0.5, "confidence must not be rescaled by the value, got \(confidence)")
    #expect(abs(table.magnitude(for: "t1", at: now) - 0.05) < 1e-9)
}

@Test("Pruning drops the decayed-weak entry, not the newest")
func pruneUsesDecayedStrength() {
    let now = Date()
    var table = AffinityTable(halfLife: 10 * day)
    // An entry that was strong long ago has faded to nothing.
    table.entries["old-strong"] = AffinityEntry(
        value: 0.9, confidence: 1, observations: 50, lastUpdated: now.addingTimeInterval(-100 * day)
    )
    table.entries["fresh-mild"] = AffinityEntry(
        value: 0.2, confidence: 0.7, observations: 6, lastUpdated: now
    )
    table.observe(key: "third", target: 0.1, weight: 0.5, at: now, capacity: 2)
    #expect(table.entries["old-strong"] == nil, "the faded entry must be pruned first")
    #expect(table.entries["fresh-mild"] != nil)
}

@Test("Only user-origin completions teach at full strength")
func completionGatedOnOrigin() {
    let userEvent = ListeningEvent.completed(item: track(), origin: .user)
    let userSignals = BehaviorSignalExtractor.signals(for: userEvent)
    let userTrackSignal = userSignals.first { $0.scope == .track && $0.reason == "completed" }
    #expect(userTrackSignal?.target == 1, "a chosen completion teaches the track at full strength")
    #expect(userTrackSignal?.weight == 1)

    for origin in [ListeningEventOrigin.automatic, .queue, .system] {
        let event = ListeningEvent.completed(item: track(), origin: origin)
        #expect(
            BehaviorSignalExtractor.signals(for: event).isEmpty,
            "\(origin) completion must not teach taste"
        )
    }

    let recommended = ListeningEvent.completed(item: track(), origin: .recommendation)
    let recommendedTrack = BehaviorSignalExtractor.signals(for: recommended)
        .first { $0.scope == .track && $0.reason == "completed-recommendation" }
    #expect(recommendedTrack != nil)
    #expect((recommendedTrack?.target ?? 0) < 1, "a recommendation completion is discounted")
}

@Test("Accidental skips are recognised")
func accidentalSkipDetection() {
    let accidental = ListeningEvent.skipped(item: track(), at: 3)
    #expect(BehaviorSignalExtractor.isAccidentalSkip(accidental))

    let queueSkip = ListeningEvent.skipped(item: track(), at: 90, origin: .queue)
    #expect(BehaviorSignalExtractor.isAccidentalSkip(queueSkip))

    let genuine = ListeningEvent.skipped(item: track(), at: 90)
    #expect(!BehaviorSignalExtractor.isAccidentalSkip(genuine))
}

@Test("A start is not a play; a completion is one play")
func playCounting() async {
    let system = UserMusicLearningSystem()
    let session = UUID()
    let started = ListeningEvent(kind: .playbackStarted, item: track(), sessionID: session)
    await system.learn(from: started)
    let afterStart = await system.snapshot()
    #expect(afterStart.playCounts["t1"] == nil, "a start alone is not a play")

    let completed = ListeningEvent.completed(item: track(), sessionID: session)
    await system.learn(from: completed)
    let afterCompletion = await system.snapshot()
    #expect(afterCompletion.playCounts["t1"] == 1)

    // The same event twice never teaches twice.
    await system.learn(from: completed)
    let afterDuplicate = await system.snapshot()
    #expect(afterDuplicate.playCounts["t1"] == 1)
}

@Test("Accidental skips do not count as dislikes")
func accidentalSkipsDoNotIncrementSkipCounts() async {
    let system = UserMusicLearningSystem()
    await system.learn(from: ListeningEvent.skipped(item: track(), at: 3))
    let afterAccidental = await system.snapshot()
    #expect(afterAccidental.skipCounts["t1"] == nil)

    await system.learn(from: ListeningEvent.skipped(item: track(), at: 90))
    let afterGenuine = await system.snapshot()
    #expect(afterGenuine.skipCounts["t1"] == 1)
}

@Test("Discovery tolerance stays slow-moving per event")
func discoveryToleranceIsSlowMoving() async {
    let system = UserMusicLearningSystem()
    let before = await system.snapshot().discoveryTolerance
    await system.learn(from: ListeningEvent.completed(item: track(), origin: .user))
    let after = await system.snapshot().discoveryTolerance
    #expect(abs(after - before) < 0.05, "one event moved discoveryTolerance by \(abs(after - before))")
}

@Test("Passive completion does not move the profile")
func passiveCompletionTeachesNothing() async {
    let system = UserMusicLearningSystem()
    await system.learn(from: ListeningEvent.completed(item: track(), origin: .automatic))
    let profile = await system.snapshot()
    #expect(profile.artists.value(for: "id:artist1") == 0)
}
