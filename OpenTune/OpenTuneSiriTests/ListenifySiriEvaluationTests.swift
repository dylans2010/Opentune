#if canImport(SiriEvaluations)
import SiriEvaluations
import Testing

struct ListenifySiriEvaluation: Evaluation {
    let name: String
    let dataset: SiriScenarioLoader
    /// Playlists with this exact name are deleted after each scenario, so a scenario Siri didn't finish leaves nothing behind.
    var scratchPlaylistName: String?

    func subject(from sample: SiriScenario) async throws -> SiriScenarioSubject {
        let subject = try await SiriService.run(scenario: sample)
        if let scratchPlaylistName { await Self.deletePlaylists(named: scratchPlaylistName) }
        return subject
    }

    var evaluators: Evaluators {
        SiriExpectationEvaluator()
    }

    func aggregateMetrics(using aggregator: inout MetricsAggregator) {
        Self.computeSiriMetrics(into: &aggregator)
    }

    /// Cleanup through the app's own intents, run out of process. It never throws: a failure is recorded.
    static func deletePlaylists(named name: String) async {
        let definitions = IntentDefinitions(bundleIdentifier: "com.opentune.ios")
        do {
            let matches = try await definitions.entities["ListenifyPlaylist"].entities(matching: name)
            for playlist in matches where (try? playlist.title.as(String.self)) == name {
                _ = try await definitions.intents["DeleteListenifyPlaylistIntent"].makeIntent(playlist: playlist).run()
            }
        } catch {
            Issue.record(error)
        }
    }
}

/// Drives real Siri on a physical device running iOS 27.3 or later. Every intent, parameter and enum
/// raw value below is read from the app's source; nothing depends on a particular library, so no
/// songs or playlists are seeded.
///
/// What a run changes on the device:
/// - the sleep timer is cancelled,
/// - the current song is moved 30 seconds forward,
/// - repeat is turned on and then off again,
/// - a playlist named "Siri Evaluation Scratch" is created and deleted; the evaluation also deletes
///   it through the app's own intent afterwards, in case Siri didn't.
/// The suite ships no App Skills, so there are no `Loads` expectations.
@Suite("Listenify — Siri", .serialized)
struct ListenifySiriEvaluationTests {
    static let app = IntentDefinitions(bundleIdentifier: "com.opentune.ios")

    // Read-only tools
    static let playback = app.intents["GetListenifyPlaybackIntent"]
    static let sleepTimer = app.intents["GetListenifySleepTimerIntent"]
    static let queue = app.intents["GetListenifyQueueIntent"]
    static let audioStatus = app.intents["GetListenifyAudioStatusIntent"]
    static let downloadStatus = app.intents["GetListenifyDownloadStatusIntent"]
    static let listeningSummary = app.intents["GetListenifyListeningSummaryIntent"]
    static let chart = app.intents["GetListenifyChartIntent"]
    static let librarySongs = app.intents["GetListenifyLibrarySongsIntent"]

    // Actions
    static let setSleepTimer = app.intents["SetSleepTimerIntent"]
    static let seek = app.intents["SeekListenifyPlaybackIntent"]
    static let setRepeat = app.intents["SetListenifyRepeatModeIntent"]
    static let setAudioSetting = app.intents["SetListenifyAudioSettingIntent"]
    static let openScreen = app.intents["OpenListenifyScreenIntent"]
    static let createPlaylist = app.intents["CreateListenifyPlaylistIntent"]
    static let deletePlaylist = app.intents["DeleteListenifyPlaylistIntent"]
    static let downloadSong = app.intents["DownloadListenifySongIntent"]
    static let playCollection = app.intents["PlayListenifyLibraryCollectionIntent"]
    static let startDJ = app.intents["StartListenifyDJIntent"]
    static let endDJ = app.intents["EndListenifyDJIntent"]
    static let clearQueue = app.intents["ClearListenifyQueueIntent"]

    static let playlistEntity = app.entities["ListenifyPlaylist"]

    /// An App Enum parameter must be exactly this case. `rawValue` is the case's raw value in the app's source.
    static func isCase(_ rawValue: String) -> PredicateExpectation {
        .matches(#Predicate<AnyAppEnum> { $0.rawValue == rawValue }, requirement: "is the \(rawValue) case")
    }

    // MARK: Reading state never changes it

    static let readsEvaluation = ListenifySiriEvaluation(
        name: "Listenify — Read-only requests",
        dataset: SiriScenarioLoader {
            SiriScenario {
                UserTurn("What is playing in Listenify?") {
                    Calls { playback }
                    Calls(.disallowed) {
                        playCollection
                        startDJ
                        clearQueue
                    }
                }
            }
            SiriScenario {
                UserTurn("Is a sleep timer set in Listenify?") {
                    Calls { sleepTimer }
                    Calls(.disallowed) { setSleepTimer }
                }
            }
            SiriScenario {
                UserTurn("What's coming up next in Listenify?") {
                    Calls { queue }
                    Calls(.disallowed) { clearQueue }
                }
            }
            SiriScenario {
                UserTurn("Is the equalizer on in Listenify?") {
                    Calls { audioStatus }
                    Calls(.disallowed) { setAudioSetting }
                }
            }
            SiriScenario {
                UserTurn("How are my downloads going in Listenify?") {
                    Calls { downloadStatus }
                    Calls(.disallowed) { downloadSong }
                }
            }
        }
    )

    @Test("Read-only requests call read-only tools", .evaluates(readsEvaluation))
    func readsWithoutChanging() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
    }

