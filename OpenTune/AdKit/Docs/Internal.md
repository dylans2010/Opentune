# AdKit Internal Guide

**Purpose:** This is the working checklist to finish advertising in Listenify. It tells you what is already built, what you must get from Google, what code and console work remains, and how to turn ads on safely. Read this first when you return to the project.

**Current status:** The AdKit package, app bridge, placements, remote flags, privacy screen, and debug controller are written but **not compiled or run**. They were prepared on Linux without `swift`, `xcodebuild`, or `xcodegen`. The remote GitHub flag file is also not updated until the local `FeatureFlagsList.plist` is committed and pushed. Ads are off by default.

Related docs:

- [AdKitImplementation.md](../../../AdKitImplementation.md) — architecture, public API, file inventory, and audit notes.
- [Package.swift](../Package.swift) — package manifest, platforms, Swift 6 mode, and DEBUG definitions.

---

## 1. What "full ad support" means

Advertising is complete only when all of these are true:

1. The package builds and its tests pass on macOS/Xcode. Debug and Release builds both compile. Release has no debug controller or mock provider.
2. Production Google AdMob identifiers are filled in for Release. A real AdMob account, app, ad units, and store link exist.
3. The Google Privacy & messaging messages are published, consent works on a device, and the "Manage Ad Privacy Options" entry appears when Google requires it.
4. `app-ads.txt` is hosted on the developer website listed on the App Store, and AdMob verifies it.
5. The remote flag file on GitHub `main` includes all 11 AdKit keys. Flags stay off until each step is verified.
6. Every format or screen you plan to ship has a real user entry point, not only a debug test button.
7. Licensing, privacy, App Store, and AdMob policy reviews are complete for the content that appears next to or inside ads.
8. You have tested the kill switch and know how to turn ads off quickly.

### Important scope limit

Google AdMob does **not** provide every format in AdKit. The Google adapter supports only these four formats on iOS:

| AdKit format | Google AdMob support | Current production status |
| --- | --- | --- |
| `native` | Yes | Placement slots are wired (Home, Search, Artist browsing). Needs real IDs and flags. |
| `banner` | Yes | Placement slots are wired (Search, Album browsing, Playlist browsing). Needs real IDs and flags. |
| `rewarded` | Yes | Adapter is implemented. Production user entry point is **not** wired. Only debug test actions exist. |
| `interstitial` | Yes | Adapter is implemented. Production user entry point is **not** wired. Only debug test actions exist. |
| `audio` | **No** | Pipeline exists, but production audio ads always fail closed today. No independently licensed audio source is connected. |
| `video` | **No** (`AKAdType.video` is not supported by the Google adapter) | Not wired for production. The presentation coordinator only presents rewarded and interstitial. |
| `sponsoredPlaylist`, `sponsoredRecommendation` | **No** (Google capabilities exclude these types) | Home and Search have slots, but they stay empty when the provider is Google. Need Listenify Ads or a custom provider. |
| `firstPartyPromotional`, `customCampaign` | **No** | Need a custom or Listenify provider. |

So there are two realistic completion targets:

- **Target A — Google-only launch:** Ship native and banner first. Add rewarded and interstitial later with real entry points. Leave audio, video, and sponsored flags off.
- **Target B — Every AdKit format:** Also build a provider for audio, video, sponsored, and custom campaigns. That means a Listenify Ads backend or a separate vendor, plus independently licensed playback content for audio ads. Google AdMob alone cannot reach this target.

Do not mark a format as "done" because the enum and tests exist. A format is done only when a real provider can fill it, a real screen can show it, and the licensing and policy checks pass.

---

## 2. What is already in the code

| Area | What exists | What is still missing |
| --- | --- | --- |
| Package | Local Swift 6 package at `OpenTune/AdKit` with core, scheduling, analytic, privacy, provider, playback, UI, debug, and test files. | Never compiled. `xcodegen` was not run after new app files were added. |
| App bridge | `AdKitListenifyBridge` starts AdKit at launch, maps remote flags, supplies host context, refreshes consent when active, and intercepts eligible track boundaries. | Build/test on device. Map subscription tiers if a paid tier is added. |
| Inline placements | `AdKitPlacementSlot` in Home, Search empty state, Search discovery, Browse views, and Library views. | Sponsored slots need a provider that supports sponsored types. |
| Audio ads | Track-boundary interception in `Player.advanceAfterTrackEnd()`, playback coordinator, audio session and Now Playing handling, restoration. | No licensed content source. Bridge maps streams to `.youtubeMusicStream` and local files to `.localUserFile`; both are non-monetizable, so audio ads fail closed. |
| Rewarded / interstitial | Google adapter, presentation coordinator, SwiftUI fallback views, debug test actions. | No production screen calls `presentFullScreen` from a user action. |
| Listenify Ads | `AKListenifyCampaignService`, `AKListenifyRemoteCampaignService`, `AKListenifyAdProvider`, campaign models and moderation fields. Provider conforms to `AKAdConsentHandling`; consent is host-supplied and stays `.unknown` until set. | No backend. Bridge does not configure `listenifyAdsEndpoint` or `listenifyAdsAPIKey`, and no host consent source is wired (see section 5). |
| Privacy | UMP `gatherConsent`, privacy-options check, non-personalized Google requests (`npa=1`), ATT left off, updated Provider Privacy text, accurate ATT text. | Google console messages, privacy policy URL, App Store privacy answers, device tests. |
| Remote flags | 11 keys in `FeatureFlags.swift` and `FeatureFlagsList.plist`; local defaults are off. | Local flag file is not pushed to GitHub, so the live remote file is stale and rejected. |
| Debug | `AKShowsAdsOnAppManangeController`, entry in Settings → Developer, overrides in a separate namespace. | Verify on iOS. Debug test actions use the mock provider, so they do not test real AdMob rendering. |
| Store metadata | Info.plist keys, 50 `SKAdNetworkItems`, ATT text, Debug official test IDs. | Release `ADKIT_ADMOB_*` values are empty. Localization catalog is not updated. |

