# WatchFaceKit Native Installation Fix

This document records the audit, the root cause of the native installation readiness failure, the new template and distribution architecture, the native installation flow, customization classification, test status, and the remaining blockers.

Status date: 2027-01-01. Compilation, automated tests and backend deployment status are recorded in section 11 (updated after the macOS build session). No genuine `.watchface` file exists in the repository and no physical-device installation has been performed. Native installation is therefore **not production-ready yet**.

## 1. Root cause of the original readiness failure

The Add to Apple Watch screen computed two readiness rows from the selected template and the file system:

- **Validated .watchface template for this preset** — came from `WFKTemplateEngine` / `WFKCompatibilityEngine`, which treated a registered `WFKNativeTemplateDescriptor` as a native template whenever it had a safe file name with a `.watchface` suffix and a non-empty file name string.
- **Template file available on this iPhone** — came from checking that a file for that descriptor actually existed in the app's `native/` storage.

The failure had one primary cause and several contributing gaps:

1. **No `.watchface` files existed anywhere.** The repository, the app bundle, the resource build phases, the App Group and the local `native/` directory contained zero genuine exports. Nothing could make the file check pass.
2. **Metadata was mistaken for a resource.** `WFKNativeTemplateDescriptor` only stored `fileName` and `fileSizeBytes`; it had no resource locator, checksum, face family, watchOS requirement, supported complication families, distribution source or validation result. Registering a descriptor did not make a package available, and the app had no way to prove a package was unmodified.
3. **No bundled template source and no trusted remote source.** There was no bundled manifest or template provider, no manifest/download/cache/integrity layer, and no backend distribution endpoint. Only a manual `.watchface` import (or watch transfer) could ever create a template, so ordinary users had no path to installation.
4. **No structured state machine.** Readiness was a set of booleans evaluated ad hoc in the view, with no resolution, preparation, download, validation, cancellation or recovery states.
5. **Watch-side-only install path.** `CLKWatchFaceLibrary` was called only by the watch app after a file transfer. The documented API is also available on iPhone, and the iPhone path was not wired.

Ruled out during the audit:

- **Identifier mismatch.** All 25 presets use `com.listenify.face.<slug>`; the catalog covers all 25 preset identifiers (checked by script). The widget extension uses `com.opentune.ios.watch.widgets.watchface` and `.watchface.configurable`.
- **Compatibility check wrongly rejecting templates.** `evaluateNativeInstallation` passes for paired, known Apple Watch SE (2nd generation) on watchOS 9+, but only after a template is found. Missing files, not compatibility rules, caused "Not Yet".
- **Resource path typo in an existing target.** There were no resources to misplace. The new `NativeTemplates`, `TemplateManifests` and `TemplatePreviews` folders are now referenced in `OpenTune/project.yml`; the generated `.xcodeproj` must be regenerated on macOS with `xcodegen generate`.
- **Feature flag or native support switch.** `com.Listenify.CreateWatchFace.isEnabled` was on and the old manager did not disable installation; it simply had no resource to install.
- **Missing complication identifiers.** The complication kinds and widget kinds exist in source. Their availability on an exported face depends on Apple's distribution rules (see section 9), which restrict templates that reference Listenify complications in development builds.

## 2. Apple API findings

Documented behavior used by this implementation (no private APIs, no invented file format):

