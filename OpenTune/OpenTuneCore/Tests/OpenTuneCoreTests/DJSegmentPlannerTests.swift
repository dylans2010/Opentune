import Foundation
import Testing
@testable import OpenTuneCore

private func segmentSong(_ n: Int, genre: String? = nil) -> Song {
    Song(videoId: "v\(n)", title: "Song \(n)", artist: "Artist \((n - 1) % 4 + 1)", genre: genre)
}

private let segmentContext = DJSegmentPlanContext(segmentCount: 4)

@Test func segmentPlannerParsesJSONSegments() {
    let candidates = (1...20).map { segmentSong($0) }
    let raw = """
    Here you go!
    [
      {"userText": "[excited] Starting strong with your favorites.", "songs": [1, 2, 3, 4, 5, 6, 7]},
      {"userText": "[calm] Slowing it down now.", "songs": [8, 9, 10, 11, 12]}
    ]
    """
    let segments = DJSegmentPlanner.segments(fromRaw: raw, candidates: candidates, context: segmentContext)
    #expect(segments.count == 2)
    #expect(segments[0].songs.count == 7)
    #expect(segments[0].songs.first?.videoId == "v1")
    #expect(segments[0].userText.contains("Starting strong"))
    #expect(segments[1].songs.first?.videoId == "v8")
}

@Test func segmentPlannerRejectsInvalidAndDuplicateIndices() {
    let candidates = (1...12).map { segmentSong($0) }
    let raw = """
    [
      {"userText": "[happy] One set.", "songs": [1, 1, 2, 3, 99, 4, 5, -2]},
      {"userText": "[calm] Another.", "songs": [2, 6, 7, 8, 9, 10]}
    ]
    """
    let segments = DJSegmentPlanner.segments(fromRaw: raw, candidates: candidates, context: segmentContext)
    #expect(!segments.isEmpty)
    let ids = segments.flatMap { $0.songs.map(\.videoId) }
    #expect(Set(ids).count == ids.count)
    #expect(!ids.contains("v99"))
}

@Test func segmentPlannerNormalizesToFiveToTen() {
    let candidates = (1...60).map { segmentSong($0) }
    let raw = """
    [
      {"userText": "[excited] Tiny.", "songs": [1, 2]},
      {"userText": "[calm] Huge.", "songs": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17]}
    ]
    """
    let segments = DJSegmentPlanner.segments(fromRaw: raw, candidates: candidates, context: segmentContext)
    #expect(!segments.isEmpty)
    for segment in segments {
        #expect(segment.songs.count >= DJSegmentPlanner.minSongs)
        #expect(segment.songs.count <= DJSegmentPlanner.maxSongs)
    }
}

@Test func segmentPlannerFillsMissingTextWithDeterministicIntro() {
    let candidates = (1...12).map { segmentSong($0) }
    let raw = """
    [{"songs": [1, 2, 3, 4, 5, 6]}, {"userText": "", "songs": [7, 8, 9, 10, 11, 12]}]
    """
    let segments = DJSegmentPlanner.segments(fromRaw: raw, candidates: candidates, context: segmentContext)
    #expect(segments.count == 2)
    for segment in segments {
        #expect(!segment.userText.isEmpty)
        #expect(DJSegmentPlanner.hasDeliveryTag(segment.userText))
    }
}

@Test func segmentPlannerFallbackChunksCandidates() {
    let candidates = (1...32).map { segmentSong($0) }
    let segments = DJSegmentPlanner.fallback(candidates: candidates, context: segmentContext)
    #expect(segments.count == 4)
    for segment in segments {
        #expect(segment.songs.count >= DJSegmentPlanner.minSongs)
        #expect(segment.songs.count <= DJSegmentPlanner.maxSongs)
        #expect(!segment.userText.isEmpty)
    }
    let ids = segments.flatMap { $0.songs.map(\.videoId) }
    #expect(ids == candidates.map(\.videoId))
}

@Test func segmentPlannerFallbackHandlesTinyPool() {
    let segments = DJSegmentPlanner.fallback(candidates: [segmentSong(1), segmentSong(2)], context: segmentContext)
    #expect(segments.count == 1)
    #expect(segments[0].songs.count == 2)
}

@Test func segmentPlannerSizesStayWithinBounds() {
    for total in [0, 1, 4, 5, 9, 10, 11, 25, 50, 96, 120] {
        let sizes = DJSegmentPlanner.segmentSizes(total: total, desired: 10, min: 5, max: 10)
        #expect(sizes.reduce(0, +) == total)
        if total >= 5 {
            for size in sizes {
                #expect(size >= 5 && size <= 10)
            }
        }
    }
}

@Test func segmentPlannerPlainStripsTags() {
    #expect(DJSegmentPlanner.plain("[excited] Hello there") == "Hello there")
    #expect(DJSegmentPlanner.plain("[calm] Line one. [break] Line two.") == "Line one. Line two.")
    #expect(DJSegmentPlanner.plain("<whisper>quiet part</whisper> normal") == "quiet part normal")
    #expect(DJSegmentPlanner.plain("No tags here") == "No tags here")
}

@Test func segmentPlannerSanitizeAddsTagAndTrims() {
    #expect(DJSegmentPlanner.sanitizedSpeech("Hello.").hasPrefix("["))
    #expect(DJSegmentPlanner.sanitizedSpeech("[happy] Hey!").hasPrefix("[happy]"))
    let long = String(repeating: "a", count: 500)
    #expect(DJSegmentPlanner.sanitizedSpeech(long).count <= DJSegmentPlanner.maxUserTextLength)
}

@Test func segmentPlannerAcceptsAlternateKeys() {
    let candidates = (1...10).map { segmentSong($0) }
    let raw = #"[{"userText": "[warm] Alt keys.", "song_indexes": [1, 2, 3, 4, 5]}]"#
    let segments = DJSegmentPlanner.segments(fromRaw: raw, candidates: candidates, context: segmentContext)
    #expect(segments.count == 1)
    #expect(segments[0].songs.count == 5)
}

@Test func segmentPlannerListenerFactsAreDataDriven() {
    var memory = MusicMemorySnapshot()
    let now = Date()
    memory.isEnabled = true
    memory.tracks["v1"] = TrackMemory(song: segmentSong(1), plays: 30, completions: 28, firstPlayedAt: now, lastPlayedAt: now, repeats: 5)
    memory.tracks["v2"] = TrackMemory(song: segmentSong(2), plays: 10, completions: 9, firstPlayedAt: now, lastPlayedAt: now.addingTimeInterval(-60 * 86_400))
    memory.artistAffinity["artist 1"] = 2.0
    memory.artistNames["artist 1"] = "Artist 1"
    memory.genreAffinity["pop"] = 1.5
    memory.genreNames["pop"] = "Pop"
    let facts = DJSegmentPlanner.listenerFacts(memory: memory, now: now)
    #expect(!facts.isEmpty)
    #expect(facts.contains { $0.contains("repeat") })
}