---

## 3. What you need from Google

You need an **approved AdMob account** and a Google account that can accept payments. Google console labels can change; use the official links in section 11 if a label is different.

### 3.1 AdMob account and payments

1. Create or sign in to an AdMob account at <https://admob.google.com>.
2. Complete the payments profile. Add your name, address, and tax information.
3. Complete identity and address verification when Google asks for it. Google says you need verification before you can receive a payment. You do not need a payment on day one, but do this early because it can take time.
4. Find your **publisher ID** in AdMob → **Settings**. It looks like `pub-0000000000000000`. This is different from the app ID and ad unit IDs. You need it for `app-ads.txt`.

### 3.2 App and the five IDs

Register the app in AdMob as a published or unpublished app:

- Platform: **iOS**.
- App name: **Listenify** (the user-facing name). The Xcode target is still named `OpenTune`.
- Bundle ID: **`com.opentune.ios`**. Use the exact bundle ID from `OpenTune/project.yml`; a mismatch prevents ad serving.

Create these four ad units:

- **Native** (custom native format; used by `AKNativeAdView`).
- **Banner**.
- **Rewarded**.
- **Interstitial**.

Collect five values. The app ID uses `~`; ad unit IDs use `/`.

| AdMob value | Where to find it | Repository key | Info.plist key |
| --- | --- | --- | --- |
| App ID | AdMob → Apps → your app → App settings | `ADKIT_ADMOB_APP_ID` | `GADApplicationIdentifier` |
| Native unit ID | AdMob → Ad units → Native | `ADKIT_ADMOB_NATIVE_UNIT_ID` | `ADKITAdMobNativeUnitID` |
| Banner unit ID | AdMob → Ad units → Banner | `ADKIT_ADMOB_BANNER_UNIT_ID` | `ADKITAdMobBannerUnitID` |
| Rewarded unit ID | AdMob → Ad units → Rewarded | `ADKIT_ADMOB_REWARDED_UNIT_ID` | `ADKITAdMobRewardedUnitID` |
| Interstitial unit ID | AdMob → Ad units → Interstitial | `ADKIT_ADMOB_INTERSTITIAL_UNIT_ID` | `ADKITAdMobInterstitialUnitID` |

**Create all four units even if you launch only native and banner.** `AKAdUnitIdentifiers.isEmpty` returns true if any of the five strings is empty. In Release, a missing unit ID makes the Google provider invalid, so all advertising fails closed.

The IDs are not secrets. Still, keep all production IDs in the Release build configuration, not in a Debug file. `project.yml` is the source of truth; `OpenTune/OpenTune/Info.plist` stores placeholders like `$(ADKIT_ADMOB_APP_ID)`.

### 3.3 Link the App Store listing and pass app readiness

Google now reviews new apps before they can fully serve ads. Per Google's app readiness page:

1. The app must be published and available in a supported store (the App Store).
2. The app must be linked to that store listing in AdMob.
3. The app must be set up correctly in AdMob. The review starts automatically after linking.

You can start as an "unpublished" app for testing. After the App Store listing exists, link it in AdMob and watch the app readiness status. Test ads do not need production approval, but real ads may be limited or not serve until the review passes.

### 3.4 Privacy & messaging (Google UMP)

Google's User Messaging Platform (UMP) shows consent forms that you create in AdMob. AdKit already calls `requestConsentInfoUpdate` and `loadAndPresentIfRequired` in `AKGoogleAdMobProvider.gatherConsent(from:)`. AdKit only calls this when advertising is enabled. It retries when the app becomes active.

Create and **publish** the messages for your real AdMob app in AdMob → **Privacy & messaging**:

- **European regulations (GDPR) message:** needed for users in the EEA, UK, and Switzerland. You must provide a privacy policy URL. Choose the app, languages, and targeting. Publish it. Google requires an easy way for users to withdraw consent. AdKit provides this through the "Manage Ad Privacy Options" button when Google reports that a form is required.
- **US state regulations message:** needed if you serve users in states with privacy laws. Choose the app, languages, supported states, and publish it. In these regions the form can appear at the privacy options entry point.
- **IDFA explainer message:** **do not create or enable this unless you decide to request App Tracking Transparency permission.** The current bridge sets `allowPersonalizedAds = false` and `allowAutomaticTrackingPrompt = false`. Google requests send `npa=1` (non-personalized). There is no automatic ATT prompt, so an IDFA explainer is not used and would be misleading.

UMP selects messages by the AdMob **app ID** in the build. A normal Debug build uses Google's official test app ID (`ca-app-pub-3940256099942544~1458002511`), which is not connected to your AdMob messages. To test your own messages, make a separate, non-shipping test build with:

- your real AdMob app ID,
- Google's official **test ad unit IDs** (or a registered test device / app-level test mode),
- advertising enabled through flags or debug overrides.