- **Installation.** `CLKWatchFaceLibrary().addWatchFace(at:completionHandler:)` (ClockKit, watchOS 9+/iOS 14+ on iPhone) accepts a local URL to a `.watchface` package exported by Apple's Watch app. The system shows its own confirmation UI; completion reports only whether the request was accepted. There is no documented API to list, activate, edit or delete watch faces, and success does **not** mean the face is active.
- **Errors.** The completion error uses `CLKWatchFaceLibrary.ErrorDomain` (string value `CLKWatchFaceLibraryErrorDomain`) with `CLKWatchFaceLibrary.ErrorCode` as declared in the installed SDK (`iPhoneOS27.3.sdk` / `WatchOS27.3.sdk`, `CLKWatchFaceLibrary.h`): 1 not a file URL, 2 invalid file, 3 permission denied, 4 face not available, 5 no URL. `WFKClockKitWatchFaceInstaller` maps these codes to `WFKNativeSystemInstallError` and `WFKNativeInstallationFailure` (`noURL` maps to `.notFileURL`); `WFKNativeInstallationDiagnostics` records the raw domain and code. The Swift symbol names were typechecked against both SDKs on macOS on 2027-01-01.
- **Customization.** There is no documented API to programmatically author or customize a `.watchface` file. A developer must configure the face in Apple's Watch app, add the app's own WidgetKit complications, and export the face through Apple's sharing sheet. Colors, typography, clock style, background photo selection and complication placement are native face properties that cannot be set by Listenify after export.
- **Complications.** Exported faces can reference the app's own WidgetKit complication kinds. Apple's documented distribution rules mean complications from the app generally appear only on faces shared from TestFlight/App Store builds; development-signed builds are limited (in practice, faces using only Apple's own complications are the safe development-build case). Listenify never fabricates extension bundle identifiers to work around this.
- **User interaction.** Installation always requires an explicit user tap in Listenify and then Apple's own confirmation. WatchConnectivity is not required for installation; it remains for design sync and Watch Face Mode.
- **Photos.** No documented API turns an arbitrary image into a Photos face. Listenify exports a prepared watch-size JPEG and guides the user through saving it and choosing it in Apple's Watch app Photos face.

## 3. Template registry architecture

Core (`Sources/WatchFaceKitCore`):

| File | Responsibility |
|---|---|
| `Native/WFKNativeTemplateRegistry.swift` | Authoritative template metadata: stable template id, associated preset ids, face family, resource file name, resource version, minimum watchOS, known hardware compatibility, supported complication configuration, distribution source, SHA-256 checksum, preview asset, customization capabilities, validation status, installation restrictions, release status/channel. Also manifest codec and registry lookup. Additive `Codable` decoding keeps old descriptors loading. |
| `Native/WFKNativeTemplateValidator.swift` | Validates a concrete resource (single file or directory package): exists, readable, safe name, non-empty, size limit, checksum present and matching. Statuses: `unvalidated`, `missingResource`, `missingChecksum`, `invalidResource`, `integrityMismatch`, `validated`. |
| `Native/WFKNativeTemplateProvider.swift` | Locators and manifest providers: bundled resources, cached downloads, user-imported files. Catalog helper decodes `bundled-templates.json` and `template-catalog.json`. |
| `Native/WFKNativeTemplateResolver.swift` | Resolves a preset with the priority **bundled validated → cached validated → remote trusted (automatic download) → previously imported validated user template → none**. Evaluates device and watchOS compatibility, availability, integrity, update availability, revoked/draft/deprecated rules, and returns structured results with issues. |
| `Native/WFKNativeCustomizationCoordinator.swift` | Classifies design properties as directly native, preconfigured variant, manual Watch app, Watch Face Mode only, or unsupported; emits design-only notices. |
| `Native/WFKNativeInstallationCoordinator.swift` | Two-step request/confirm installation coordinator: feature flag check, template resolution, re-validation at confirmation time, duplicate-installation prevention, generation guard, cancellation, retry/reset, injected installer. |
| `Native/WFKNativeInstallationState.swift` | The state machine and user-facing failure mapping (from `WFKError`, `URLError`, `CancellationError`, and `WFKNativeSystemInstallError`). |
| `Native/WFKNativeInstallationDiagnostics.swift` | Sanitized diagnostic snapshot: preset id, resolved template id, source, file name, sanitized path, availability, integrity, compatibility, version, download status, installation state, system error domain/code, complication registration status, and sanitized JSON export. Never includes tokens or credentials. |

A template is **not** installable because it exists in a registry. `WFKNativeTemplateResolver` requires a real resource, a matching checksum and passing compatibility before `isInstallable` can be true.

## 4. Template distribution architecture

Platform shared (`Platform/Shared/Distribution`, compiled for iOS and watchOS):

- `WFKTemplateManifestManager` — fetches and caches the catalog manifest. The base URL and publishable key come from `Info.plist` (`PKSUPABASEURL`, `PKSUPABASEANONKEY`). Request URLs are always constructed from this trusted configuration; URLs inside a manifest are never followed. Offline falls back to the cached manifest.
- `WFKTemplateDownloadManager` — downloads from the trusted URL only, with progress, request deduplication, cancellation, retry with backoff, network-interruption recovery, offline reuse and checksum verification before the file is handed to the cache.
- `WFKTemplateCacheManager` — stores verified templates under `TemplateCache/` in Application Support with an `index.json`; writes are atomic, corrupted entries are removed, capacity/pruning and clear are supported. Cached templates remain usable offline.
- `WFKTemplateDistributionManager` — `@MainActor` orchestration of manifest, cache and download for the UI; publishes download progress and clear-cache.
- `WFKNativeTemplateManager` (`Platform/Shared/Native`) — runtime glue: bundled manifest load, user imports, cache index, resolver invocation, auto-download preparation, offline fallback, backfilling legacy imported descriptors with checksums, diagnostics, developer import, cache clearing/revalidation, and reporting validated templates to `WFKManager.validatedNativeTemplates`. `WFKTemplateEngine` only sees validated templates.

Backend (`PaidKit/supabase`):

- Migration `migrations/20270101000000_watch_face_templates.sql` creates `pk_private.watch_face_templates` (template id, version, presets, face family, file metadata, sha256, minimum watchOS, supported models/families, capabilities, restrictions, preview, release status/channel, physical-validation fields, storage paths, audit columns) and the private storage bucket `watch-face-templates` under `native/<family>/<id>/v<version>/` and `previews/<family>/<id>/v<version>/`. The migration is additive; existing schemas are untouched. RLS plus revoked grants keep anon/authenticated users out of the table; only the Edge Function's server-side service-role runtime reads it, and **no service-role key is present in the iOS, watchOS or Management code**.
- `functions/watch-face-templates/index.ts` (Deno, `verify_jwt: false` in `config.jsonc`):
  - Public read-only: `GET /v1/catalog?channel=…`, `GET /v1/templates/:id/v:version/download`, `GET /v1/templates/:id/v:version/preview`. Only published (or explicitly allowed) versions are served; revoked/disabled/draft content is never offered. Downloads proxy the stored bytes after re-checking size and SHA-256. Rate limits use the client IP.
  - Admin only (Supabase Auth session plus `pk_admin_roles` admin check): `POST /v1/admin/templates` with actions `list`, `upload-url`, `register`, `preview-url`, `publish`, `deprecate`, `disable`, `revoke`, `mark-physical`. Registration downloads the stored object again and rejects size/checksum mismatches. Publishing is immutable per version and re-verifies stored bytes. Physical-device validation is a separate recorded field and never inferred from upload or checksum success.

Management app (`PaidKit/Management/Sources/ListenifyManagement`): new **Watch Face Templates** section (`Managers/WatchFaceTemplatesManager.swift`, `Views/WatchFaceTemplatesView.swift`). Admins can list versions, pick a genuine `.watchface` file and optional preview, compute SHA-256 locally (CryptoKit), obtain a signed upload URL, upload, register, publish, deprecate, disable, revoke, and record physical-device validation with notes. The UI states that registration, integrity verification and physical-device validation are distinct.

Deployment steps (developer, with Supabase CLI credentials):

```bash
supabase db push
supabase functions deploy watch-face-templates
```

## 5. Resource packaging requirements

- `OpenTune/WatchFaceKit/Resources/NativeTemplates/` — `modular/`, `photos/`, `analog/`, `other/` (digital family) plus flat fallback. Genuine `.watchface` exports only.
- `OpenTune/WatchFaceKit/Resources/TemplateManifests/template-catalog.json` — the 5 planned templates covering all 25 presets. Every entry is `draft`, `missingResource`, `sha256: null`, `fileSizeBytes: 0`, `requiresPhysicalDeviceValidation: true`. This is a plan, not a claim of availability.
- `OpenTune/WatchFaceKit/Resources/TemplateManifests/bundled-templates.json` — generated by `OpenTune/tools/register_watchface_templates.py`; currently empty (`templates: []`) because no files exist. The tool never fabricates entries, computes the same fingerprint as the app (including directory packages), reports missing files, and has `--dry-run`, `--check` and `--strict`.
- `OpenTune/WatchFaceKit/Resources/TemplatePreviews/` — optional preview images named after each `previewAssetName`.
- `OpenTune/project.yml` adds all three folders to the `OpenTune` target as folder resources. The watch target does not bundle templates; the watch app shares the distribution code and still supports local installation from its own `native/` directory.
- Without bundled resources (`Bundle.main` lookup failure), the locator returns empty results and the UI reports unavailable rather than crashing. Missing previews are never represented as native previews: the screen labels its canvas as the Listenify design preview and lists the template's known contents.

## 6. Native installation flow and state machine

`WFKNativeInstallationState`: `idle`, `resolvingTemplate`, `checkingCompatibility`, `checkingLocalResources`, `downloadingTemplate`, `validatingTemplate`, `readyToInstall`, `awaitingUserAction`, `installing`, `installationRequestSucceeded`, `cancelled`, `unsupported`, `failed`. Every state has user-facing copy, and failure kinds carry recovery actions (retry, manage cache/connection, choose alternative, open Connect).

Flow:

1. `WFKNativeInstallationModel` (iOS, `@MainActor`) drives `WFKNativeInstallationCoordinator` for the selected preset and device. Preparation runs through the structured states; downloads are delegated to the distribution stack with progress, cancellation and retry.
2. `WFKNativeTemplateResolver` picks the best validated source. Remote candidates trigger automatic preparation; existing cached copies are reused offline; corrupted downloads are discarded and retried; concurrent requests are deduplicated.
3. Ready state shows preview, name, connected watch info, compatibility, supported native customization summary and a prominent **Add to Apple Watch** button. Unsupported state explains why and offers compatible alternatives, photo workflow and Watch Face Mode. Recoverable errors offer Retry and a recovery action. The old readiness checklist is replaced by expandable diagnostics.
4. Tapping Add enters confirmation (`awaitingUserAction`, explicit user intent). Confirmation re-resolves and re-validates the file (exists, readable, size, SHA-256), recomputes compatibility, refuses duplicate/concurrent installs and invokes `CLKWatchFaceLibrary().addWatchFace(at:)` from the iPhone via `WFKClockKitWatchFaceInstaller`.
5. Completion maps to `installationRequestSucceeded`, `cancelled` or `failed` with sanitized system error domain/code. The interface states the request was sent to Apple's Watch app for confirmation and never claims the face is active. The watch app's `WFKInstallationManager` now uses the same shared installer.
6. Manual `.watchface` import remains under **Advanced** on the installation screen, behind validation, checksum fingerprinting, explicit confirmation, storage in `native/` and `WFKNativeTemplateManager.revalidate()`.

## 7. Customization classification

`WFKNativeCustomizationCoordinator` classifies each property:

| Class | Examples |
|---|---|
| Directly supported native configuration | Choosing the preset's native face family/template, complication slots the template provides, choosing which Listenify complication kind goes in a slot (within native limits). |
| Available through a preconfigured template variant | A different exported template variant for the same preset (for example a minimal face with no complications). Multiple variants per preset are supported by the registry/resolver. |
| Requires manual customization in Apple's Watch app | Native colors, clock style/typography, background photo selection, native complications not present in the template. |
| Supported only through Listenify Watch Face Mode | Album/artist/playlist artwork and dynamic artwork, gradients/overlays/blur, Listenify typography/clock drawing, animations, in-app interaction. |
| Unsupported | Properties with no native representation at all; they remain in the saved Listenify design. |

The editor uses the live validated template, shows design-only notices when options cannot be installed natively, and never silently discards a design property: the saved design is unchanged, and the installation screen explicitly distinguishes "Listenify design preview" from the known contents of the native template.

## 8. Photo-based workflow

`WFKPhotoFaceExportManager` renders the design's artwork with existing `WFKArtworkEngine` and palette overlay into a watch-size JPEG in Exports. `WFKPhotoFaceGuideView` explains the supported route: share/save the image to Photos via the system share sheet (Save Image), then add a Photos face in Apple's Watch app and choose the image. It does not create a `.watchface` package, does not claim a native face was installed, and requests no photo-library permission. The existing artwork picker keeps its system `PhotosPicker` for user-chosen images. Artwork remains subject to the same licensing limits as elsewhere in Listenify: user-provided images only for custom artwork; third-party catalog artwork is not embedded into shared exports.

## 9. Complication distribution requirements

- Widgets: `WFKWatchFaceComplicationWidget` (kind `com.opentune.ios.watch.widgets.watchface`, static, watchOS 9+) and `WFKConfigurableComplicationWidget` (kind `… .watchface.configurable`, App Intent, watchOS 10+). Both render accessory circular, rectangular, inline and corner families from the App Group snapshot; launch-only deep links. Target bundle `com.opentune.ios.watch.widgets`, App Group `group.com.opentune.ios`.
- Exported faces can reference these complications only if the face was exported from a build whose complication extension is recognized by Apple. Faces containing Listenify complications require TestFlight or App Store distribution; development-signed builds should use templates with only Apple's own complications (`modular-minimal`, `photos` in the catalog). The catalog marks `requiresAppStoreDistribution` accordingly.
- `WFKNativeTemplateManager.complicationRegistrationStatus` inspects the built app bundle at runtime to report whether the widget extension is present; it does not fabricate identifiers. Real verification requires a device/simulator build.
- Templates using Listenify complications are still only "requested": the user can add them manually through Apple's face editor, and installation success says nothing about activation.

## 10. Physical-device test instructions

Required hardware: Mac with Xcode, iPhone with a development/TestFlight/App Store Listenify build installed, paired Apple Watch SE (2nd generation) on watchOS 9 or later (watchOS 10+ for modular/analog/digital templates). Start with `modular-minimal` or `photos` (Apple complications only) to validate the pipeline before testing Listenify-complication templates.

1. Export a genuine template through Apple's Watch app sharing sheet and place it in `Resources/NativeTemplates/<family>/`. Run `python3 OpenTune/tools/register_watchface_templates.py` (see `WatchFaceKit-TemplateAcquisition.md`).
2. `cd OpenTune && xcodegen generate`, then build and install the `OpenTune` app on the iPhone and the `ListenifyWatch` app on the watch.
3. Connect the Apple Watch, enable the feature flag, open **Create Watch Face** and select the registered preset.
4. Open **Add to Apple Watch**. Confirm automatic template preparation reaches ready (bundled, or downloaded if testing remote distribution). Check download progress/cancel/retry and airplane-mode cached/offline reuse.
5. Expand diagnostics (DEBUG) and confirm template id, source, sanitized path, checksum status, compatibility, watchOS requirement and complication registration status.
6. Tap Add to Apple Watch and confirm explicitly. The system confirmation appears; accept it.
7. On the watch, confirm the watch face appears in the face gallery/current face switcher and verify it matches the advertised native contents/preview.
8. Verify each Listenify complication slot renders, deep links open the right screen, privacy modes redact properly, and the complication shows the "Off" state when the feature flag is off.
9. Check that the saved Listenify design is unchanged, Watch Face Mode still works on the SE (no Always-On Display), and WatchConnectivity sync still works.
10. Repeat with the remote distribution path: deploy backend, register/upload/publish via Management, record the physical validation result with notes after the test above. Report the device model, watchOS version, build type, template version and result. Only then mark a template physically validated.

## 11. Automated tests and static verification

New XCTest files (Foundation-only Core, injected mock installer/preparer):

- `WFKNativeTemplateInfrastructureTests.swift` — SHA-256 vectors, file/directory fingerprints, integrity validator statuses, manifest codec, legacy descriptor decoding, registry lookup, provider/resolver fixtures.
- `WFKNativeTemplateResolverTests.swift` — bundled/cached/remote/user-imported priority, missing resource, missing checksum, tampered integrity, incompatible watchOS, revoked/draft/deprecated handling, update detection, multiple variants.
- `WFKNativeInstallationCoordinatorTests.swift` — state transitions, explicit confirmation, duplicate prevention, generation/cancellation, retry, failure mapping (ClockKit domain codes, `WFKError`, `URLError`), feature-flag blocking, re-validation before install, diagnostics output.
- `WFKNativeCustomizationAndDiagnosticsTests.swift` — customization classification/issues/design-only notices, diagnostics snapshot fields and sanitization.

### macOS build and test results (2027-01-01)

Mac: macOS 27.4, Xcode 27.3, Swift 6, xcodegen 2.49.0.

- `cd OpenTune && xcodegen generate` — passed; regenerated `OpenTune.xcodeproj` (19 files changed by the first-pass fixes below).
- `cd OpenTune/WatchFaceKit && swift build` — passed with no warnings.
- `swift test --package-path OpenTune/WatchFaceKit` — **63 tests, 0 failures** (WFKPresetCatalogTests, WFKRecommendationTimelineTests, WFKPackageAndCodecTests, WFKNativeTemplateInfrastructureTests, WFKNativeTemplateResolverTests, WFKNativeInstallationCoordinatorTests, WFKNativeCustomizationAndDiagnosticsTests, and existing Core suites). These use a mock installer; passing tests do not prove physical installation.
- `xcodebuild -project OpenTune.xcodeproj -scheme OpenTune -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO` — **BUILD SUCCEEDED** (builds the app, widgets, share extension and watch targets). Do not add `-sdk iphonesimulator`: that overrides the watch targets' SDK and breaks the watch-only widget files.
- `xcodebuild -project OpenTune.xcodeproj -scheme ListenifyWatch -sdk watchsimulator -destination 'generic/platform=watchOS Simulator' build CODE_SIGNING_ALLOWED=NO ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO` — **BUILD SUCCEEDED** (watch app + `ListenifyWatchWidgets` extension).
- `cd PaidKit/Management && swift build` — **Build complete**, no errors or warnings in the new Watch Face Templates manager, view or API client.
- ClockKit symbol check: a temporary Swift file using `CLKWatchFaceLibrary.ErrorDomain`, `CLKWatchFaceLibrary.ErrorCode` cases (`.notFileURL`, `.invalidFile`, `.permissionDenied`, `.faceNotAvailable`, `.noURL`) and `addWatchFace(at:completionHandler:)` typechecked against `iPhoneOS27.3.sdk` (iOS 17 target) and `WatchOS27.3.sdk` (watchOS 9 target).

Compiler fixes made during this pass:

- `WFKNativeTemplateRegistry`: `public var supports(model:)` → `func` (syntax error).
- `WFKTemplateIntegrityValidator.verify`: local `fingerprint` shadowed the `fingerprint(at:)` method; renamed to `resourceFingerprint` and called `Self.fingerprint(at:)`.
- `WFKNativeTemplateValidator`: fixed `guard let size` used in its own `else` branch.
- `WFKNativeInstallationState`: `URLError.Code(rawValue:)` is non-failable; exhaustively mapped the new `WFKError.importUnsafePath` / `.importUnreadable` cases.
- Removed warnings in `WFKColorPalette`, `WFKRecommendationEngine` and `WFKError`.
- `WFKClockKitWatchFaceInstaller`: real SDK domain `CLKWatchFaceLibrary.ErrorDomain` and codes 1–5 (`noURL = 5` mapped to `.notFileURL`).
- `WFKTemplateDownloadManager`: moved `[weak self]` into the progress closure to satisfy Swift 6 sendability.
- `WFKNativeTemplateManager`: `WFKTemplateResolver` → `WFKNativeTemplateResolver`; `refreshManifest(forceRefresh:)` label; replaced nonexistent `Bundle.builtInPlugIns` with the app's `PlugIns` directory.
- Real behavior bugs fixed after test failures: artwork filename no longer leaks when privacy is `.initialsOnly` (`WFKTimelinePlanner`); the resolver now prefers a published local template over a deprecated local copy (`WFKNativeTemplateResolver.select`); diagnostics report the actual resource file name from the resolved URL (`WFKNativeInstallationDiagnostics`).
- Test fixtures updated to real complication family names (`.circular`, `.inline`), real ClockKit error code 4, a `@MainActor` test helper, and a validated descriptor for the ready resolution fixture.

Backend deployment (2027-01-01):

- Linked project: ListenifyPro (`hgsnppteyotryzcslzvt`, production).
- `cd PaidKit/supabase && supabase db push --remote --yes` — applied migration `20270101000000_watch_face_templates.sql` (table + private storage bucket).
- `supabase functions deploy watch-face-templates --yes` — deployed function `watch-face-templates`.
- Live route checks with the app's publishable key:
  - `GET /functions/v1/watch-face-templates/v1/catalog?channel=production` → HTTP 200, `templates: []` (no draft, disabled, revoked or unpublished template is served).
  - `GET …/v1/templates/com.listenify.template.modular/v1/download` → HTTP 404 `TEMPLATE_NOT_FOUND`.
  - `POST …/v1/admin/templates` without an admin session → HTTP 401 `ADMIN_AUTH_REQUIRED`.
- No `service_role` / `SERVICE_ROLE` key or reference exists in the iOS app, watch app, widget extension or Management sources (grep over `OpenTune/WatchFaceKit`, `OpenTune/OpenTune`, `OpenTune/ListenifyWatch`, `OpenTune/OpenTuneWidgets`, `PaidKit/Management/Sources`; only documentation text mentions the role).
- Admin routes with a real admin session were not exercised (no admin test account was used in this pass).

Genuine templates and physical verification (2027-01-01):

- `python3 OpenTune/tools/register_watchface_templates.py --dry-run`, without flags, and `--check --strict`: **0 of 5 templates present**; all 5 reported `MISSING`; `--check` passes (manifest matches the empty disk state), `--check --strict` exits 1 as designed. `bundled-templates.json` contains `templates: []`.
- Missing files: `NativeTemplates/modular/Listenify-Modular.watchface`, `NativeTemplates/modular/Listenify-Modular-Minimal.watchface`, `NativeTemplates/photos/Listenify-Photos.watchface`, `NativeTemplates/analog/Listenify-Analog.watchface`, `NativeTemplates/other/Listenify-Digital.watchface`.
- Physical device: `xcrun devicectl list devices` shows Dylan's iPhone (`00008150-001A39AE2293401C`) available and Dylan's Apple Watch SE (`00008301-889779AE34D3C02E`, Watch6,11) paired but **unavailable** (not connected). No `.watchface` file exists, so no native installation was attempted or verified on hardware. The installation success path remains mock-tested only.

Static checks actually run on 2027-01-01 (before macOS):

- `python3 -m py_compile OpenTune/tools/register_watchface_templates.py` — passed.
- `python3 OpenTune/tools/register_watchface_templates.py --dry-run` — passed; reported **0 of 5** templates present and listed all 5 as `MISSING`; wrote nothing.
- `python3 OpenTune/tools/register_watchface_templates.py --check` — passed; `bundled-templates.json` matches disk (empty).
- JSON parse of `template-catalog.json` and `bundled-templates.json` — valid; catalog covers all 25 preset slugs with no gaps or extras; all entries are `draft`/`missingResource`/`sha256: null`.
- `config.jsonc` (JSONC-tolerant parse) — valid; `watch-face-templates: { verify_jwt: false }` present.
- `node --check` on the Edge Function (copied to `.mts`, Node 24 type stripping) — passed.
- Delimiter scan on all new Swift/TS files — balanced; no `service_role` / `SUPABASE_SERVICE_ROLE` references in WatchFaceKit or Management code.
- Not verified: Swift type checking, Swift 6 concurrency diagnostics, ClockKit symbol spellings, SwiftUI previews, xcodeproj regeneration, backend deployment, Deno type checking.

## 12. Remaining blockers

1. **No genuine `.watchface` files.** Native installation stays unavailable for every preset until a developer exports the 5 templates from Apple's Watch app, places them in `Resources/NativeTemplates/`, runs the registration tool, and tests on hardware. This is the main blocker and is reported as such by the tool and UI.
2. **Physical-device validation not done.** No template is marked validated on hardware. The paired Apple Watch was unavailable during this pass, and no genuine template exists. Only the developer can perform the workflow in section 10.
3. **Admin backend flow not exercised with a real admin session.** Public catalog/download and unauthenticated admin rejection were verified live; upload, register, publish, deprecate, disable, revoke, preview and mark-physical were not run against the live project because no genuine template or admin test session was used.
4. **Complication distribution.** Templates referencing Listenify complications require a TestFlight/App Store build; local development builds cannot verify that path.
5. **Device build/install status.** See the delivery result in the final report; the simulator builds of the app, widget extension and watch app all succeeded on macOS with Xcode 27.3.
