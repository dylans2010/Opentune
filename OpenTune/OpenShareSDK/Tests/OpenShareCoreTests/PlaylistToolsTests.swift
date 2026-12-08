import Foundation
import Testing
@testable import OpenShareCore

struct PlaylistToolsTests {
    func track(_ title: String, _ artist: String, ms: Int64? = 200_000, date: String? = nil, explicit: Bool? = nil, isrc: String? = nil, position: Int = 0) -> OpenShareTrack {
        OpenShareTrack(id: UUID().uuidString, title: title, artists: [OpenShareArtist(name: artist)], durationMs: ms, isrc: isrc,
                       releaseDate: date, isExplicit: explicit, position: position)
    }

    var playlist: OpenSharePlaylist {
        OpenSharePlaylist(title: "Mix", source: OpenShareSource(provider: .web), tracks: [
            track("Dreams", "Fleetwood Mac", ms: 257_000, date: "1977-02-04", isrc: "USWB10002233"),
            track("Kiss", "Prince", ms: 226_000, date: "1986-02-05", explicit: false),
            track("Dreams", "Fleetwood Mac", ms: 257_000, date: "1977-02-04", isrc: "USWB10002233"),
            track("Dreams (Live)", "Fleetwood Mac", ms: 290_000, date: "1997-08-19"),
            track("Bad Guy", "Billie Eilish", ms: 194_000, date: "2019-03-29", explicit: true),
            track("Untimed", "Unknown", ms: nil),
        ]).renumbered()
    }

    @Test func duplicatesKeepVersionsApart() {
        let groups = OpenShareDuplicateFinder.groups(in: playlist.tracks)
        #expect(groups.count == 1)
        #expect(groups[0].tracks.count == 2)
        let cleaned = OpenShareDuplicateFinder.removingDuplicates(from: playlist.tracks)
        #expect(cleaned.count == 5)
        #expect(cleaned.contains { $0.title == "Dreams (Live)" })
        #expect(cleaned.map(\.position) == Array(0..<5))
    }

    @Test func insightsCountOnlyWhatIsThere() {
        let insights = OpenSharePlaylistInsights(playlist: playlist)
        #expect(insights.trackCount == 6)
        #expect(insights.tracksWithDuration == 5)
        #expect(insights.uniqueArtists == 4)
        #expect(insights.topArtists.first?.name == "Fleetwood Mac")
        #expect(insights.decades.map(\.decade) == [1970, 1980, 1990, 2010])
        #expect(insights.explicitCount == 1)
        #expect(insights.versionCounts["live"] == 1)
        #expect(insights.duplicateGroups == 1)
        #expect(insights.longest?.title == "Dreams (Live)")
    }

    @Test func filterRules() {
        var filter = OpenShareTrackFilter()
        filter.explicitness = .cleanOnly
        filter.excludedVersions = [.live]
        filter.maximumDurationSeconds = 240
        let result = filter.apply(playlist.tracks)
        #expect(result.kept.map(\.title) == ["Kiss", "Untimed"])
        #expect(result.removed.count == 4)
        #expect(OpenShareTrackFilter().isEmpty)
    }

    @Test func sortsAreStableAndMissingKeysGoLast() {
        let byDuration = OpenSharePlaylistOrder.durationShortest.apply(playlist.tracks)
        #expect(byDuration.first?.title == "Bad Guy")
        #expect(byDuration.last?.title == "Untimed")
        let newest = OpenSharePlaylistOrder.releaseNewest.apply(playlist.tracks)
        #expect(newest.first?.title == "Bad Guy")
        let tracks = playlist.tracks
        let a = OpenSharePlaylistOrder.shuffled.apply(tracks, seed: 7).map(\.id)
        let b = OpenSharePlaylistOrder.shuffled.apply(tracks, seed: 7).map(\.id)
        #expect(a == b)
        #expect(Set(a) == Set(tracks.map(\.id)))
    }