Never tap your own live production ads. That can cause an invalid-traffic policy violation.

### 3.5 `app-ads.txt`

`app-ads.txt` proves which ad systems may sell your inventory. Google needs it to verify app ownership.

1. After the app is on the App Store, put your developer website in the App Store listing's **Marketing URL** field. Google looks at that domain.
2. Host a plain text file at the root of that exact domain: `https://your-domain.example/app-ads.txt`.
3. Put this line in the file, replacing the publisher ID with the one from AdMob → Settings:

   ```text
   google.com, pub-0000000000000000, DIRECT, f08c47fec0942fa0
   ```

4. Make the file reachable over both HTTP and HTTPS. Do not block it with `robots.txt`. Do not use a redirect unless the root domain forwards correctly to the file.
5. Wait at least 24 hours. Check the **app-ads.txt status** column in AdMob. If the website or store listing changes, allow up to 24 hours for Google to detect it.

If the app is not published yet, you cannot finish this step. Note it as pending and keep real ads off.

### 3.6 Testing rules

- Keep Debug on Google's official test IDs. They are already in `project.yml`.
- Simulators are test devices automatically.
- For a physical device using your own ad units, register the device in AdMob or use app-level test mode. New test devices can take up to 24 hours to apply.
- Use test ads to check rendering, click handling, dismissal, reward callbacks, and layout. Never test by clicking live ads.
- Do not use Google's official IDs in a Release build. Release must use your real IDs or stay invalid.

### 3.7 What Google does not give you

- Audio-only ads. Google AdMob has no audio ad unit type in this adapter. A separate audio ad vendor or Listenify Ads is required.
- Sponsored playlist or sponsored recommendation units. These need the Listenify Ads backend or a custom provider.
- Permission to monetize Apple Music, MusicKit content, local user files, or unlicensed streams. That is a licensing decision, not an AdMob feature.
- Guaranteed approval. AdMob reviews the app and its content. An app that streams from unofficial YouTube endpoints may be rejected or restricted. Resolve this with Google and legal review before turning on real ads.

---

## 4. What you need from Apple and legal

### 4.1 App Store privacy and policy

- Update the public privacy policy so it covers advertising: Google Mobile Ads, UMP, data categories, non-personalized requests, consent withdrawal, and contact details.
- Answer App Store Connect's App Privacy questions for the Google Mobile Ads SDK. Review Google's current disclosure and declare the data the SDK actually collects. Typical categories include device or advertising identifiers, usage/ad interaction data, diagnostics, coarse location, and IP address. Do not copy another app's answers blindly.
- Check the App Store listing fields that apply to advertising, such as any ads disclosure or age-rating question.
- Add the privacy policy URL in App Store Connect and in the AdMob European regulations message.

### 4.2 App Tracking Transparency

The current design does **not** request tracking permission automatically. It sends non-personalized Google requests (`npa=1`). `NSUserTrackingUsageDescription` is present and its text says permission is not requested automatically.

Choose one path and keep the code, console messages, and privacy text aligned:

- **Keep non-personalized (current default):** do not create an IDFA message; do not call the ATT request path; keep `allowPersonalizedAds = false` and `allowAutomaticTrackingPrompt = false`.
- **Enable personalized ads later:** product and privacy review first, then update the bridge and privacy text, create the IDFA message in AdMob, test ATT, and update App Store privacy answers. Do not change only one piece.

### 4.3 Music and content licensing

Project rule: **Apple Music and MusicKit are never monetized with ads.** This is enforced in `AKAdEligibilityManager`: Apple Music sources and any active Apple Music context are blocked for every format.

Listenify currently plays streams through unofficial YouTube Music endpoints and local user files. Before enabling real ads, get a clear answer on these points:

- Does AdMob allow ads in an app that plays content from these sources?
- Does Apple's App Review allow the ad implementation next to this content?
- Do you have the rights to place audio ads before, after, or between the content you plan to monetize?
- If you later add Apple Music or licensed catalogue playback, how is each track classified as `.appleMusic`, `.independentlyLicensed`, or `.listenifyOwned`?

The code's fail-closed rules protect audio, video, and interstitial requests tied to playback. Inline native and banner slots are treated as first-party app surfaces and can run while a third-party stream is playing. That is still subject to AdMob policy review. Get this cleared before launch.

### 4.4 App Store review

Apple's App Review Guidelines expect ads to be clearly identifiable and not to interfere with core controls or trick users. The implementation already:

- Labels ad surfaces with "Ad", "Sponsored", "Promoted", or "From Listenify".
- Blocks prohibited placements: lyrics, player controls, authentication, permission dialogs, error recovery, and CarPlay.
- Keeps audio ads at natural track boundaries only.
- Does not gate Apple Music access behind a rewarded ad.

Your product review still has to confirm that each live placement follows the current guidelines.

---

## 5. Code and repository work still needed

Do these in order. Items 1 and 2 are blockers for every other test.

### Priority 0 — Baseline build and flags

1. **Generate the Xcode project and compile on macOS** (Xcode 26 / Swift 6.2):
   ```bash
   cd OpenTune
   xcodegen generate
   ```
   Resolve the Google Mobile Ads package at version 13.13.0. Build Debug and Release. Fix Swift 6 concurrency and API errors. The code has never been compiled.

