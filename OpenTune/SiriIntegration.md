# Listenify Siri integration

Everything lives in `OpenTune/Siri`. App Intents are discovered by Apple's compile-time metadata
extraction; nothing here registers tools with Siri by any other route.

## Layout

| Path | Role |
|---|---|
| `SiriManager.swift` + `SiriManager+*.swift` | Central orchestration. Every intent calls `siri.run(actionID) { … }`, which checks the `AppIntents` feature flag, refuses duplicate long-running requests, records value-free diagnostics and maps errors. Domain extensions delegate to `Player`, `Library`, `DJSession`, `MoodStationManager`, `UserMusicRecommendationManager`, `ListeningStatisticsManager`, `RadioPlaybackManager`, `AudioExperienceService`, `PlaylistGenerator` and `SearchKit`. No playback, persistence or recommendation logic is duplicated. |
| `SiriEntityResolver.swift` | Identifier → real library content. Albums and artists are keyed by normalised name; catalogue songs a query returned are kept in a bounded, persisted cache so their identifiers still resolve after a relaunch. |
| `SiriActionDescriptor.swift`, `SiriActionRegistry.swift` | The directory's metadata. Each intent carries its own `catalog` descriptor (`SiriCataloguedIntent`), whose title and description are read from the intent type. The registry is the list of those types. |
| `SiriCapabilityManager.swift` | What the app can truthfully report (counts, OS support, feature flags). It never claims Siri or Apple Intelligence is on: no public API says so. |
| `SiriDiagnosticsManager.swift` | Action identifier, outcome, error code and duration for the last 200 runs. No parameter values, names or transcripts. |
| `SiriSpotlightManager.swift` | Associates the songs and playlists `SpotlightIndexer` already indexes with their App Entities, and incrementally indexes albums and artists. |
| `SiriDonationManager.swift` | Donates in-app playlist, Liked Songs and DJ starts, and publishes the current song and playlist to `RelevantEntities` for the Now Playing context. |
| `SiriOnscreenEntities.swift` | `.siriOnscreenEntity(_:)`: Apple's onscreen entity association for Now Playing, playlist, artist, album and radio pages. |
| `SiriNavigator.swift` | Pending navigation request consumed by `RootView` and the tab's `RoutedStack`, so navigation intents work on a cold launch. |
| `ListenifyAppShortcuts.swift` | The ten App Shortcuts. |
| `Entities/`, `Enums/` | App Entities, their queries and App Enums. |
| `Schemas/` | Apple-defined schema intents. |
| `Intents/<Category>/` | Custom intents, one file per category, each ending with that category's registry list. |
| `Legacy/` | The intents and entities that have shipped since iOS 26. Their type names, parameters and identifiers are unchanged. |
| `UI/` | `SiriAppToolsView` (Settings › Siri & Apple Intelligence) and `SiriAppToolDetailView`. |

## Availability

The deployment target is iOS 26.0. Tool intents, the audio schemas and property descriptions need
iOS 27.3, so every new intent and entity is `@available(iOS 27.3, *)`. On iOS 26.0–27.2 the app
offers the 14 original intents and four App Shortcuts.

## What the system can reach

- **Apple audio schemas** (handled natively by Siri and Apple Intelligence, never tools):
  `audio.playAudio`, `audio.addToLibrary`, `audio.addToPlaylist`, `audio.createStation`,
  `audio.updateAudioAffinity`, plus `system.searchInApp`. Entities: `audio.song`, `audio.album`,
  `audio.artist`, `audio.playlist`, `audio.songCollection`, `audio.liveRadioStation`,
  `audio.algorithmicRadioStation`, `audio.warmupAudioQueueResult`.
- **Tool intents** (Siri's model can choose and fill them): 38 of the system's limit of 40.
- **App Shortcuts**: 10, the system limit.
- **Everything else** is an ordinary App Intent: available in Shortcuts and automations, not chosen
  by Siri in conversation.

Not adopted: `audio.recognizeAudio` (the app has no audio recognition) and `audio.warmupAudioQueue`
(the player starts a queue when it loads it; the result entity exists only because `playAudio`
declares the parameter). `audio.createPlaylist`, `audio.downloadAudio` and `audio.openAudioItem` are
in the toolchain's schema database but not in the public SDK interface, so they are not used.

## Rules to keep

- A new intent conforms to `SiriCataloguedIntent`, calls `siri.run(Self.catalog.id) { … }` and is
  appended to its category's list. Run `tools/validate_siri_registry.py` on the built app.
- Tools must work whenever they are called, or throw a `SiriError` that says what to do. Don't write
  search tools: make entities findable (`IndexedEntity`, or `EnumerableEntityQuery` for small sets).
- Report success only after the manager confirmed it. Downloads report "queued". DJ, mood stations
  and radio wait (bounded) for the existing manager to finish and surface its real message.
- Destructive actions call `requestConfirmation` and require an unlocked device
  (`authenticationPolicy = .requiresAuthentication`); so do reads of listening history.
- Lyric text is never returned or indexed: lyrics actions report availability and open the app.
- Renaming an intent or entity type, an enum raw value, an entity id scheme or an App Shortcut
  phrase breaks saved shortcuts. Add; don't rename.

## Verify

```sh
cd OpenTune && xcodegen generate
xcodebuild -project OpenTune.xcodeproj -scheme OpenTune -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO ARCHS=arm64
APP=<BUILT_PRODUCTS_DIR>/OpenTune.app
xcrun sirimetadataanalyzer "$APP" --format json     # Siri Integration Advisor findings
python3 tools/validate_siri_registry.py "$APP"      # registry vs. extracted metadata, limits
```

`OpenTuneSiriTests` (UI test bundle, iOS 27.3, physical device only):

- `ListenifyAppIntentTests` runs intents and entity queries out of process with AppIntentsTesting.
  No Siri involved. It creates and deletes playlists prefixed "Siri Test".
- `ListenifySiriEvaluationTests` drives real Siri with SiriEvaluations. The device must be unlocked,
  with Siri and Apple Intelligence on, and someone must enter the passcode for Automation Mode.

Compiling the tests, a clean analyzer run and the registry check do not show that Siri routes a
spoken request correctly. Only a graded evaluation run or a real request does.

## Analyzer findings kept on purpose

The analyzer reports `SMA701` suggestions (a tool resembles a system schema) and no errors or
warnings. They are kept because the tools do something the schema does not: playing a collection,
a mood, recommendations, top songs or radio by genre rather than a named item; playing a song
inside one playlist; reading state; creating playlists (`audio.createPlaylist` is not public).
Their descriptions state the difference. Nothing is suppressed.
