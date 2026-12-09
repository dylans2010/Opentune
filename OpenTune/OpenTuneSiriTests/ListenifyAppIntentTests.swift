import AppIntentsTesting
import XCTest

/// Runs Listenify's App Intents and entity queries programmatically, out of process, against the
/// installed app. No Siri is involved: these check that each action does what it reports.
///
/// The tests use the library that is on the device. Anything they create is named with a unique
/// "Siri Test" prefix and deleted again in the same test.
final class ListenifyAppIntentTests: XCTestCase {
    let definitions = IntentDefinitions(bundleIdentifier: "com.opentune.ios")

    var playlistEntity: AppEntityDefinition { definitions.entities["ListenifyPlaylist"] }
    var songEntity: AppEntityDefinition { definitions.entities["ListenifySong"] }

    private func uniqueName(_ label: String) -> String {
        "Siri Test \(label) \(UUID().uuidString.prefix(8))"
    }

    private static func deletePlaylists(named name: String, in definitions: IntentDefinitions) async {
        guard let matches = try? await definitions.entities["ListenifyPlaylist"].entities(matching: name) else { return }
        for playlist in matches where (try? playlist.title.as(String.self)) == name {
            _ = try? await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: playlist).run()
        }
    }

    /// Removes anything a failed test left behind.
    private func cleanUp(_ names: String...) {
        let definitions = definitions
        addTeardownBlock {
            for name in names { await Self.deletePlaylists(named: name, in: definitions) }
        }
    }

    // MARK: Read-only actions

    func testPlaybackStatusReturnsNowPlaying() async throws {
        let result = try await definitions.intents["GetListenifyPlaybackIntent"].makeIntent().run()
        let upNext: Int = try result.value.upNextCount
        XCTAssertGreaterThanOrEqual(upNext, 0)
    }

    func testSleepTimerStatusIsText() async throws {
        let result = try await definitions.intents["GetListenifySleepTimerIntent"].makeIntent().run()
        let text: String = try result.value
        XCTAssertFalse(text.isEmpty)
    }

    func testAudioStatusAndFeatureStatusAreText() async throws {
        let audio: String = try await definitions.intents["GetListenifyAudioStatusIntent"].makeIntent().run().value
        XCTAssertFalse(audio.isEmpty)
        let features: String = try await definitions.intents["GetListenifyFeatureStatusIntent"].makeIntent().run().value
        XCTAssertFalse(features.isEmpty)
    }

    func testDownloadStatusCountsAreConsistent() async throws {
        let result = try await definitions.intents["GetListenifyDownloadStatusIntent"].makeIntent().run()
        let downloaded: Int = try result.value.downloadedCount
        let progress: Int = try result.value.progressPercent
        XCTAssertGreaterThanOrEqual(downloaded, 0)
        XCTAssertTrue((0...100).contains(progress))
    }

    func testListeningSummaryNeverInventsNumbers() async throws {
        let period = definitions.enums["ListenifyPeriod"].makeCase("allTime")
        let result = try await definitions.intents["GetListenifyListeningSummaryIntent"].makeIntent(period: period).run()
        let plays: Int = try result.value.plays
        let minutes: Int = try result.value.listeningMinutes
        XCTAssertGreaterThanOrEqual(plays, 0)
        XCTAssertGreaterThanOrEqual(minutes, 0)
        if plays == 0 { XCTAssertEqual(minutes, 0, "No plays must mean no listening time") }
    }

    func testNegativeSleepTimerIsRejected() async {
        do {
            _ = try await definitions.intents["SetSleepTimerIntent"].makeIntent(minutes: -5).run()
            XCTFail("A negative sleep timer must be rejected")
        } catch {
            // Expected: SiriError.invalidMinutes.
        }
    }

    // MARK: Playback controls

    func testRepeatModeRoundTrip() async throws {
        let before = try await definitions.intents["GetListenifyPlaybackIntent"].makeIntent().run()
        let original: AnyAppEnum = try before.value.repeatMode
        let repeatMode = definitions.enums["ListenifyRepeatMode"]

        let set = try await definitions.intents["SetListenifyRepeatModeIntent"].makeIntent(mode: repeatMode.makeCase("one")).run()
        let applied: AnyAppEnum = try set.value
        XCTAssertEqual(applied.rawValue, "one")
        let after = try await definitions.intents["GetListenifyPlaybackIntent"].makeIntent().run()
        let reported: AnyAppEnum = try after.value.repeatMode
        XCTAssertEqual(reported.rawValue, "one", "The player must report the mode the intent set")

        _ = try await definitions.intents["SetListenifyRepeatModeIntent"].makeIntent(mode: repeatMode.makeCase(original.rawValue)).run()
    }

    func testSeekMovesWithinTheSongOrExplainsWhyNot() async throws {
        let seekMode = definitions.enums["ListenifySeekMode"]
        do {
            let forward = try await definitions.intents["SeekListenifyPlaybackIntent"]
                .makeIntent(mode: seekMode.makeCase("forward"), seconds: 10.0).run()
            let position: Double = try forward.value
            XCTAssertGreaterThanOrEqual(position, 0)
            _ = try await definitions.intents["SeekListenifyPlaybackIntent"]
                .makeIntent(mode: seekMode.makeCase("backward"), seconds: 10.0).run()
        } catch {
            // Nothing is loaded: the intent must fail rather than report a position.
            let status = try await definitions.intents["GetListenifyPlaybackIntent"].makeIntent().run()
            let remaining: Double = try status.value.remainingSeconds
            XCTAssertEqual(remaining, 0, "Seek may only fail when no song is loaded")
        }
    }

    func testSeekBeyondTheSongIsRejected() async {
        let seekMode = definitions.enums["ListenifySeekMode"]
        do {
            _ = try await definitions.intents["SeekListenifyPlaybackIntent"]
                .makeIntent(mode: seekMode.makeCase("to"), seconds: -30.0).run()
            XCTFail("A negative position must be rejected")
        } catch {
            // Expected: SiriError.invalidPosition or nothingPlaying.
        }
    }

    func testCancellingTheSleepTimerLeavesItOff() async throws {
        _ = try await definitions.intents["SetSleepTimerIntent"].makeIntent(minutes: 0).run()
        let text: String = try await definitions.intents["GetListenifySleepTimerIntent"].makeIntent().run().value
        XCTAssertTrue(text.localizedCaseInsensitiveContains("off") || text.localizedCaseInsensitiveContains("end of the current song"))
    }

    // MARK: Playlist persistence

    func testPlaylistLifecycleCreateRenameDuplicateDelete() async throws {
        let name = uniqueName("Lifecycle")
        let renamed = name + " Renamed"
        cleanUp(name, renamed, renamed + " Copy")

        let created = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()
        XCTAssertEqual(try created.value.title, name)
        let count: Int = try created.value.songCount
        XCTAssertEqual(count, 0)

        // Persisted: the query sees it under its identifier.
        let found = try await playlistEntity.entities(matching: name)
        XCTAssertEqual(found.count, 1)

        let afterRename = try await definitions.intents["RenameListenifyPlaylistIntent"]
            .makeIntent(playlist: created.value, name: renamed).run()
        XCTAssertEqual(try afterRename.value.title, renamed)
        // A renamed playlist resolves under its new name and no longer under the old one.
        let oldName = try await playlistEntity.entities(matching: name).filter { (try? $0.title.as(String.self)) == name }
        XCTAssertTrue(oldName.isEmpty)

        let copy = try await definitions.intents["DuplicateListenifyPlaylistIntent"]
            .makeIntent(playlist: afterRename.value, name: renamed + " Copy").run()
        XCTAssertEqual(try copy.value.title, renamed + " Copy")

        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: copy.value).run()
        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: afterRename.value).run()
        let remaining = try await playlistEntity.entities(matching: renamed)
        XCTAssertTrue(remaining.isEmpty, "Deleted playlists must not resolve")
    }

    func testDuplicatePlaylistNamesStayDistinct() async throws {
        let name = uniqueName("Twin")
        cleanUp(name)

        let first = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()
        let second = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()
        let matches = try await playlistEntity.entities(matching: name)
        XCTAssertEqual(matches.count, 2, "Both playlists with the same name must be offered for disambiguation")

        // Deleting one leaves the other.
        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: first.value).run()
        let afterDelete = try await playlistEntity.entities(matching: name)
        XCTAssertEqual(afterDelete.count, 1)
        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: second.value).run()
    }

    func testDeletedPlaylistFailsInsteadOfActing() async throws {
        let name = uniqueName("Gone")
        cleanUp(name)
        let created = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()
        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: created.value).run()
        do {
            _ = try await definitions.intents["RenameListenifyPlaylistIntent"]
                .makeIntent(playlist: created.value, name: name + " Again").run()
            XCTFail("Renaming a deleted playlist must fail")
        } catch {
            // Expected: SiriError.playlistMissing.
        }
    }

    func testEmptyPlaylistNameIsRejected() async {
        do {
            _ = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: "   ").run()
            XCTFail("A blank playlist name must be rejected")
        } catch {
            // Expected: SiriError.invalidName.
        }
    }

    // MARK: Playlist-scoped song playback

    func testSongOutsidePlaylistIsNeverSubstituted() async throws {
        let songs = try await songEntity.suggestedEntities()
        let song = try XCTUnwrap(songs.first, "This test needs at least one song in the library")
        let name = uniqueName("Empty")
        cleanUp(name)
        let playlist = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()
        do {
            _ = try await definitions.intents["PlayListenifySongInPlaylistIntent"]
                .makeIntent(song: song, playlist: playlist.value).run()
            XCTFail("Playing a song that is not in the playlist must fail")
        } catch {
            // Expected: SiriError.emptyPlaylist / songNotInPlaylist.
        }
        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: playlist.value).run()
    }

    func testAddingSongToPlaylistPersistsAndDoesNotDuplicate() async throws {
        let songs = try await songEntity.suggestedEntities()
        let song = try XCTUnwrap(songs.first, "This test needs at least one song in the library")
        let name = uniqueName("Add")
        cleanUp(name)
        let playlist = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()

        let added = try await definitions.intents["AddSongsToListenifyPlaylistIntent"]
            .makeIntent(songs: [song], playlist: playlist.value).run()
        let countAfterFirst: Int = try added.value.songCount
        XCTAssertEqual(countAfterFirst, 1)

        let again = try await definitions.intents["AddSongsToListenifyPlaylistIntent"]
            .makeIntent(songs: [song], playlist: playlist.value).run()
        let countAfterSecond: Int = try again.value.songCount
        XCTAssertEqual(countAfterSecond, 1, "Adding the same song twice must not duplicate it")

        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: again.value).run()
    }

    // MARK: Spotlight

    @MainActor
    func testLibrarySongsAndPlaylistsAreFindableInSpotlight() async throws {
        // Indexing starts a few seconds after the app reaches the foreground.
        XCUIApplication(bundleIdentifier: "com.opentune.ios").launch()
        let name = uniqueName("Spotlight")
        cleanUp(name)
        let created = try await definitions.intents["CreateListenifyPlaylistIntent"].makeIntent(name: name).run()
        try await Task.sleep(for: .seconds(12))

        let playlists = try await playlistEntity.spotlightQuery(name)
        XCTAssertEqual(playlists.count, 1, "A new playlist must reach Spotlight as an App Entity")

        if let song = try await songEntity.suggestedEntities().first {
            let title = try song.title.as(String.self)
            let songs = try await songEntity.spotlightQuery(title)
            XCTAssertFalse(songs.isEmpty, "Library songs must be findable in Spotlight as App Entities")
        }

        _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: created.value).run()
        try await Task.sleep(for: .seconds(6))
        let afterDelete = try await playlistEntity.spotlightQuery(name)
        XCTAssertTrue(afterDelete.isEmpty, "A deleted playlist must leave Spotlight")
    }

    // MARK: Entity queries

    func testSongQueryReturnsBoundedResults() async throws {
        let suggested = try await songEntity.suggestedEntities()
        XCTAssertLessThanOrEqual(suggested.count, 30)
        guard let first = suggested.first else { return }
        let title = try first.title.as(String.self)
        let matches = try await songEntity.entities(matching: title)
        XCTAssertLessThanOrEqual(matches.count, 25)
        XCTAssertEqual(try matches.first?.title.as(String.self).lowercased(), title.lowercased(), "An exact title match must come first")
    }
}