2. **Run AdKit tests in Debug:**
   ```bash
   cd OpenTune/AdKit
   swift test
   ```
   The tests rely on the DEBUG-only mock provider. Release compiles debug-only tests out. Also build the app for the simulator and for Release:
   ```bash
   cd OpenTune
   xcodegen generate
   xcodebuild -project OpenTune.xcodeproj -scheme OpenTune \
     -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
     -configuration Debug build CODE_SIGNING_ALLOWED=NO ARCHS=arm64 \
     COMPILER_INDEX_STORE_ENABLE=NO
   xcodebuild -project OpenTune.xcodeproj -scheme OpenTune \
     -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
     -configuration Release build CODE_SIGNING_ALLOWED=NO ARCHS=arm64 \
     COMPILER_INDEX_STORE_ENABLE=NO
   ```
   Check the Release binary has no `AKShowsAdsOnAppManangeController`, debug management entry, mock provider, or debug override store symbols or strings.

3. **Fill the Release AdMob IDs.** Edit the `Release` config under the `OpenTune` target in `OpenTune/project.yml` and set all five `ADKIT_ADMOB_*` values. Leave Debug on Google's official test IDs. Run `xcodegen generate`. Confirm the built app's Info.plist resolves every `$(ADKIT_ADMOB_*)` placeholder. The Google provider also checks that `GADApplicationIdentifier` matches the configured app ID in production.

4. **Publish the live flag file in the database.** The runtime source of truth is `pk_private.pk_configuration` key `global_feature_flags`, read through PaidKit `GET /feature-flags`. Seed or edit it with the Management app Feature Flags screen; the bundled `OpenTune/CloudShared/FeatureFlagsList.plist` stays the shipped fallback. GitHub raw hosting is no longer used.

   The local file has the 9 boolean flags plus `frequency = disabled` and `provider = automatic`. The GitHub copy is stale until this file is committed and pushed to `main`. Remote validation rejects a file that is missing bundled keys, has the wrong type, or has an invalid enum value. Until pushed, the app rejects the remote file and keeps bundled defaults (all ads off). **Do not commit or push without an explicit request.**

5. **Update localization.** Extract strings after the new privacy, debug, and AdKit UI copy. Update `OpenTune/Resources/Localizable.xcstrings`. The Provider Privacy and privacy button text are not yet in the catalog.

### Priority 1 — Product wiring

6. **Wire real Rewarded and Interstitial entry points.** Only debug actions call these formats today. For a real flow:
   - Call `AKAdManager.shared.requestAd(placement: .appTransition, type: .rewarded)` or `.interstitial`.
   - Then call `AKAdPresentationCoordinator.shared.presentFullScreen(response:onReward:onDismiss:from:)` from a natural app transition or explicit user action.
   - Rewarded ads must be opt-in and must give the promised reward immediately on the reward callback.
   - Interstitials must not show over lyrics, player controls, auth, permission prompts, error recovery, CarPlay, or after every track. `.appTransition` is currently not mounted anywhere.
   - Confirm full-screen ads launched from the debug management sheet work; the debug sheet presents from the root host, so this needs a device check.

7. **Decide how to fill sponsored slots.** Home has `.recommendations` / `.sponsoredRecommendation`; Search discovery has `.discovery` / `.sponsoredPlaylist`. With Google AdMob as the provider, both remain empty because Google capabilities are only `native`, `banner`, `rewarded`, and `interstitial`. Pick one:
   - Build the Listenify Ads backend and set the provider to `listenifyAds` (or `automatic` after it becomes available).
   - Register a custom loader for `AKCustomAdProvider`.
   - Or hide/remove those slots if no sponsored provider will exist. Do not force Google to serve them by loosening capability checks without a product decision and a real native creative mapping.

8. **Build the Listenify Ads backend if you choose it.** `AKListenifyRemoteCampaignService` defines this contract:
   - `GET {baseURL}/v1/campaigns?placement=<raw>&format=<raw>` — returns a JSON array of `AKListenifyCampaign` with ISO-8601 dates.
   - `POST {baseURL}/v1/impressions` and `POST {baseURL}/v1/clicks` — JSON body with `campaign_id`, `placement`, and `occurred_at` (ISO-8601).
   - Optional header `X-Listenify-Ads-Key` when an API key is set.

   Only campaigns with `moderationState == "approved"`, `eligibility.isEligible == true`, an active schedule, no expiry, and matching placement/format can serve. Provide real image/icon assets for native and sponsored cards and an `audioURL` for audio campaigns. Add moderation, click-through review, invalid-traffic protection, and server-side reporting. Then wire `listenifyAdsEndpoint` and `listenifyAdsAPIKey` into `makeBaseConfiguration()` in `AdKitListenifyBridge.swift` (or attach a service to the provider). Do not commit an API key; inject it from build configuration or a safe backend setup.

   **Consent:** `AKListenifyAdProvider` requires consent and now conforms to `AKAdConsentHandling`. It starts at `.unknown` and stays fail-closed until the host supplies a decision through `updateConsentStatus(_:)` or an async `consentSource` (for example, after your own consent UI). `AKAdManager.refreshConsent()` then reads the provider status. Google UMP covers only Google AdMob; if you ship Listenify Ads, build a consent flow that matches your privacy policy and region rules. `AKCustomAdProvider` still lacks a consent handler, so it stays blocked the same way until one is added.