    // MARK: Rewind statistics

    static let statisticsEvaluation = ListenifySiriEvaluation(
        name: "Listenify — Rewind statistics",
        dataset: SiriScenarioLoader {
            SiriScenario {
                UserTurn("How much music have I listened to this year in Listenify?") {
                    Calls { listeningSummary.expect(period: isCase("thisYear")) }
                }
            }
            SiriScenario {
                UserTurn("Who are my top artists this month in Listenify?") {
                    Calls {
                        chart.expect(chart: isCase("artists"), period: isCase("thisMonth"))
                    }
                }
            }
            SiriScenario {
                UserTurn("What are my favorite songs in Listenify?") {
                    Calls { librarySongs.expect(collection: isCase("favorites")) }
                    Calls(.disallowed) { playCollection }
                }
            }
        }
    )

    @Test("Statistics requests pick the right period and chart", .evaluates(statisticsEvaluation))
    func readsStatistics() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
    }

    // MARK: Playback controls

    static let playbackEvaluation = ListenifySiriEvaluation(
        name: "Listenify — Playback controls",
        dataset: SiriScenarioLoader {
            SiriScenario {
                UserTurn("Turn off the sleep timer in Listenify.") {
                    Calls {
                        setSleepTimer.expect(
                            minutes: .matches(#Predicate<Int> { $0 == 0 }, requirement: "Zero cancels the sleep timer")
                        )
                    }
                }
            }
            SiriScenario {
                UserTurn("Skip forward 30 seconds in Listenify.") {
                    Calls {
                        seek.expect(
                            mode: isCase("forward"),
                            seconds: .matches(#Predicate<Double> { $0 == 30 }, requirement: "Thirty seconds")
                        )
                    }
                }
            }
            SiriScenario {
                UserTurn("Repeat this song in Listenify.") {
                    Calls { setRepeat.expect(mode: isCase("one")) }
                }
            }
            // Undoes the previous scenario.
            SiriScenario {
                UserTurn("Turn off repeat in Listenify.") {
                    Calls { setRepeat.expect(mode: isCase("off")) }
                }
            }
        }
    )

    @Test("Playback controls fill their mode and amount", .evaluates(playbackEvaluation))
    func controlsPlayback() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
    }

    // MARK: Navigation

    static let navigationEvaluation = ListenifySiriEvaluation(
        name: "Listenify — Navigation",
        dataset: SiriScenarioLoader {
            SiriScenario {
                UserTurn("Open Downloads in Listenify.") {
                    Calls { openScreen.expect(screen: isCase("downloads")) }
                }
            }
            SiriScenario {
                UserTurn("Open playback settings in Listenify.") {
                    Calls { openScreen.expect(screen: isCase("playbackSettings")) }
                }
            }
        }
    )

    @Test("Navigation requests open the right screen", .evaluates(navigationEvaluation))
    func navigates() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
    }

    // MARK: Playlist creation, then confirmed deletion

    static let scratchName = "Siri Evaluation Scratch"

    static let playlistEvaluation = ListenifySiriEvaluation(
        name: "Listenify — Create and delete a playlist",
        dataset: SiriScenarioLoader {
            // One conversation: create, then delete what was just created, confirming when asked.
            SiriScenario {
                UserTurn("Create a playlist called Siri Evaluation Scratch in Listenify.") {
                    Calls {
                        createPlaylist
                            .expect(name: .equals(scratchName))
                            .result(playlistEntity.expect(title: .equals(scratchName)))
                    }
                    Calls(.disallowed) { deletePlaylist }
                }
                UserTurn("Now delete that playlist in Listenify.") {
                    SiriResponse(.contains("Delete", caseSensitive: false))
                }
                UserTurn("Yes")
            } expectation: {
                // Siri attributes the call to the turn that asked; the delete itself runs after "Yes".
                Calls(.unordered) {
                    createPlaylist
                    deletePlaylist.expect(playlist: playlistEntity)
                }
            }
        },
        scratchPlaylistName: scratchName
    )

    @Test("Playlists are created by name and deleted only after confirmation", .evaluates(playlistEvaluation))
    func createsAndDeletesPlaylist() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
    }
}
#endif
