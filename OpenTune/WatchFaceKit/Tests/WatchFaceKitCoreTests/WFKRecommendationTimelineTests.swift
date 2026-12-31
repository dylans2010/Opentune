import XCTest
import WatchFaceKitCore

final class WFKRecommendationTimelineTests: XCTestCase {
    private func sampleSnapshot() -> WFKSharedSnapshot {
        WFKSharedSnapshot(
            featureEnabled: true,
            privacy: .showDetails,
            playback: WFKPlaybackSnapshotData(
                title: "Midnight City",
                artist: "M83",
                album: "Hurry Up, We're Dreaming",
                artworkID: "art-1",
                isPlaying: true,
                position: 74,
                duration: 243,
                capturedAt: Date(timeIntervalSince1970: 1_800_000_000),
                isAvailableOffline: true
            ),
            library: WFKLibrarySnapshotData(
                songCount: 128,
                playlistCount: 9,
                favoriteCount: 42,
                downloadedCount: 36,
                recentlyPlayedTitle: "Midnight City",
                recentlyAddedTitle: "New Gold",
                favoritePlaylistName: "Night Drive",
                lastSyncAt: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            statistics: WFKStatisticsSnapshotData(
                listenedMinutes: 4820,
                songsPlayed: 1340,
                currentStreakDays: 6,
                topArtist: "M83",
                topSongTitle: "Midnight City",
                topSongArtist: "M83",
                listenedTodayMinutes: 48,
                playsToday: 14,
                dailyMinutes: [20, 35, 42, 15, 60, 48, 48],
                updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        )
    }

    func testComplicationCatalogHasTwentyNineLaunchOnlyTypes() {
        XCTAssertEqual(WFKComplicationKind.allCases.count, 29)
        XCTAssertEqual(Set(WFKComplicationKind.allCases.map(\.rawValue)).count, 29)
        for category in WFKComplicationCategory.allCases {
            XCTAssertFalse(WFKComplicationKind.all(in: category).isEmpty, category.rawValue)
        }
        for kind in WFKComplicationKind.allCases {
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertFalse(kind.shortTitle.isEmpty)
            XCTAssertFalse(kind.symbol.isEmpty)
            XCTAssertFalse(kind.supportedFamilies.isEmpty)
            XCTAssertFalse(kind.isInteractive, "\(kind.rawValue) must not pretend to be interactive")
            XCTAssertTrue(kind.deepLinkURL.absoluteString.hasPrefix("listenify://watch/"), kind.rawValue)
            XCTAssertEqual(kind.deepLinkURL, kind.destination.deepLinkURL)
        }
    }

    func testNowPlayingContentAndProgress() {
        let snapshot = sampleSnapshot()
        let content = WFKTimelinePlanner.content(for: .nowPlaying, snapshot: snapshot)
        XCTAssertEqual(content.title, "Midnight City")
        XCTAssertEqual(content.subtitle, "M83")
        XCTAssertEqual(content.header, "NOW PLAYING")
        XCTAssertEqual(content.deepLinkURLString, "listenify://watch/now-playing")
        XCTAssertFalse(content.isRedacted)
        XCTAssertTrue(content.hasData)
        XCTAssertEqual(content.progress ?? -1, 74.0 / 243.0, accuracy: 0.0001)

        // No playback yet: friendly fallbacks, never an invented song.
        let empty = WFKSharedSnapshot(featureEnabled: true, privacy: .showDetails)
        let emptyContent = WFKTimelinePlanner.content(for: .nowPlaying, snapshot: empty)
        XCTAssertFalse(emptyContent.hasData)
        XCTAssertEqual(emptyContent.title, "Nothing Playing")
        XCTAssertNil(emptyContent.progress)
    }

    func testPrivacyRedactionAndArtworkHandling() {
        let snapshot = sampleSnapshot()

        let detailsAlbum = WFKTimelinePlanner.content(for: .albumArtwork, snapshot: snapshot)
        XCTAssertTrue(detailsAlbum.hasData)
        XCTAssertEqual(detailsAlbum.artworkFileName, WFKSharedArtwork.currentArtworkFileName)

        var initialsSnapshot = snapshot
        initialsSnapshot.privacy = .initialsOnly
        let initials = WFKTimelinePlanner.content(for: .nowPlaying, snapshot: initialsSnapshot)
        XCTAssertEqual(initials.title, "MC")
        XCTAssertEqual(initials.subtitle, "M")
        XCTAssertTrue(initials.isRedacted)
        let albumInitials = WFKTimelinePlanner.content(for: .albumArtwork, snapshot: initialsSnapshot)
        XCTAssertNil(albumInitials.artworkFileName, "Artwork must not leak when details are redacted")

        var hiddenSnapshot = snapshot
        hiddenSnapshot.privacy = .hidden
        let hidden = WFKTimelinePlanner.content(for: .nowPlaying, snapshot: hiddenSnapshot)
        XCTAssertEqual(hidden.title, "Listenify")
        XCTAssertFalse(hidden.title.contains("Midnight"))
        XCTAssertFalse(hidden.subtitle.contains("M83"))
        XCTAssertTrue(hidden.isRedacted)
        let hiddenAlbum = WFKTimelinePlanner.content(for: .albumArtwork, snapshot: hiddenSnapshot)
        XCTAssertNil(hiddenAlbum.artworkFileName)
        let hiddenTopSong = WFKTimelinePlanner.content(for: .topSong, snapshot: hiddenSnapshot)
        XCTAssertEqual(hiddenTopSong.title, "Listenify")
        XCTAssertFalse(hiddenTopSong.title.contains("Midnight"))
    }

    func testStatisticsAndLibraryContent() {
        let snapshot = sampleSnapshot()
        let time = WFKTimelinePlanner.content(for: .listeningTime, snapshot: snapshot)
        XCTAssertEqual(time.title, "80h 20m")
        XCTAssertEqual(time.subtitle, "total listening time")
        XCTAssertTrue(time.hasData)
        XCTAssertEqual(time.deepLinkURLString, "listenify://watch/watch-face-statistics")

        let favorites = WFKTimelinePlanner.content(for: .favorites, snapshot: snapshot)
        XCTAssertEqual(favorites.title, "42")
        XCTAssertEqual(favorites.deepLinkURLString, "listenify://watch/watch-face-favorites")

        let offline = WFKTimelinePlanner.content(for: .offlineLibrary, snapshot: snapshot)
        XCTAssertEqual(offline.title, "Ready")
        XCTAssertEqual(offline.subtitle, "36 songs offline")
        XCTAssertTrue(offline.hasData)

        let downloaded = WFKTimelinePlanner.content(for: .downloadedMusic, snapshot: snapshot)
        XCTAssertEqual(downloaded.title, "36")
        XCTAssertEqual(downloaded.deepLinkURLString, "listenify://watch/downloads")

        let daily = WFKTimelinePlanner.content(for: .dailyListeningActivity, snapshot: snapshot)
        XCTAssertEqual(daily.title, "48 min")
        XCTAssertEqual(daily.subtitle, "14 plays today")
        XCTAssertNotNil(daily.progress)

        let statsOnly = WFKSharedSnapshot(featureEnabled: true, statistics: WFKStatisticsSnapshotData(listenedMinutes: 120))
        XCTAssertEqual(WFKTimelinePlanner.content(for: .listeningTime, snapshot: statsOnly).title, "2h")
        let noStats = WFKSharedSnapshot(featureEnabled: true)
        XCTAssertFalse(WFKTimelinePlanner.content(for: .listeningTime, snapshot: noStats).hasData)
    }

    func testTimelinePlanRespectsMinimumRefreshInterval() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = sampleSnapshot()
        let plan = WFKTimelinePlanner.plan(for: .nowPlaying, snapshot: snapshot, now: now)
        XCTAssertEqual(plan.entries.count, 1)
        XCTAssertEqual(plan.entries.first?.content.kind, .nowPlaying)
        XCTAssertEqual(plan.entries.first?.date, now)
        let interval = plan.refreshDate.timeIntervalSince(now)
        XCTAssertGreaterThanOrEqual(interval, WFKTimelinePlanner.minimumRefreshInterval - 1)
        XCTAssertLessThanOrEqual(interval, WFKTimelinePlanner.maximumRefreshInterval + 1)

        let short = WFKTimelinePlanner.refreshDate(for: .nowPlaying, now: now, interval: 5)
        XCTAssertEqual(short.timeIntervalSince(now), WFKTimelinePlanner.minimumRefreshInterval + WFKTimelinePlanner.maximumRefreshInterval - WFKTimelinePlanner.maximumRefreshInterval, accuracy: 2)
        let huge = WFKTimelinePlanner.refreshDate(for: .nowPlaying, now: now, interval: 24 * 60 * 60)
        XCTAssertEqual(huge.timeIntervalSince(now), WFKTimelinePlanner.maximumRefreshInterval, accuracy: 1)

        let placeholder = WFKTimelinePlanner.placeholder(for: .topArtist)
        XCTAssertFalse(placeholder.hasData)
        XCTAssertEqual(placeholder.kind, .topArtist)
        XCTAssertTrue(placeholder.title.isEmpty == false)
        let placeholderPlan = WFKTimelinePlanner.placeholderPlan(for: .topArtist, now: now)
        XCTAssertTrue(placeholderPlan.entries.first?.isPlaceholder == true)
        XCTAssertGreaterThanOrEqual(placeholderPlan.refreshDate.timeIntervalSince(now), WFKTimelinePlanner.minimumRefreshInterval)
    }

    func testSnapshotSignatureAndReloadCoalescing() {
        var first = WFKSharedSnapshot(featureEnabled: true)
        let second = first
        XCTAssertEqual(WFKTimelinePlanner.snapshotSignature(first), WFKTimelinePlanner.snapshotSignature(second))

        first.playback = WFKPlaybackSnapshotData(title: "Song", artist: "Artist", isPlaying: true)
        XCTAssertNotEqual(WFKTimelinePlanner.snapshotSignature(first), WFKTimelinePlanner.snapshotSignature(second))

        var hidden = first
        hidden.privacy = .hidden
        XCTAssertNotEqual(WFKTimelinePlanner.snapshotSignature(first), WFKTimelinePlanner.snapshotSignature(hidden))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(WFKTimelinePlanner.shouldReload(previous: second, new: first, lastReloadAt: nil, now: now))
        XCTAssertFalse(WFKTimelinePlanner.shouldReload(previous: first, new: first, lastReloadAt: nil, now: now), "Unchanged content must not reload")
        XCTAssertFalse(WFKTimelinePlanner.shouldReload(previous: second, new: first, lastReloadAt: now.addingTimeInterval(-10), now: now), "Reloads are coalesced inside the gap")
        XCTAssertTrue(WFKTimelinePlanner.shouldReload(previous: second, new: first, lastReloadAt: now.addingTimeInterval(-WFKTimelinePlanner.minimumReloadGap - 1), now: now))
    }

    func testRecommendationsAreDeterministicUniqueAndCompatible() throws {
        let watch = WFKDeviceProfile(name: "Watch", modelIdentifier: "Watch5,9", watchOSVersion: "10.2", isPaired: true)
        let input = WFKRecommendationInput(
            favoriteArtists: [WFKRecommendationArtist(id: "a1", name: "M83", artworkID: "art-1", score: 10)],
            favoritePlaylists: [WFKRecommendationPlaylist(id: "p1", name: "Night Drive", score: 5)],
            savedFaces: [WFKSavedFaceSummary(templateID: "com.listenify.face.artwork", artworkID: "art-1", templateCategory: .artwork)],
            listenedMinutes: 420,
            device: watch
        )
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = WFKRecommendationEngine.recommendations(input: input, templates: WFKPresetCatalog.all, limit: 6, now: now)
        let second = WFKRecommendationEngine.recommendations(input: input, templates: WFKPresetCatalog.all, limit: 6, now: now)
        XCTAssertFalse(first.isEmpty)
        XCTAssertLessThanOrEqual(first.count, 6)
        XCTAssertEqual(first.map(\.id), second.map(\.id), "Recommendations must be deterministic for the same input")
        XCTAssertEqual(Set(first.map(\.templateID)).count, first.count, "Each template appears at most once")
        XCTAssertEqual(Set(first.map(\.id)).count, first.count)
        for rec in first {
            let template = try XCTUnwrap(WFKPresetCatalog.template(id: rec.templateID))
            XCTAssertFalse(rec.title.isEmpty)
            XCTAssertFalse(rec.reason.isEmpty)
            XCTAssertEqual(rec.category, template.category)
            XCTAssertGreaterThanOrEqual(rec.suggestedStyle.palette.textContrastRatio, WFKValidationEngine.minimumTextContrast - 0.01)
            XCTAssertGreaterThanOrEqual(rec.suggestedStyle.palette.primaryContrastRatio, WFKValidationEngine.minimumAccentContrast - 0.01)
            XCTAssertTrue(WFKCompatibilityEngine.evaluate(template: template, device: watch).isCompatible)
        }

        // No device and empty input still yields usable Listenify picks.
        let generic = WFKRecommendationEngine.recommendations(input: .empty, templates: WFKPresetCatalog.all, limit: 4, now: now)
        XCTAssertFalse(generic.isEmpty)
        XCTAssertLessThanOrEqual(generic.count, 4)
        XCTAssertEqual(Set(generic.map(\.templateID)).count, generic.count)

        // An old watch filters out templates it cannot render.
        let oldWatch = WFKDeviceProfile(modelIdentifier: "Watch5,9", watchOSVersion: "8.7", isPaired: true)
        var oldInput = input
        oldInput.device = oldWatch
        let oldRecommendations = WFKRecommendationEngine.recommendations(input: oldInput, templates: WFKPresetCatalog.all, limit: 6, now: now)
        XCTAssertTrue(oldRecommendations.isEmpty)
    }
}