9. **Do not claim audio support until you have licensed audio content.** Current playback is mapped in `AdKitListenifyBridge.makeHostContext()`:
   - a playing song is `.localUserFile` or `.youtubeMusicStream`;
   - no song is `.firstParty`.

   Audio ads require `.independentlyLicensed` or `.listenifyOwned` content and can start only at a track boundary in `Player.advanceAfterTrackEnd()`. To make audio ads real you need:
   - an independently licensed audio catalogue or a licensed ad-supported playback source,
   - an accurate mapping for that content in the bridge,
   - a provider that can return a real `audioURL` (Listenify Ads or a custom/audio ad vendor),
   - a device test of audio session, interruptions, lock-screen metadata, queue advance, and restoration,
   - confirmation that ad playback never enters history, rewind, recommendations, DJ, Sing, lyrics, or statistics.

   Until all of that exists, leave `com.Listenify.AdKit.audioAds.isEnabled` false.

10. **Video needs its own provider and presentation work.** `AKAdType.video` exists, but the Google adapter does not support it, and `AKAdPresentationCoordinator.presentFullScreen` only accepts rewarded and interstitial. Either remove video from the launch plan or build a real provider, video surface, completion/skip handling, and policy review.

11. **Subscription tier.** Listenify has no paid tier today, so the bridge always sends `.free`. If you add an ad-free paid plan, wire StoreKit/entitlement status to `AKAdEligibilityContext.subscriptionStatus`:
    - `.adFreeSubscriber` blocks ads;
    - `.free` and `.subscriberWithAds` allow eligible ads;
    - `.unknown` fails closed.

12. **Placements and refresh behavior.** `AdKitPlacementSlot` loads when it appears or when configuration changes. It does not poll on a timer. Home native is preloaded on enable and app activation; other placements request on appearance. If a slot hits a frequency cap, it retries on the next appearance or configuration change. Add explicit refresh triggers if a screen stays open for a long time.

13. **Provider cleanup (recommended before adding more providers).** `AKAdManager.refreshConsent`, `presentPrivacyOptionsForm`, provider event wiring, and `AKAdPresentationCoordinator.presentFullScreen` still cast to `AKGoogleAdMobProvider`. Google works through these paths, and Listenify Ads can refresh consent through `AKAdConsentHandling`. Non-Google providers can use the SwiftUI fallback for full-screen mock views, but they still need capability protocols for their own consent forms, SDK presentation, and impression/click callbacks before they are production-grade.

---

## 6. Go-live runbook

Follow this order. Keep production flags off until the named step passes.

### Step 1 — Build and test the app on macOS
- Run `xcodegen generate`.
- Resolve Google Mobile Ads 13.13.0.
- Build Debug and Release. Fix compile errors.
- Run `swift test` in Debug inside `OpenTune/AdKit`.
- Confirm Release has no debug controller, mock provider, or override store.

### Step 2 — Complete AdMob setup
- AdMob account approved; payments profile complete.
- App registered for iOS bundle ID `com.opentune.ios`.
- Four ad units created (native, banner, rewarded, interstitial).
- App linked to the App Store listing once published; app readiness review passed.
- Privacy & messaging European and US state messages created and published for the real app.
- No IDFA message unless ATT is intentionally enabled.
- `app-ads.txt` live and verified after the App Store listing has the developer website.

### Step 3 — Put production IDs in Release
- Fill all five `ADKIT_ADMOB_*` values in the `Release` config of `project.yml`.
- Keep Debug on the official test IDs.
- Regenerate the project and inspect the built Info.plist.
- Do not use production IDs in a build that you will click yourself unless test mode is active.

### Step 4 — Publish the flag file with ads still off
- Commit and push `OpenTune/CloudShared/FeatureFlagsList.plist` with all AdKit flags false, `frequency = disabled`, and `provider = automatic`.
- Confirm the raw GitHub URL returns the full plist with all 106 entries and 11 AdKit keys.
- On a test device or Release build, confirm the remote file is accepted and ads remain off. On a clean install, no ATT prompt and no ads should appear.

### Step 5 — Test consent
- Use a non-shipping build with your real AdMob app ID and test ad units or a registered test device.
- Enable advertising in that test build.
- Check the European regulations form appears when required and that declining blocks ads.
- Check the US state message if you target those states.
- Check "Settings → About → Provider Privacy → Manage Ad Privacy Options" appears when Google requires it and opens the form.
- Check ATT is not requested automatically.
- Test that changing consent updates eligibility without restarting when possible. The bridge refreshes consent when the app becomes active.

### Step 6 — Start with one format
- In the remote flag file, set:
  - `com.Listenify.AdKit.isEnabled = true`
  - `com.Listenify.AdKit.nativeAds.isEnabled = true`
  - `com.Listenify.AdKit.frequency = minimal`
  - `com.Listenify.AdKit.provider = automatic`
  - all other format flags still false; kill switch false.
- Push, launch the app, and wait for the flag refresh.
- Confirm the Home native slot shows a real or test ad as expected. Confirm it never shows over player controls, lyrics, auth, permissions, error screens, or CarPlay.
- Also confirm "Ads requested" and suppression reasons in the debug screen (Debug build) or diagnostics.

### Step 7 — Add banner, then full-screen formats
- Turn on `bannerAds` and check Search, Album browsing, and Playlist browsing.
- Wire and check rewarded/interstitial entry points before enabling their flags.
- Do not enable audio, video, or sponsored flags unless the provider and content work in section 5 is finished.

