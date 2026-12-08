# Listenify integration

This document describes how the Listenify app hosts Audio Experience. It matches the code in
`OpenTune/project.yml`, `OpenTune/CloudShared/FeatureFlags.swift`,
`OpenTune/CloudShared/FeatureFlagsList.plist`, `OpenTune/OpenTune/AudioExperience/AudioExperienceService.swift`,
`OpenTune/OpenTune/Views/AppearanceView.swift` and `OpenTune/OpenTune/Views/PlayerView.swift`.

## 1. Package wiring

`project.yml` declares the local package once and adds both products to the iOS and macOS app
targets:

```yaml
packages:
  AudioExperienceKit:
    path: AudioExperienceKit

targets:
  Listenify:
    dependencies:
      - package: AudioExperienceKit
        product: AudioExperienceKit
      - package: AudioExperienceKit
        product: AudioExperienceUI
```

Generate the project after any change:

```sh
cd OpenTune
xcodegen generate
```

## 2. Feature flag

The flag key is `com.OpenTune.AudioExperienceService.isEnabled`. Its entry in
`CloudShared/FeatureFlagsList.plist` is:

```xml
<key>com.OpenTune.AudioExperienceService.isEnabled</key>
<dict>
    <key>DevelopmentPhase</key>
    <string>Internal</string>
    <key>IsEnabled</key>
    <true/>
    <key>SupportedPlatform</key>
    <string>Both</string>
</dict>
```

The typed constant lives in `CloudShared/FeatureFlags.swift`:

```swift
static let audioExperienceService = "com.OpenTune.AudioExperienceService.isEnabled"
```

Everything is gated through `FeatureFlags.isEnabled(FeatureFlags.audioExperienceService)`. The SDK is
not initialised, the settings row is hidden and the badge never evaluates when the flag is off.

## 3. Service lifecycle

`AudioExperienceService` is a `@MainActor` `ObservableObject` singleton:

- `start()` is called from `OpenTuneApp.init` inside a main-actor task;
- it returns immediately when the flag is disabled;
- it creates `Application Support/OpenTune/AudioExperience`, builds the configuration store, then
  calls `AudioExperience.initialize(configuration:hostBridge:storageRoot:)` exactly once;
- it publishes capabilities, storage report, scheduler counts and per-track optimization states;
- it forwards SDK callbacks through `AudioExperienceHostBridge` (`signalPathDidChange`,
  `optimizationStateDidChange`).

`settingsModel` is an `AudioExperienceSettingsModel` owned by the service. Its
`onConfigurationChanged` closure applies the new `AEConfiguration` to the live SDK; its diagnostics,
cache-clear, pause/resume/retry and analysis closures call real facade methods, not placeholders.

## 4. Settings surface

- `SettingsDestination` gains `case audioExperience` (additive `Hashable` enum change).
- `AppearanceView` adds a row inside the existing audio section:
  `NavigationLink(value: SettingsDestination.audioExperience)` with the label
  **Audio Experience** and the `waveform.and.mic` symbol, gated by the feature flag.
- `SettingsDestinationView` routes the case to `AudioExperienceSettingsScreen`, which hosts
  `AudioExperienceSettingsView(model:)`.
- The route itself is registered once at the root of `RoutedStack` in `Views/Components.swift` via
  `.navigationDestination(for: SettingsDestination.self)`. No `NavigationLink(destination:)` and no
  link inside a `Menu` is used.

## 5. Now Playing badge

`PlayerView` places `AudioExperienceBadge(song:)` under the track title:

- the badge renders only when `AESupportedLabelGate.isVisible(state)` is true;
- the only visible text is **Listenify Optimized**;
- tapping opens `AESignalPathSheet` with the live `AESignalPathReport` and the measured analysis
  summary;
- `.task(id: song.videoId)` analyses and optimizes the downloaded file once per track, guarded by an
  in-flight set;
- `NowPlayingSnapshot.current` is updated from the player so the settings page can refresh analysis
  without holding a player reference.

Tracks without a local file, or without a verified profile, render no badge. There is no
placeholder badge.

## 6. Storage

The service owns one root:

```
Application Support/OpenTune/AudioExperience/
  configuration.json
  Library.sqlite
  Blobs/
  MixPresets/
  Diagnostics/
```

The SDK creates a single persistence store and scheduler on that root. Do not create a second store
on the same files.

## 7. Verification

```sh
cd OpenTune/AudioExperienceKit && swift build && swift test

cd OpenTune
xcodegen generate
xcodebuild -project OpenTune.xcodeproj -scheme OpenTune \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  build CODE_SIGNING_ALLOWED=NO ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO
```

The macOS scheme (`OpenTuneMac`) uses the same packages and the same service.

## 8. Removing the integration

Disable the flag first. The package wiring, the settings case, the service and the badge are
otherwise independent; removing them does not change stored user data outside the Audio Experience
storage root. Do not delete the storage root automatically: it contains profiles the user may have
generated.