    @Test func splitsCoverEverySongOnce() {
        let bySize = OpenSharePlaylistSplit.everyCount(4).apply(to: playlist)
        #expect(bySize.map(\.tracks.count) == [4, 2])
        let byArtist = OpenSharePlaylistSplit.byArtist.apply(to: playlist)
        #expect(byArtist.count == 4)
        #expect(byArtist.reduce(0) { $0 + $1.tracks.count } == 6)
        let byTime = OpenSharePlaylistSplit.byDurationMinutes(8).apply(to: playlist)
        #expect(byTime.reduce(0) { $0 + $1.tracks.count } == 6)
        #expect(OpenSharePlaylistSplit.byDecade.apply(to: playlist).contains { $0.title.hasSuffix("Undated") })
    }

    @Test func comparisonFindsSharedAndVariants() {
        let left = [track("Dreams", "Fleetwood Mac", isrc: "USWB10002233"), track("Kiss", "Prince"), track("Hey Ya!", "Outkast")]
        let right = [track("Dreams", "Fleetwood Mac", isrc: "USWB10002233"), track("Kiss (Live)", "Prince"), track("Roses", "Outkast")]
        let comparison = OpenSharePlaylistComparison(left: left, right: right)
        #expect(comparison.sharedCount == 1)
        #expect(comparison.onlyLeft.map(\.title) == ["Kiss", "Hey Ya!"])
        #expect(comparison.onlyRight.count == 2)
        #expect(comparison.overlap > 0.3 && comparison.overlap < 0.34)
    }

    @Test func tracklistRoundTrip() throws {
        let text = OpenShareTracklist.write(playlist, style: .numbered, includeHeader: false)
        #expect(text.hasPrefix("1. Fleetwood Mac – Dreams"))
        let read = try OpenShareTracklist.read("1. Fleetwood Mac - Dreams (4:17)\n2. Prince - Kiss\n\n• Robyn – Dancing On My Own")
        #expect(read.playlist.tracks.count == 3)
        #expect(read.playlist.tracks.contains { $0.title == "Dreams" && $0.durationMs == 257_000 })
        #expect(throws: OpenShareError.self) { try OpenShareTracklist.read("   ") }
        #expect(OpenShareTracklist.formatDuration(3_723_000) == "1:02:03")
    }

    @Test func statisticsComeFromHistory() throws {
        let json = """
        [{"id":"a","completedAt":"2026-01-05T10:00:00Z","outcome":"completed","sourceProvider":"spotify","totalTracks":10,"transferredTracks":9,"failedTracks":1,"skippedTracks":0,"hasDocument":true},
         {"id":"b","completedAt":"2026-02-05T10:00:00Z","outcome":"completed","sourceProvider":"deezer","totalTracks":20,"transferredTracks":20,"failedTracks":0,"skippedTracks":0,"hasDocument":true}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let history = try decoder.decode([OpenShareHistoryEntry].self, from: Data(json.utf8))
        let statistics = OpenShareTransferStatistics(history: history, calendar: Calendar(identifier: .gregorian))
        #expect(statistics.transfers == 2)
        #expect(statistics.songsTransferred == 29)
        #expect(statistics.providers.first?.provider == .deezer)
        #expect(statistics.months.count == 2)
        #expect(abs((statistics.matchRate ?? 0) - 29.0 / 30.0) < 1e-9)
        #expect(statistics.largest?.id == "b")
    }

    @Test func savedLinksPersistAndDeduplicate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OpenShareSavedLinkStore(storage: OpenShareStorage(rootDirectory: root))
        let url = URL(string: "https://tidal.com/browse/playlist/1?utm_source=a")!
        try await store.save(OpenShareSavedLink(url: url, provider: .tidal))
        try await store.save(OpenShareSavedLink(url: URL(string: "https://tidal.com/browse/playlist/1")!, title: "Named"))
        let reopened = OpenShareSavedLinkStore(storage: OpenShareStorage(rootDirectory: root))
        let links = await reopened.all()
        #expect(links.count == 1)
        #expect(links[0].title == "Named")
        #expect(links[0].url.absoluteString == "https://tidal.com/browse/playlist/1")
        try await reopened.markTransferred(url: url)
        #expect(await reopened.all().first?.lastTransferredAt != nil)
        try await reopened.remove(ids: [links[0].id])
        #expect(await reopened.all().isEmpty)
    }
}