### Step 8 — Test the kill switch
- Set `com.Listenify.AdKit.emergencyKillSwitch.isEnabled = true` in the remote file and push.
- Confirm pending ads cancel, the queue clears, visible ads dismiss, an active audio ad stops, and music playback resumes.
- Confirm debug overrides cannot clear or bypass the kill switch.
- Return it to false only after the test passes.

### Step 9 — Release check
- Build Release with real IDs; install on a non-test device or a test device in test mode.
- Verify flags reach the device from GitHub `main`.
- Verify no debug UI appears in Release.
- Verify Provider Privacy text is accurate and privacy policy URL is live.
- Verify AdMob console shows impressions and no policy issues.

---

## 7. Remote flags reference

File: `OpenTune/CloudShared/FeatureFlagsList.plist` (edit this, then push to GitHub `main`). Constants are in `OpenTune/CloudShared/FeatureFlags.swift`.

Remote validation requires every bundled flag and every bundled top-level key to be present with the right type. It also rejects unknown enum values for `frequency` and `provider`. A malformed file keeps the last valid file or bundled defaults.

| Key | Default | Meaning |
| --- | --- | --- |
| `com.Listenify.AdKit.emergencyKillSwitch.isEnabled` | `false` | Highest priority. When true, all ads stop and debug overrides cannot bypass it. |
| `com.Listenify.AdKit.isEnabled` | `false` | Master ad switch. Also required for every format. |
| `com.Listenify.AdKit.nativeAds.isEnabled` | `false` | Native inline ads. |
| `com.Listenify.AdKit.bannerAds.isEnabled` | `false` | Banner ads. |
| `com.Listenify.AdKit.audioAds.isEnabled` | `false` | Track-boundary audio ads. Still fail closed without monetizable licensed content. |
| `com.Listenify.AdKit.videoAds.isEnabled` | `false` | Video ads. Not supported by the Google adapter. |
| `com.Listenify.AdKit.rewardedAds.isEnabled` | `false` | Rewarded ads. Need an explicit opt-in entry point. |
| `com.Listenify.AdKit.sponsoredContent.isEnabled` | `false` | Enables both `.sponsoredPlaylist` and `.sponsoredRecommendation`. Google does not support these types. |
| `com.Listenify.AdKit.interstitialAds.isEnabled` | `false` | Interstitial ads at natural app transitions. |
| `com.Listenify.AdKit.frequency` | `disabled` | Top-level string. Must be one of: `disabled`, `minimal`, `low`, `balanced`, `high`, `maximum`, `custom`. `disabled` blocks all ads even when the master switch is true. |
| `com.Listenify.AdKit.provider` | `automatic` | Top-level string. Must be one of: `automatic`, `googleAdMob`, `listenifyAds`, `custom`, `mock`, `none`. `mock` works only in Debug. |

Flags refresh at runtime. `AdKitListenifyBridge` observes `.featureFlagsDidChange`, re-applies flags, and refreshes consent and preload when ads are enabled. The app also has a periodic remote refresh; "Refresh Advertisement Configuration" in the debug screen calls the host refresh hook.

**Do not use frequency = `disabled` during a test and expect ads to show.** Check the master switch, the format flag, frequency, and the kill switch together.

---

## 8. Debug screen reference

Access: Debug build → **Settings → Developer → Advertisement Management**. The controller is `AKShowsAdsOnAppManangeController` (UIKit, inside `UINavigationController` via `AKAdvertisementManagementRepresentable`). It is excluded from Release.

Sections:

- **A — Advertisement Controls:** master switch and per-format switches.
- **B — Advertisement Frequency:** preset menu, 0–100% aggressiveness slider, effective rules, custom rule controls.
- **C — Advertisement Provider:** Automatic, Google AdMob, Listenify Ads, Custom, Mock, No Provider; status, init state, formats, last error.
- **D — Advertisement Statistics:** requests, loads, displays, completions, clicks, skips, blocks, failures, fill rate, timings, session counts, current placement.
- **E — Advertisement Testing:** test native/banner/rewarded/interstitial, mock audio, sponsored playlist preview, one-shot failure simulations, reset cooldown, clear queue/cache, reset statistics.
- **F — Eligibility & Privacy:** subscription, content source, monetization eligibility, Apple Music protection, tracking, consent, decision, suppression, kill switch, remote flags, debug override status, privacy summary.
- **G — Configuration Management:** restore defaults, reset debug overrides, export diagnostics, refresh configuration.

Facts to remember:

- Debug overrides live in `UserDefaults(suiteName: "com.Listenify.AdKit.Debug")`, key `com.Listenify.AdKit.Debug.overrides.v1`.
- Debug overrides can turn the master switch, types, frequency, and provider on for testing. They **cannot** bypass the kill switch, consent, Apple Music protection, subscription rules, or provider capabilities.
- "Reset All Debug Overrides" clears the override store. It does not clear the remote kill switch.
- Test actions in section E load from the **mock provider**, not from Google's live SDK. Use real placement slots in a Debug build (with test IDs and debug overrides enabled) to test Google test ads and layout.
- "Export Advertisement Diagnostics" produces a text export without listening history, account information, or personal identifiers.

---

## 9. Where configuration lives

