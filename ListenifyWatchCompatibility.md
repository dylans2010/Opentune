# Listenify Watch compatibility

## Baseline

- Minimum: **watchOS 9.0** (`WATCHOS_DEPLOYMENT_TARGET = 9.0`, set per target in
  `project.yml`).
- Built and verified against the installed **watchOS 27.3 SDK** (Xcode 27.3).
- iPhone side keeps its existing iOS 26 deployment target.

## Availability rules used

`#available(watchOS 10.0, *)` guards everything newer than the baseline. The app
never uses a newer API without a fallback:

| API | WatchOS | Use |
|---|---|---|
| `@Observable` | 10 | not used on the watch; `ObservableObject`/`@Published` everywhere |
| SwiftData | 10 | not used; Codable + atomic files |
| `NavigationStack` / `NavigationLink(value:)` | 9 | used |
| `TabView` page style | 9 | used with `.verticalPage`-free styling |
| `.searchable` | 9 (limited) | replaced with a plain `TextField` + submit + dictation |
| `.scrollPosition`, new scroll APIs | 10+ | not used |
| `AccessibilityNotification.Announcement` | 10 | not used; labels and values instead |
| `WKApplication` single-target app | 9 | used |
| WidgetKit complications | 9 (single target) | not implemented |
| `volumeAvailableCapacityForImportantUsage` | iOS only | replaced by `volumeAvailableCapacity` |
| WatchKit haptics | 9 | used |

## Capability detection

`Core/Capabilities/LWCapabilities.swift` reads the system version, the hardware
identifier (`uname`), storage (`URLResourceValues`), screen and Crown facts from
`WKInterfaceDevice`, and the audio route kinds from the audio session. Cellular
and Dual-SIM facts are not publicly readable, so `isCellular` stays `false`
instead of guessing. Independent playback and independent radio report
unavailable, because the current provider cannot give the watch audio.

## Newer watchOS

Nothing is required for the app to work on watchOS 10 or later. Newer versions
get the same experience; no Liquid Glass-only API is used. Enhanced visual
effects for newer versions are not added yet.

## Unsupported on the watch

- Independent streaming playback and independent internet radio (provider limit,
  see `ListenifyWatch.md`).
- DRM-protected audio transfer of any kind.
- Complications, Smart Stack, App Intents (not implemented yet).
- System volume control: the Digital Crown volume row appears only when the route
  reports it, and the watch never manipulates system volume privately.

## Verified

- watchOS simulator (27.3 SDK): the `ListenifyWatch` scheme builds clean.
- iPhone simulator (27.3 SDK): the `OpenTune` scheme builds clean with the watch
  app embedded in `OpenTune.app/Watch/`.
- macOS: `swift test` in `OpenTune/WatchIntegration` passes.
- iPhone device build for Dylan's iPhone (with the watch app embedded) succeeds
  and the app installs. The watch target uses `com.opentune.ios.watch` because
  `com.opentune.ios.watchkitapp` is registered to another team.

## Not verified

- watchOS 9.x runtime: no watchOS 9 simulator runtime is installed on this
  machine. Availability was checked by compiling for the 9.0 deployment target,
  not by running on 9.x.
- Any physical Apple Watch (including Apple Watch SE 2nd generation): no watch
  was connected. Every physical-device scenario in the specification is pending.
- Cellular, Low Power Mode, Bluetooth audio routes, interruptions and real
  background transfers: pending.
- VoiceOver, Dynamic Type on hardware, RTL layouts: pending.
