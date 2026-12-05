import Testing
@testable import OpenTuneCore

@Test func automaticRepeatPolicySuppressesWrapAtQueueEndForRecommended() {
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .all, atQueueEnd: true) == .off)
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .all, atQueueEnd: false) == .all)
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .off, atQueueEnd: true) == .off)
    // Repeat One is always honoured even at queue end.
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .one, atQueueEnd: true) == .one)
    #expect(AfterPlaylistMode.recommended.automaticRepeatMode(from: .one, atQueueEnd: false) == .one)
    // Repeat Playlist preserves Repeat All at queue end.
    #expect(AfterPlaylistMode.repeatPlaylist.automaticRepeatMode(from: .all, atQueueEnd: true) == .all)
    #expect(AfterPlaylistMode.repeatPlaylist.automaticRepeatMode(from: .one, atQueueEnd: true) == .one)
}

@Test func recommendationExtensionPolicyAtQueueEnd() {
    // Recommended mode extends at queue end for both .off and .all, but not .one or when autoplay is off.
    #expect(AfterPlaylistMode.recommended.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .off, atQueueEnd: true, hasLivePlaylistRun: true
    ))
    #expect(AfterPlaylistMode.recommended.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .all, atQueueEnd: true, hasLivePlaylistRun: true
    ))
    #expect(!AfterPlaylistMode.recommended.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .one, atQueueEnd: true, hasLivePlaylistRun: true
    ))
    #expect(!AfterPlaylistMode.recommended.shouldExtendWithRecommendations(
        autoplay: false, repeatMode: .all, atQueueEnd: true, hasLivePlaylistRun: true
    ))
    #expect(!AfterPlaylistMode.recommended.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .all, atQueueEnd: false, hasLivePlaylistRun: true
    ))

    // Repeat Playlist mode does not fetch recommendations while a live playlist run exists,
    // but falls back to recommendations when there is no playlist run (e.g. single song).
    #expect(!AfterPlaylistMode.repeatPlaylist.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .off, atQueueEnd: true, hasLivePlaylistRun: true
    ))
    #expect(!AfterPlaylistMode.repeatPlaylist.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .all, atQueueEnd: true, hasLivePlaylistRun: true
    ))
    #expect(AfterPlaylistMode.repeatPlaylist.shouldExtendWithRecommendations(
        autoplay: true, repeatMode: .off, atQueueEnd: true, hasLivePlaylistRun: false
    ))
}

@Test func plannersNeverWrapToIndexZeroWhenRecommendedModeSuppressesRepeatAll() {
    let effectiveRepeat = AfterPlaylistMode.recommended.automaticRepeatMode(from: .all, atQueueEnd: true)

    let crossfade = CrossfadePlanner.plan(.init(
        crossfadeDuration: 8,
        pipelineSupportsCrossfade: true,
        repeatMode: effectiveRepeat,
        sleepAtSongEnd: false,
        alreadyCrossfading: false,
        isPlaying: true,
        duration: 180,
        position: 175,
        index: 4,
        queueCount: 5
    ))
    #expect(crossfade == nil)

    let gapless = GaplessPlanner.targetIndex(
        enabled: true,
        crossfadeDuration: 0,
        repeatMode: effectiveRepeat,
        sleepAtSongEnd: false,
        currentIsLocal: true,
        nextIsLocal: { _ in true },
        index: 4,
        queueCount: 5,
        duration: 180,
        position: 175
    )
    #expect(gapless == nil)

    var queue = QueueState(songs: (0..<5).map { Song(videoId: "v\($0)", title: "Song \($0)", artist: "Artist", durationText: "3:00") }, start: 4)
    let wrappedAtEnd = queue.advance(repeatMode: effectiveRepeat)
    #expect(!wrappedAtEnd)
    #expect(queue.index == 4)

    // Once recommended songs are appended, advancing with .off moves to index 5 (never 0).
    let added = queue.appendAutoplay([Song(videoId: "rec1", title: "Rec 1", artist: "Artist", durationText: "3:00")])
    #expect(added == 1)
    let advancedToRecommended = queue.advance(repeatMode: .off)
    #expect(advancedToRecommended)
    #expect(queue.index == 5)
    #expect(queue.current?.videoId == "rec1")
}