| What | File |
| --- | --- |
| Xcode project definition, build settings, Info.plist properties | `OpenTune/project.yml` |
| Tracked Info.plist | `OpenTune/OpenTune/Info.plist` (placeholders for AdMob values) |
| Remote feature flags and defaults | `OpenTune/CloudShared/FeatureFlagsList.plist` |
| Flag constants and remote validation | `OpenTune/CloudShared/FeatureFlags.swift` |
| App startup, flag mapping, host context, IDs | `OpenTune/OpenTune/Advertising/AdKitListenifyBridge.swift` |
| Placement slot view | `OpenTune/OpenTune/Advertising/AdKitPlacementSlot.swift` |
| Root overlay for full-screen ads | `OpenTune/OpenTune/Advertising/AdKitPresentationHostView.swift` and `Views/RootView.swift` |
| Track-boundary hook and ad playback guards | `OpenTune/OpenTune/Playback/Player.swift` |
| Debug entry | `OpenTune/OpenTune/Advertising/DebugAdManagementEntry.swift` and `Views/AppearanceView.swift` |
| Privacy and licenses text | `OpenTune/OpenTune/Views/Settings/SettingsAboutView.swift` |
| Google adapter and UMP | `OpenTune/AdKit/Sources/AdKit/Providers/AKGoogleAdMobProvider.swift` |
| Listenify Ads provider and HTTP contract | `OpenTune/AdKit/Sources/AdKit/Providers/AKListenifyAdProvider.swift` |
| Eligibility rules | `OpenTune/AdKit/Sources/AdKit/Scheduling/AKAdEligibilityManager.swift` |
| Frequency rules and presets | `OpenTune/AdKit/Sources/AdKit/Core/AKAdConfiguration.swift` and `Scheduling/AKAdFrequencyController.swift` |
| Playback coordination | `OpenTune/AdKit/Sources/AdKit/Playback/AKAdPlaybackCoordinator.swift` |
| Main AdKit API | `OpenTune/AdKit/Sources/AdKit/Core/AKAdManager.swift` |

---

## 10. Troubleshooting

| Symptom | Check |
| --- | --- |
| No ads after turning flags on | Master flag is true; format flag is true; `frequency` is not `disabled`; kill switch is false; frequency limits/cooldown/launch grace have passed; provider is available and configuration valid. |
| Google provider shows "Missing AdMob identifiers" | Fill all five Release IDs. `AKAdUnitIdentifiers.isEmpty` requires app ID plus native, banner, rewarded, and interstitial. |
| Google provider shows "GADApplicationIdentifier..." error | Info.plist placeholder did not resolve, or `GADApplicationIdentifier` does not match the configured application ID. Run `xcodegen generate` and rebuild. |
| Consent stays "Unknown" or "Required — not granted" | Ads are off (consent refresh only runs when enabled), UMP messages are not published/targeted to this app ID, the Debug build is using Google's test app ID, no presenter exists, or the user declined. |
| UMP form does not appear in Debug | Debug uses Google's official test app ID. Use a non-shipping test build with your real app ID and test units/test device. Confirm the message is published, targets the app and region, and advertising is enabled. |
| "Manage Ad Privacy Options" is missing | Google reports `privacyOptionsRequirementStatus` is not `.required`, or consent info was never refreshed because ads are off. That is normal outside regions that require it. |
| ATT prompt never appears | Expected. `allowAutomaticTrackingPrompt` and `allowPersonalizedAds` are false in the bridge. Do not expect ATT unless you intentionally enable it. |
| Sponsored slots stay empty with Google AdMob | Expected. Google capabilities support native, banner, rewarded, and interstitial only. Configure Listenify Ads or a custom provider. |
| Audio ads never appear | Expected for current app content. Local files and YouTube streams are non-monetizable. Audio ads need independently licensed content and a provider that returns an `audioURL`. |
| Rewarded/interstitial debug test does nothing | Test actions load from the mock provider; full-screen presentation from inside the management sheet may need presenter fixes. Check the debug alert message. |
| Real ads show only sometimes or are limited | Frequency rules, AdMob app readiness review, ad fill, or test mode. Check AdMob console status and app-side suppression reasons. |
| Orders/flags do not update | Remote file is stale, missing keys, has wrong types, or has an invalid `frequency`/`provider` string. Check the raw GitHub URL and compare with the local plist. |
| Debug overrides persist after changing remote flags | Open Advertisement Management → Configuration Management → Reset All Debug Overrides. |
| Ads appear on device but not in Release | Release IDs missing, UMP consent, flags off, app readiness not approved, or the provider is set to a debug-only option. |

---

## 11. Reference shelf

Read these before working on ads or store submission. Google console labels can change; these links were checked in December 2026.

### Google AdMob

- Getting started guide: <https://support.google.com/admob/answer/15948559>
- Set up an app in AdMob: <https://support.google.com/admob/answer/9989980>
- App readiness review: <https://support.google.com/admob/answer/10564477>
- Link an app to an app store: <https://support.google.com/admob/answer/10037806>
- Find and copy an app ID or ad unit ID: <https://support.google.com/admob/answer/7356431>
- Set up `app-ads.txt`: <https://support.google.com/admob/answer/9363762>
- iOS `app-ads.txt` guide: <https://developers.google.com/admob/ios/app-ads>
- Check `app-ads.txt` status: <https://support.google.com/admob/answer/9788846>
- iOS SDK quick start: <https://developers.google.com/admob/ios/quick-start>
- Enable test ads: <https://developers.google.com/admob/ios/test-ads>
- How to test your ads: <https://support.google.com/admob/answer/9388275>
- Steps to getting paid: <https://support.google.com/admob/answer/3001017>
- Privacy & messaging overview: <https://support.google.com/admob/answer/10107561>
- UMP SDK for iOS: <https://developers.google.com/admob/ios/privacy>
- European regulations message: <https://support.google.com/admob/answer/10113207>
- US state regulations message: <https://support.google.com/admob/answer/10860309>
- IDFA explainer and ATT: <https://developers.google.com/admob/ios/privacy/idfa>
- Consent revocation / privacy options: <https://developers.google.com/admob/ios/privacy/gdpr>
- SKAdNetwork setup: <https://developers.google.com/admob/ios/privacy/strategies>
- Available ad formats: <https://support.google.com/admob/answer/6128738>

