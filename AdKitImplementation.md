# Listenify AdKit Implementation

AdKit is a modular, protocol-oriented advertising framework for Listenify, delivered as a local Swift 6 package at `OpenTune/AdKit` and integrated into the iOS app. All advertisement decisions, provider access, frequency control, eligibility, privacy, analytics, playback coordination and debugging are owned by AdKit. Google Mobile Ads is isolated behind one provider adapter and never imported by the rest of Listenify.

For the step-by-step completion guide (Google setup, remaining code work, go-live order and reference links), see [OpenTune/AdKit/Docs/Internal.md](OpenTune/AdKit/Docs/Internal.md).

> **Verification status:** This repository was prepared and audited in a Linux environment that has no `swift`, `xcodebuild` or `xcodegen` toolchain. The Swift package and app changes have **not** been compiled or executed, and Apple-platform tests have **not** been run. An independent static audit drove fixes for the macOS presentation API, an optional UMP presenter, a timeout race, remote string-flag reactivity and validation, unknown-content eligibility, audio restoration, preload frequency checks, debug simulation handling, privacy text, and debug/release test guards. Only non-Swift checks were executed: Python `plistlib` validation, a string/comment-aware delimiter and `#if`/`#endif` balance scan, and static API cross-checks. See [Testing results](#testing-results) and [Remaining production requirements](#remaining-production-requirements).

## 1. Package architecture

- Package: `AdKit` (library product `AdKit`), `swift-tools-version: 6.2`, `.swiftLanguageMode(.v6)`, strict concurrency.
- All package types use the `AK` prefix.
- Platforms declared in `Package.swift`: iOS 26, macOS 14, tvOS 18, watchOS 11, visionOS 2.
- Dependency: `https://github.com/googleads/swift-package-manager-google-mobile-ads.git`, `from: "13.13.0"`, product `GoogleMobileAds` conditioned with `.when(platforms: [.iOS])`.
- The AdKit target defines `DEBUG` in `.debug` configuration (`.define("DEBUG", .when(configuration: .debug))`) so the DEBUG-only management controller, mock provider and override store exist in debug builds and are excluded from release builds.

Source layout (`OpenTune/AdKit/Sources/AdKit`):

| Area | Files and main types |
| --- | --- |
| Core | `AKAdType.swift` (`AKAdType`, `AKAdPlacement`, `AKAdEnvironment`, `AKAdCreative`, `AKAdError`), `AKAdModels.swift` (`AKAdRequest`, `AKAdRequestContext`, `AKAdResponse`, `AKAdEligibilityContext`, `AKAdEligibilityDecision`, `AKAdSuppressionReason`, `AKAdContentSource`, `AKAdSubscriptionStatus`, `AKAdConsentStatus`, `AKAdTrackingStatus`, provider preference), `AKAdConfiguration.swift` (`AKAdConfiguration`, `AKAdFeatureFlags`/`AKFeatureFlagSnapshot`, `AKAdFrequencyPreset`, `AKAdFrequencyRules`, `AKAdFrequencyConfiguration`, `AKAdUnitIdentifiers`, `AKAdPrivacyConfiguration`), `AKAdProvider.swift` (`AKAdProvider`, `AKAdProviderCapabilities`, `AKAdProviderStatus`, `AKAdProviderRegistry`, `AKAdProviderConfiguration`, `AKAdProviderReportedEvent`), `AKAdEngine.swift` (actor: scheduling, delivery, analytics, provider orchestration), `AKAdManager.swift` (`@MainActor @Observable` public facade). |
| Scheduling and delivery | `AKAdScheduler.swift`, `AKAdFrequencyController.swift`, `AKAdEligibilityManager.swift`, `AKAdDeliveryCoordinator.swift`, `AKAdPreloadManager.swift`, `AKAdQueueManager.swift`, `AKAdSessionManager.swift` (with `AKAdCooldownManager`), `AKAdFallbackManager.swift`. |
| Providers | `AKGoogleAdMobProvider.swift` (only file importing `GoogleMobileAds`/`UserMessagingPlatform`), `AKListenifyAdProvider.swift` (`AKListenifyAdProvider`, `AKListenifyCampaignService` protocol, `AKListenifyRemoteCampaignService`, `AKListenifyCampaign` and campaign models, `AKCustomAdProvider`), `AKMockAdProvider.swift` (DEBUG-only). |
| Playback | `AKAdPlaybackModels.swift` (`AKAdPlaybackSession`, `AKAdPlaybackEligibility`, `AKAdPlaybackEligibilityContext`, `AKAdPlaybackHost`, `AKAdHostPlaybackSnapshot`, `AKAudioAdPlaying`, `AKAdPlaybackEvent`), `AKAdAudioSessionManager.swift`, `AKAdNowPlayingManager.swift`, `AKAudioAdPlayer.swift`, `AKAdPlaybackCoordinator.swift`. |
| Privacy and analytics | `AKAdConsentManager.swift`, `AKAdTrackingManager.swift`, `AKAdPrivacyManager.swift`; `AKAdAnalyticsManager.swift` (with `AKAdImpressionTracker`, `AKAdClickTracker`), `AKAdPerformanceMonitor.swift`, `AKAdDiagnosticsManager.swift`. |
| UI | `AKAdDisclosureView.swift` (with `AKAdLoadingView`, `AKAdInformationView`), `AKNativeAdView.swift` (with `AKSponsoredCardView`, `AKSponsoredPlaylistView`), `AKBannerAdView.swift`, `AKAudioAdView.swift`, `AKRewardedAdView.swift` (with `AKInterstitialAdView`), `AKAdPresentationCoordinator.swift` (with `AKAdPresentationHostModifier` / `.akAdPresentationHost()`). |
| Debug (DEBUG only) | `AKAdDebugConfiguration.swift` (overrides, dedicated store, test actions, `AKAdManagementSnapshot`, `AKAdTestOutcome`), `AKShowsAdsOnAppManangeController.swift` (UIKit controller). |
| Tests | `OpenTune/AdKit/Tests/AdKitTests/TestSupport.swift`, `FrequencyAndEligibilityTests.swift`, `EngineAndProviderTests.swift`, `PlaybackAndDebugTests.swift`. |

## 2. Public APIs

- `AKAdManager.shared` — main-actor observable facade used by the app and debug UI: `configure(baseConfiguration:featureFlags:hostEligibilityContext:)`, `applyFeatureFlags(_:)`, `updateHostEligibilityContext(_:)`, `isEnabled`, `isAdTypeEnabled(_:)`, `requestAd(placement:type:)`, `preloadAd(...)`, `schedulePreload(...)`, `noteSongPlayed()`, `session()`, `statistics()`, `nextEligibleDelay(...)`, `refreshConsent(from:)`, `presentPrivacyOptionsForm(from:)`, `selectProvider(_:)`, `cancelAllPendingAds()`, `exportDiagnostics()`, presentation event methods, and `debug*` methods used by the controller.
- `AKAdEngine` — actor behind the manager. Pipeline: kill switch → eligibility (licensing, subscription, placement, provider capability, consent, privacy, frequency preset) → provider availability → frequency rules → cooldown → preloaded queue (non-debug) → provider delivery with fallback and retry suppression → analytics/statistics.
- `AKAdPlaybackCoordinator.shared` — coordinates audio advertisement playback with a host (`AKAdPlaybackHost`): suspend host playback, activate audio session, play ad via `AKAudioAdPlayer`, publish lock-screen metadata through `AKAdNowPlayingManager`, handle interruptions/timeouts/skips, restore host state and republish music metadata.
- UI components are SwiftUI views in AdKit; full-screen ads use `AKAdPresentationCoordinator` and the `.akAdPresentationHost()` modifier.
- Provider services: `AKListenifyAdProvider` accepts an `AKListenifyCampaignService` (`AKListenifyRemoteCampaignService` when `listenifyAdsEndpoint` is configured) for campaign retrieval/reporting, and a host-supplied consent status through `updateConsentStatus(_:)` or a `consentSource` closure. `AKCustomAdProvider` accepts a closure-based loader. No advertiser dashboard or backend was deployed.

## 3. Provider integration

- Unified `AKAdProvider` protocol: identifier, display name, capabilities, status/initialization, configuration validation, availability, `load(_:)`, cancellation, impression/click reporting and cache clearing. Consent refresh is a separate optional protocol, `AKAdConsentHandling`; provider-specific rendering and full-screen presentation stay behind the provider adapter.
- Built-in providers: `AKGoogleAdMobProvider` (`google.admob`), `AKListenifyAdProvider` (`listenify.ads`), `AKCustomAdProvider` (`custom`), `AKMockAdProvider` (`mock`, DEBUG only), and built-in "No Provider" (`none`).
- `AKAdProviderRegistry` tracks registration, availability, capabilities and preferences. Switching providers through the debug screen or `AKAdManager.selectProvider(_:)` reconfigures without restarting the app.
- Automatic preference tries candidates in priority order (Google AdMob on iOS when valid, Listenify Ads when configured, custom when configured, mock in DEBUG only as fallback for tests), uses `AKAdFallbackManager` to suppress repeated failing providers, and falls back gracefully. With no usable provider, requests throw `.providerUnavailable` and the app continues normally.

## 4. Google AdMob configuration

- SDK added through SPM in `OpenTune/project.yml` (`AdKit: path: AdKit`) and the app target dependency `- package: AdKit`.
- `AKGoogleAdMobProvider` is the only adapter using Google APIs: `MobileAds.shared.start()`, `BannerView`, `NativeAd`/`NativeAdView`/`NativeAdLoader`, `RewardedAd`, `InterstitialAd`, `FullScreenContentDelegate`, `NativeAdDelegate`, and `UserMessagingPlatform` (`ConsentInformation`, `ConsentForm`, `RequestParameters`) for consent.
- Google initialization is lazy on first use when the provider is configured/valid; requests are non-personalized (`allowPersonalizedAds = false`, `extras`/`Request` non-personalized flag), request cancellation/deduplication is handled in AdKit delivery, native/banner assets are bounded and deallocated, and provider errors are mapped to `AKAdError` without interrupting music playback.
- Test mode is explicit (`configuration.testMode`). Debug builds use only Google's official test identifiers. Release builds take identifiers only from build settings/Info.plist and fail closed if missing; no production IDs are invented.

Official test identifiers used in Debug build settings (from Google's official test ads documentation):

| Key | Debug value |
| --- | --- |
| `ADKIT_ADMOB_APP_ID` → `GADApplicationIdentifier` | `ca-app-pub-3940256099942544~1458002511` |
| `ADKIT_ADMOB_NATIVE_UNIT_ID` → `ADKITAdMobNativeUnitID` | `ca-app-pub-3940256099942544/3986624511` |
| `ADKIT_ADMOB_BANNER_UNIT_ID` → `ADKITAdMobBannerUnitID` | `ca-app-pub-3940256099942544/2435281174` |
| `ADKIT_ADMOB_REWARDED_UNIT_ID` → `ADKITAdMobRewardedUnitID` | `ca-app-pub-3940256099942544/1712485313` |
| `ADKIT_ADMOB_INTERSTITIAL_UNIT_ID` → `ADKITAdMobInterstitialUnitID` | `ca-app-pub-3940256099942544/4411468910` |

Release build settings set the same `ADKIT_ADMOB_*` keys to empty strings; release advertising therefore stays invalid/unavailable until real values are supplied in build configuration.

## 5. Required Info.plist entries

`OpenTune/OpenTune/Info.plist` and the generated Info properties in `OpenTune/project.yml` include:

- `GADApplicationIdentifier` = `$(ADKIT_ADMOB_APP_ID)`
- `ADKITAdMobNativeUnitID`, `ADKITAdMobBannerUnitID`, `ADKITAdMobRewardedUnitID`, `ADKITAdMobInterstitialUnitID` = `$(ADKIT_ADMOB_*_UNIT_ID)`
- `NSUserTrackingUsageDescription` explaining that tracking permission is requested only if a chosen advertising provider requires it; ATT is never requested automatically.
- `SKAdNetworkItems` with 50 Google-published SKAdNetwork identifiers from the official AdMob iOS quick-start page (starting with `cstr6suwn9.skadnetwork`).
- No additional entitlements were added.

`OpenTune/project.yml` is the source of truth; `OpenTune.xcodeproj/project.pbxproj` was **not** regenerated because `xcodegen` is unavailable here.

## 6. Advertisement formats and placements

Supported `AKAdType` values: native, banner, audio, video, rewarded, sponsored playlist, sponsored recommendation, interstitial, first-party promotional, custom campaign. Each has independent feature flag/toggle, placement allowance, frequency rules, eligibility and provider capability checks. Unsupported formats fail gracefully (return/throw without affecting playback or navigation).

App placements wired through `AdKitPlacementSlot` (renders nothing until an eligible ad is loaded; clears on disable/config change):

| Surface | Placement | Format |
| --- | --- | --- |
| Home (`HomeView`) | `.home` | native |
| Home recommendations (`HomeView`) | `.recommendations` | sponsored recommendation |
| Search empty state (`SearchEmptyStateView`) | `.search` | banner |
| Search discovery (`SearchEmptyStateView`) | `.discovery` | sponsored playlist |
| Local playlist browsing (`LibraryViews`) | `.playlistBrowsing` | banner |
| Artist browsing (`BrowseViews`) | `.artistBrowsing` | native |
| Album browsing (`BrowseViews`) | `.albumBrowsing` | banner |
| Track boundary (`Player.advanceAfterTrackEnd`) | `.playbackTransition` | audio (eligibility-gated, currently fail-closed) |

`.sponsoredContent` exists for a dedicated sponsored surface when one is added. Prohibited placements (`.lyrics`, `.playerControls`, `.authentication`, `.permissionDialog`, `.errorRecovery`, `.carPlay`) are rejected by `AKAdPlacement`/eligibility, and the UI does not place ads over lyrics, player controls, auth, permissions or error recovery. Native and sponsored views carry visible "Ad"/"Sponsored" disclosure. CarPlay scenes are detected by the bridge and audio ads are not started; no ads are added to CarPlay interfaces.

## 7. Frequency presets

`AKAdFrequencyPreset`: Disabled (0%), Minimal (10%), Low (25%), Balanced (50%), High (75%), Maximum (100%), Custom. Presets map to `AKAdFrequencyRules` (minimum time between ads, songs between audio ads, max ads per session/hour/day, native spacing, sponsored spacing, probability, launch grace period, cooldown, consecutive ad limit, per-placement limits). Rules are configurable (`AKAdFrequencyRules`, `AKAdFrequencyConfiguration`), not permanently hardcoded. The slider in the debug UI sets aggressiveness/intensity and displays the effective rules. Maximum never bypasses consent, licensing or provider restrictions.

## 8. Debug controller (`AKShowsAdsOnAppManangeController`)

- Exact class name `AKShowsAdsOnAppManangeController`, a `UIViewController`, file wrapped in `#if DEBUG && canImport(UIKit)` with inner `#if os(iOS)`.
- Pure UIKit UI: `UICollectionView` with `UICollectionViewCompositionalLayout.list`, diffable data source, custom `UICollectionViewListCell` subclasses, `UISwitch`, `UISlider`, `UISegmentedControl`, `UIMenu`, `UIAlertController`, `UIActivityViewController`, and a `UIHostingController` preview using AdKit SwiftUI views.
- Navigation title: "Advertisement Management". Sections:
  - A — Advertisement Controls (8 switches: global, native, banner, audio, video, rewarded, sponsored content, interstitial). Changes propagate immediately; disabling cancels pending requests, clears opportunities, dismisses visible ads and stops an active audio ad via the playback coordinator/host restoration.
  - B — Advertisement Frequency (preset menu, 0–100% slider, live value, effective rules, Custom rule controls for interval, songs between audio ads, max/session, max/hour, max/day, probability, native spacing, cooldown).
  - C — Advertisement Provider (Automatic, Google AdMob, Listenify Ads, Custom Provider, Mock Provider, No Provider; shows active provider, initialization status, SDK availability, test status, config validity, supported formats, last error; switching applies without restart).
  - D — Advertisement Statistics (requested, loaded, displayed, completed, clicked, skipped, blocked, loading failures, fill rate, average load duration, time since last ad, time until next eligible ad, songs since last audio ad, session count, effective frequency, current placement; calculated from real AdKit events, "Unavailable" when absent).
  - E — Advertisement Testing (test native/banner/rewarded/interstitial, play mock audio ad, simulate sponsored playlist, simulate loading failure/provider unavailability/network failure/timeout, reset cooldown, clear queue, clear cache, reset statistics). Test loads exclusively use the mock provider or official test units; simulation is one-shot and reset before loads.
  - F — Eligibility & Privacy (subscription eligibility, playback provider/content source, monetization eligibility, tracking status, consent status, ad eligibility status, suppression reason, remote flag status, debug override status).
  - G — Configuration Management (restore defaults, reset debug overrides, export diagnostics, refresh configuration).
- Debug overrides persist separately from production config: `UserDefaults(suiteName: "com.Listenify.AdKit.Debug")`, key `com.Listenify.AdKit.Debug.overrides.v1`. Kill switch is never cleared by overrides.
- App integration: `DebugAdManagementEntry.swift` (`#if DEBUG`) provides `AKAdvertisementManagementRepresentable: UIViewControllerRepresentable` wrapping `UINavigationController(rootViewController: AKShowsAdsOnAppManangeController())`; `AppearanceView` shows a `#if DEBUG` Developer section button "Advertisement Management" with `.sheet` presentation. Release builds contain none of the controller, entry, mock provider or override store.

## 9. Remote feature flags

Added to `OpenTune/CloudShared/FeatureFlags.swift` (constants and `runtimeReactiveFlags`) and `OpenTune/CloudShared/FeatureFlagsList.plist` (all disabled by default, Production, Both):

- `com.Listenify.AdKit.isEnabled`
- `com.Listenify.AdKit.nativeAds.isEnabled`
- `com.Listenify.AdKit.bannerAds.isEnabled`
- `com.Listenify.AdKit.audioAds.isEnabled`
- `com.Listenify.AdKit.videoAds.isEnabled`
- `com.Listenify.AdKit.rewardedAds.isEnabled`
- `com.Listenify.AdKit.sponsoredContent.isEnabled`
- `com.Listenify.AdKit.interstitialAds.isEnabled`
- `com.Listenify.AdKit.emergencyKillSwitch.isEnabled` (takes precedence over all other settings)
- `com.Listenify.AdKit.frequency` = `disabled` (top-level string; decoded as `AKAdFrequencyPreset`)
- `com.Listenify.AdKit.provider` = `automatic` (top-level string; decoded as `AKAdProviderPreference`)

`AdKitListenifyBridge` observes `.featureFlagsDidChange` and re-applies flags without restart. Production advertising is off by default. The single server source of truth is `OpenTune/CloudShared/FeatureFlagsList.plist`, served from GitHub `main` at `https://raw.githubusercontent.com/dylans2010/Opentune/main/OpenTune/CloudShared/FeatureFlagsList.plist`. The local file contains the new keys, but the GitHub copy changes only after this file is committed and pushed.

`FeatureFlagsRuntime.remoteRegistryCoversBundledFlags(_:data:)` validates every remote plist before use: every bundled flag must exist, bundled top-level string configuration keys must exist with the same type, and `com.Listenify.AdKit.frequency` / `.provider` must contain valid enum raw values. Remote changes to those two string keys now mark the configuration as changed and post `.featureFlagsDidChange`; malformed or partial remote files are rejected and keep the last valid configuration.

## 10. Eligibility and licensing

`AKAdEligibilityManager` evaluates fail-closed:

- Emergency kill switch and global/type flags.
- Placement prohibition and format allowance.
- Subscription status: `.unknown`, `.adFreeSubscriber` blocked; `.free`/eligible subscriber allowed only for eligible content/functionality.
- Apple Music protection: `.appleMusic`, `.appleMusicLibrary`, `.musicKitCatalog` and any Apple Music active context block all ads; Apple Music cannot be monetized directly or indirectly, and no subscription is offered to remove ads from Apple Music access.
- Unknown content (`.unknown`) is ineligible for every format and placement, including inline native, banner and sponsored placements. Browsing surfaces must identify themselves explicitly as `.firstParty` (the app bridge does this when no song is playing).
- Monetizable sources for content-integrated ads: `.listenifyOwned`, `.independentlyLicensed`, `.firstParty` (for first-party app functionality placements such as home/search/discovery/browsing). `.youtubeMusicStream`, `.thirdPartyCatalog`, `.localUserFile`, `.unknown` are not monetizable for audio/video/interstitial/playback transition; inline native/banner/sponsored placements are allowed only as first-party app functionality per configuration.
- Excluded playback modes (DJ, Smart Shuffle hands-free, Sing, radio) block eligibility; `AKAdPlaybackEligibility` additionally rejects mid-song, background, CarPlay, Apple Music, excluded modes, non-monetizable content and already-playing ads.
- Consent: effective consent status must satisfy provider requirement; mock tests cannot bypass consent, kill switch, global enable, subscription or Apple Music protection.
- Audio ads only start from `Player.advanceAfterTrackEnd()` at a natural track boundary. They never enter listening history, rewind statistics, recommendations, Smart Shuffle, DJ, Song to Note, lyrics, recognition, playlist sync, Sing or music analytics, and never call `Library.recordPlay`.

Current app playback sources are mapped to `.localUserFile` (local file) or `.youtubeMusicStream` (streamed tracks), or `.firstParty` when idle. Neither local files nor third-party streams are independently licensed for audio advertising, so production audio ads fail closed today.

## 11. Privacy requirements

- `AKAdPrivacyManager`, `AKAdConsentManager` and `AKAdTrackingManager` centralize consent/tracking state. `AKGoogleAdMobProvider` and `AKListenifyAdProvider` conform to `AKAdConsentHandling`: Google reads UMP state, while Listenify Ads uses the host-supplied status from `updateConsentStatus(_:)` or a `consentSource` closure and stays `.unknown` (fail-closed) until one is provided.
- ATT: `AKAdTrackingManager` requests authorization only when `allowAutomaticTrackingPrompt` is true and the app explicitly calls the tracking request path; default configuration and the bridge set `allowAutomaticTrackingPrompt = false` and `allowPersonalizedAds = false`. No ATT prompt is shown automatically. The Info.plist `NSUserTrackingUsageDescription` and project.yml text now state this truthfully.
- Google UMP: when advertising is enabled, `AKAdManager.refreshConsent(from:)` calls `gatherConsent(from:)`, which loads and presents Google's UMP form only when Google requires it and falls back to the top view controller. `AdKitListenifyBridge` retries consent when the app becomes active so the form can use a real UI. A "Manage Ad Privacy Options" entry appears in Provider Privacy only when Google reports that a privacy options form is required; it calls `AKAdManager.presentPrivacyOptionsForm(from:)` from an explicit user action.
- Google requests: every native, banner, rewarded and interstitial request is built through `makeRequest(for:)`, which sends `npa=1` via `Extras.additionalParameters` whenever the request or host configuration does not allow personalized ads. This matches the bridge's fixed non-personalized setting.
- No listening history, personal playlists, account information or sensitive user data are sent to ad providers; AdKit requests carry only non-personalized context (`music` keyword) and content-source facts. Ad analytics are stored separately in AdKit with privacy-preserving identifiers, and production diagnostics avoid sensitive identifiers. Music analytics remain separate.
- Provider privacy text in `SettingsAboutView`: the Licenses screen now discloses the Google Mobile Ads SDK and User Messaging Platform; Provider Privacy adds a Google Mobile Ads section describing data categories, non-personalized requests, consent/privacy-options controls, and how to change or withdraw consent. It no longer claims Listenify has no advertising SDK.

## 12. Supported platforms

- Core AdKit code is platform-independent Swift; build/test on any Apple platform in the package manifest. `AKAdPresentationHostModifier` uses `fullScreenCover` on iOS/tvOS/visionOS and falls back to `.sheet` on macOS (and other platforms) because macOS has no `fullScreenCover`.
- UIKit debug controller: `#if DEBUG && canImport(UIKit)` plus `#if os(iOS)`; no controller on Linux/other platforms.
- Google AdMob: iOS only (`canImport(GoogleMobileAds) && os(iOS)`); on tvOS/macOS/watchOS/visionOS the adapter reports unavailable and the registry falls back or fails gracefully. `AKAdPlaybackCoordinator` and `AKAudioAdPlayer` use AVFoundation guarded by `canImport(AVFoundation)`/platform conditions; MediaPlayer/UIKit usage guarded; audio-session/now-playing calls degrade to no-op where unsupported.
- CarPlay: no ads; bridge detects `carTemplateApplication` scene role and playback eligibility blocks CarPlay.

## 13. Testing results

Automated test source files were added (XCTest, `@testable import AdKit`):

- `FrequencyAndEligibilityTests.swift`: frequency presets, custom rules, frequency limits, cooldown, eligibility (Apple Music, unknown content, subscription, excluded modes, prohibited placements, provider capability), consent restrictions.
- `EngineAndProviderTests.swift`: provider switching (`.none`, mock, explicit), provider failure fallback, suppression, kill switch precedence, remote flag application, kill switch behavior, statistics from actual events, concurrent request deduplication, cancellation/reset, production vs debug isolation (debug flags/overrides do not alter base config).
- `PlaybackAndDebugTests.swift`: track-boundary eligibility, audio playback state restoration and queue restoration with a fake host, timeout/failure handling, debug override persistence in the dedicated suite, debug test actions using mock/official test units only, debug reset/clear operations.
- Tests for release exclusion are structural: source files and views are guarded with `#if DEBUG`, and `Package.swift` defines `DEBUG` only for the debug configuration of AdKit and AdKitTests. Debug-only test methods (mock provider tests, override-store tests, test-action catalog) are wrapped in `#if DEBUG`, so release compilation of the test target does not reference debug-only APIs. The main non-debug tests use the mock provider fixture and are intended to run in Debug. No release binary was built to inspect symbols (no Apple toolchain available).

**Executed checks (non-Swift):**

- Python `plistlib` parse of `OpenTune/OpenTune/Info.plist`: valid, 44 top-level keys, 50 `SKAdNetworkItems`, ATT description present, `GADApplicationIdentifier` and `ADKIT*` keys present.
- Python `plistlib` parse of `OpenTune/CloudShared/FeatureFlagsList.plist`: valid, 106 entries, 9 AdKit boolean flags + `frequency=disabled` + `provider=automatic`, all disabled by default.
- Python scan of `#if`/`#endif` and delimiter balance (with a string/comment-aware scanner) across AdKit, modified app files and tests: no mismatch.
- Static Python cross-check of controller → `AKAdManager` member usage: no missing members; `project.yml` SKAdNetwork count: 50.
- Post-audit checks: `Info.plist` and `FeatureFlagsList.plist` still parse as valid plists; old false privacy strings were removed from `SettingsAboutView`, `project.yml` and `Info.plist`; the ATT string was updated in both `project.yml` and tracked `Info.plist`; all `restorePlaybackAfterAdvertisement` conformers match the new `resume:` signature; controller/mock/debug guards are intact.
- **Not run:** `swift build`, `swift test`, `xcodebuild`, `xcodegen generate`, any iOS simulator/device build, or UI inspection. Compilation success is not claimed.

## 14. Known limitations

- No Swift compiler/SDK on this machine: syntactic/type/concurrency issues may remain, especially around Google Mobile Ads 13.13.0 Swift API names, Swift 6 actor-isolation diagnostics, and SwiftUI/UIKit bridging. These must be resolved on macOS with Xcode.
- `OpenTune.xcodeproj/project.pbxproj` was not regenerated; only `project.yml` and tracked `Info.plist` were updated.
- Audio advertising has no independently licensed production audio source in Listenify yet; YouTube streams and local files are intentionally non-monetizable and fail closed, so real audio ads will not run until a licensed source is integrated and classified as `.independentlyLicensed`/`.listenifyOwned`.
- The app has no paid subscription system; host context reports `.free`. `AKAdEligibilityManager` already supports ad-free subscription blocking for future tiers.
- Google UMP consent form presentation now runs `gatherConsent(from:)` and retries when the app becomes active, using the top view controller when none is passed. Runtime presentation from SwiftUI, privacy-options availability, and the form flow still need an iOS build/device check.
- The remote GitHub `main` copy of `FeatureFlagsList.plist` still has the old content until the local file is committed and pushed. Until then the remote validation rejects the old file and the app keeps the bundled defaults (all ads off).
- The debug management sheet presents from the root presentation host while the sheet is itself presented. Rewarded/interstitial debug test presentation from inside the sheet needs an iOS simulator/device check; it may require presenting over the sheet.
- `SettingsAboutView` copy changes are not yet synced into `OpenTune/Resources/Localizable.xcstrings`; existing translations for the replaced strings remain in the catalog until Xcode string extraction is run on macOS.
- Listenify Ads backend/campaign service is interface-only; no advertiser dashboard or production infrastructure was deployed. The provider now conforms to `AKAdConsentHandling`, but it has no built-in consent UI or CMP: the host must supply consent through `updateConsentStatus(_:)` or `consentSource`, otherwise consent stays `.unknown` and fails closed.
- Placement slots load on appearance and on configuration revision changes; there is no timed polling. Frequency-limited slots retry on the next appearance/config change rather than on a timer. A home native preload is scheduled when ads are enabled and on app activation; other placements do not schedule preloads yet.
- Dedicated sponsored content surface and video/interstitial UI entry points beyond debug testing are not wired to specific app screens (player/interstitial/video placements remain controlled by AdKit and debug test actions).
- `AKAdManager` and `AKAdPresentationCoordinator` still contain narrow Google-specific casts for consent, reported events and full-screen presentation. Moving these behind optional provider capability protocols is a design follow-up, not a compile blocker.

## 15. Remaining production requirements

1. On macOS with Xcode 26 / Swift 6.2: run `cd OpenTune && xcodegen generate` (so new files such as `AdKitPresentationHostView.swift` enter the project), resolve the GoogleMobileAds 13.13.0 package, build Debug and Release, fix any compiler/concurrency issues, and run `swift test` inside `OpenTune/AdKit` in Debug (the test suite relies on the DEBUG-only mock provider). Verify Release compiles without `AKShowsAdsOnAppManangeController`, its entry, mock provider or override store.
2. Commit and push `OpenTune/CloudShared/FeatureFlagsList.plist` to GitHub `main` so the live remote file includes the 11 AdKit keys; keep production defaults disabled and verify remote kill-switch precedence. Until pushed, remote validation rejects the old server file and bundled defaults remain active.
3. Replace empty Release `ADKIT_ADMOB_*` build settings with real AdMob application and unit IDs from the AdMob console. Keep Debug on official test IDs only. Confirm `Extras.additionalParameters` / `register(_:)` names compile against GoogleMobileAds 13.13.0.
4. Have legal/App Store review confirm placements comply with current App Store Review Guidelines (including Apple Music/MusicKit licensing and ATT/UMP requirements) before enabling any flag. Update `Localizable.xcstrings` for the new privacy copy.
5. Integrate an independently licensed audio advertising source and explicitly classify it; keep Apple Music and third-party streams fail-closed.
6. On device, verify UMP `gatherConsent` form presentation, the privacy-options entry, ATT remains unrequested, and the debug rewarded/interstitial test presentation while the management sheet is open.
7. Implement a production `AKListenifyCampaignService` backend if Listenify Ads is launched; keep campaign moderation, reporting, expiration and frequency caps server-compatible with AdKit's interfaces, and wire a host consent source into `AKListenifyAdProvider` so consent is not left `.unknown`.

## 16. File inventory

### Created

Package (`OpenTune/AdKit/`):

- `Package.swift`
- `Sources/AdKit/Core/AKAdType.swift`
- `Sources/AdKit/Core/AKAdModels.swift`
- `Sources/AdKit/Core/AKAdConfiguration.swift`
- `Sources/AdKit/Core/AKAdError.swift`
- `Sources/AdKit/Core/AKAdProvider.swift`
- `Sources/AdKit/Core/AKAdEngine.swift`
- `Sources/AdKit/Core/AKAdManager.swift`
- `Sources/AdKit/Scheduling/AKAdScheduler.swift`
- `Sources/AdKit/Scheduling/AKAdFrequencyController.swift`
- `Sources/AdKit/Scheduling/AKAdEligibilityManager.swift`
- `Sources/AdKit/Scheduling/AKAdDeliveryCoordinator.swift`
- `Sources/AdKit/Scheduling/AKAdPreloadManager.swift`
- `Sources/AdKit/Scheduling/AKAdQueueManager.swift`
- `Sources/AdKit/Scheduling/AKAdSessionManager.swift`
- `Sources/AdKit/Scheduling/AKAdFallbackManager.swift`
- `Sources/AdKit/Providers/AKGoogleAdMobProvider.swift`
- `Sources/AdKit/Providers/AKListenifyAdProvider.swift`
- `Sources/AdKit/Providers/AKMockAdProvider.swift`
- `Sources/AdKit/Playback/AKAdPlaybackModels.swift`
- `Sources/AdKit/Playback/AKAdAudioSessionManager.swift`
- `Sources/AdKit/Playback/AKAdNowPlayingManager.swift`
- `Sources/AdKit/Playback/AKAudioAdPlayer.swift`
- `Sources/AdKit/Playback/AKAdPlaybackCoordinator.swift`
- `Sources/AdKit/Privacy/AKAdConsentManager.swift`
- `Sources/AdKit/Privacy/AKAdTrackingManager.swift`
- `Sources/AdKit/Privacy/AKAdPrivacyManager.swift`
- `Sources/AdKit/Analytics/AKAdAnalyticsManager.swift`
- `Sources/AdKit/Analytics/AKAdPerformanceMonitor.swift`
- `Sources/AdKit/Analytics/AKAdDiagnosticsManager.swift`
- `Sources/AdKit/UI/AKAdDisclosureView.swift`
- `Sources/AdKit/UI/AKNativeAdView.swift`
- `Sources/AdKit/UI/AKBannerAdView.swift`
- `Sources/AdKit/UI/AKAudioAdView.swift`
- `Sources/AdKit/UI/AKRewardedAdView.swift`
- `Sources/AdKit/UI/AKAdPresentationCoordinator.swift`
- `Sources/AdKit/Debug/AKAdDebugConfiguration.swift`
- `Sources/AdKit/Debug/AKShowsAdsOnAppManangeController.swift`
- `Tests/AdKitTests/TestSupport.swift`
- `Tests/AdKitTests/FrequencyAndEligibilityTests.swift`
- `Tests/AdKitTests/EngineAndProviderTests.swift`
- `Tests/AdKitTests/PlaybackAndDebugTests.swift`

App (`OpenTune/OpenTune/Advertising/`):

- `AdKitListenifyBridge.swift`
- `AdKitPlacementSlot.swift`
- `DebugAdManagementEntry.swift`
- `AdKitPresentationHostView.swift`

Docs:

- `AdKitImplementation.md` (repository root)
- `OpenTune/AdKit/Docs/Internal.md` (completion guide, Google setup, runbook and reference shelf)

### Modified

- `OpenTune/project.yml` — AdKit local package, app dependency, Debug/Release `ADKIT_ADMOB_*` build settings, Info properties (`GADApplicationIdentifier`, four unit IDs, ATT description), 50 `SKAdNetworkItems`.
- `OpenTune/OpenTune/Info.plist` — mirrored Info entries (44 keys, 50 SKAdNetwork items).
- `OpenTune/CloudShared/FeatureFlags.swift` — AdKit flag constants + `runtimeReactiveFlags` entries.
- `OpenTune/CloudShared/FeatureFlagsList.plist` — 9 AdKit flag definitions + frequency/provider top-level values (106 entries).
- `OpenTune/OpenTune/OpenTuneApp.swift` — starts `AdKitListenifyBridge.shared` with player and library.
- `OpenTune/OpenTune/Playback/Player.swift` — imports AdKit; advertisement playback guards in transport/remote commands; track-boundary interception in `advanceAfterTrackEnd`; counted-play notification to AdKit; `AKAdPlaybackHost` conformance.
- `OpenTune/OpenTune/Views/RootView.swift` — imports AdKit, adds `.akAdPresentationHost()`.
- `OpenTune/OpenTune/Views/AppearanceView.swift` — DEBUG-only Developer section entry + sheet with `AKAdvertisementManagementRepresentable`.
- `OpenTune/OpenTune/Views/Settings/SettingsAboutView.swift` — accurate AdKit provider/privacy description.
- `OpenTune/OpenTune/Views/HomeView.swift` — home native slot and recommendations sponsored slot.
- `OpenTune/OpenTune/Views/Search/SearchEmptyStateView.swift` — search banner and discovery sponsored playlist slots.
- `OpenTune/OpenTune/Views/BrowseViews.swift` — album browsing banner and artist browsing native slots.
- `OpenTune/OpenTune/Views/LibraryViews.swift` — playlist browsing banner slot.