### Apple

- App Store Review Guidelines: <https://developer.apple.com/app-store/review/guidelines/>
- App privacy details on the App Store: <https://developer.apple.com/app-store/app-privacy-details/>
- App Tracking Transparency: <https://developer.apple.com/documentation/apptrackingtransparency>
- MusicKit documentation: <https://developer.apple.com/documentation/musickit>

### This repository

- AdKit implementation notes: [AdKitImplementation.md](../../../AdKitImplementation.md)
- Bridge: [AdKitListenifyBridge.swift](../../OpenTune/Advertising/AdKitListenifyBridge.swift)
- Google adapter: [AKGoogleAdMobProvider.swift](../Sources/AdKit/Providers/AKGoogleAdMobProvider.swift)
- Listenify Ads adapter: [AKListenifyAdProvider.swift](../Sources/AdKit/Providers/AKListenifyAdProvider.swift)
- Eligibility rules: [AKAdEligibilityManager.swift](../Sources/AdKit/Scheduling/AKAdEligibilityManager.swift)
- Remote flags: [FeatureFlagsList.plist](../../CloudShared/FeatureFlagsList.plist)
- Project settings: [project.yml](../../project.yml)
- Privacy and license screens: [SettingsAboutView.swift](../../OpenTune/Views/Settings/SettingsAboutView.swift)

---

## 12. Known gotchas and decisions

- **Apple Music is protected unconditionally.** Do not add a flag or debug override to bypass it. `AKAdEligibilityManager` rejects Apple Music, Apple Music library, MusicKit catalog, unknown content, and non-monetizable playback sources for playback-coupled formats.
- **Unknown content is blocked for all formats.** UI placements must identify themselves as `.firstParty`; the bridge does this when no song is playing.
- **Prohibited placements cannot be enabled.** Lyrics, player controls, authentication, permission dialogs, error recovery, and CarPlay are rejected by the model and eligibility check.
- **Debug cannot bypass safety rules.** Overrides only change enable switches, type switches, frequency, and provider preference. Kill switch, consent, licensing, subscription, and provider capability still apply.
- **Frequency preset `disabled` blocks everything.** Enabling a format flag alone is not enough.
- **The emergency kill switch is server controlled.** It always wins over local debug overrides and configuration.
- **Google requests are non-personalized by default.** `AKGoogleAdMobProvider.makeRequest(for:)` adds `npa=1` through `Extras.additionalParameters` unless `allowPersonalizedAds` is explicitly enabled and the request allows personalization. The bridge keeps it off.
- **Debug test actions use the mock provider.** They are useful for AdKit state tests, not for verifying Google creative rendering or fill.
- **`AKListenifyAdProvider` is not usable yet.** No service is attached, bridge configuration does not set an endpoint, and no host consent source is wired, so consent stays `.unknown` and blocks it.
- **The project was never compiled here.** Assume there may be Swift 6 actor-isolation or Google SDK API fixes needed on macOS. Fix compile errors on macOS before treating any runtime result as final.

---

## 13. Final acceptance checklist

Copy this list when you return to the project:

- [ ] `xcodegen generate` succeeded after latest file additions.
- [ ] `swift test` passed in `OpenTune/AdKit` (Debug).
- [ ] App target built in Debug and Release.
- [ ] Release binary has no debug controller, debug entry, mock provider, or debug override store.
- [ ] All five Release `ADKIT_ADMOB_*` values are real and resolved in Info.plist.
- [ ] Debug still uses only official Google test IDs.
- [ ] `global_feature_flags` in the database has all 11 AdKit keys; bundled `FeatureFlagsList.plist` stays the fallback.
- [ ] AdMob app is registered for `com.opentune.ios`, linked to the App Store, and readiness review is approved.
- [ ] Native, banner, rewarded, and interstitial ad units exist.
- [ ] European and US state messages are published (if serving those regions); no IDFA message unless ATT is intentionally enabled.
- [ ] `app-ads.txt` is live and verified.
- [ ] UMP form, consent decline, and privacy options entry work on a test device.
- [ ] ATT is not requested automatically.
- [ ] Provider Privacy text, privacy policy URL, and App Store privacy answers are accurate.
- [ ] Native and banner placements verified on device.
- [ ] Rewarded/interstitial production entry points built and verified, or their flags stay off.
- [ ] Sponsored, video, audio, and custom formats have a real provider and licensed content, or their flags stay off.
- [ ] Subscription status wiring done, or confirmed no paid tier.
- [ ] Localization catalog updated.
- [ ] Kill switch tested and documented for operations.
- [ ] Legal/App Store review completed for content and placements.
