# Kokoro-82M Neural DJ Voice — Progress Log

Launch: OpenTune Kokoro-82M Neural DJ Voice (on-device neural DJ voice).
Base commit: `4c97a880` (remote main as of 2026-12-03; the launch brief's
original base `a96d9db6` was superseded first by `d2534e39` — the
system-player Next/Previous fix — and then by `4c97a880`, the Music Haptics
button. See "Incident" below.)
Started: 2026-12-03. Coordinator + parallel slice writers (A–E).
Status: slice E (tests + licensing + docs) complete and reconciled to the
landed Core types the same day; slices A–D are mid-flight — see "Slices"
and "Compile blockers". Nothing in this log has been compiled or executed
on this VM: there is no Swift toolchain here.

## Incident — 2026-12-03: `git reset --hard` wiped uncommitted Kokoro edits

A separate Music Haptics agent landed on main at `4c97a880` and then ran
`git reset --hard origin/main` on this live-shared checkout. The reset wiped
other writers' UNCOMMITTED edits to tracked files — DJView, MacSettingsView,
Player, AppearanceView, BackupSettingsCollector (and DJSession.swift) —
which git cannot recover. The edits were re-applied from the writers' own
context afterwards. Untracked DJVoice work survived, including every slice-E
file in this log. Rules going forward: never run `git reset --hard` (or any
git write) on this shared checkout; slice E owns no tracked-file edits and
needed no re-application.

## Decisions — Dylan, 2026-12-03 (recorded, not provisional)

These replace the three "owed" questions from the original brief. They are
Dylan's decisions, made 2026-12-03.

1. **Full multilingual catalog from day one, NOT English-first.** All 54
   v1.0 voices ship synthesizable: en-US (20), en-GB (8), Spanish (3),
   French (1), Hindi (4), Italian (2), Japanese (5), Brazilian Portuguese
   (3), Mandarin Chinese (8). The English-only carve-out in the original
   brief is dead; catalog tests assert every voice is synthesizable.
2. **Model distribution: ON-DEMAND download, and the model is OPTIONAL.**
   Users do NOT need it; DJ works without it. DJ settings carries an option
   titled exactly "Use Voice Model for DJ", default OFF. Slice E tests pin
   the OFF default through the `djvoice.useVoiceModel` key the settings
   views read; the exact-title assertion could NOT be written as a Core
   test because the title is a string literal in the SwiftUI views, not a
   constant — see "Gaps".
3. **NEVER reference the model name in the UI.** No user-facing string may
   contain "Kokoro", "Kokoro-82M", or any model name. Slice E tests assert
   this over catalog display names, built-in profile names, feedback action
   titles, and language display names. Internal identifiers and developer
   docs (including this log and `THIRD-PARTY-NOTICES.md`) may — and should —
   use the real name.
4. **Inference route: DELEGATED to the agent by Dylan** — this is his
   explicit delegation, NOT a Dylan decision on the route itself. The agent
   picks whatever is best. Rationale: STILL OWED — slice A has not reported
   its choice. The profile/views reference engine kinds kokoroMLX /
   kokoroCoreML / appleSpeech, but the `DJVoiceEngineKind` declaration
   itself has not landed (see "Compile blockers").

## Slices

- Slice A (engine / inference / G2P): PARTIALLY LANDED. Core types landed:
  `DJVoiceCatalog.swift`, `DJVoiceProfile.swift`,
  `DJVoiceProfileManager.swift`, `DJVoiceScriptGenerator.swift`,
  `DJVoiceFeedback.swift` (all under
  `OpenTune/OpenTuneCore/Sources/OpenTuneCore/DJVoice/`). App-side:
  `DJVoiceAudioProcessor.swift`, `DJVoicePlaybackCoordinator.swift`,
  DJ settings views. STILL MISSING: the `DJVoiceEngineKind` declaration,
  the `DJVoiceRequest` / `DJVoiceManager` / `DJVoiceState` / `DJVoiceAudio`
  / `DJVoiceModelStatus` declarations (referenced but undeclared — see
  "Compile blockers"), the inference-route rationale, and the multilingual
  G2P choice.
- Slice B (catalog / profiles / script generation, Core types): LANDED as
  the five Core files above; slice E's tests are reconciled to them.
- Slice C (app UI / DJ settings): PARTIALLY LANDED — DJVoice views,
  `MacDJVoiceSettingsView`, DJView/AppearanceView/MacSettingsView edits
  (re-applied after the reset incident).
- Slice D (model download / cache / coordinator): PARTIALLY LANDED —
  playback coordinator exists; the request-level cache-key API has NOT
  landed (see "Gaps").
- Slice E (tests + licensing + docs) — COMPLETE 2026-12-03, reconciled to
  the landed Core types the same day:
  - `OpenTune/OpenTuneCore/Tests/OpenTuneCoreTests/DJVoiceCatalogTests.swift` (NEW, 13 tests)
  - `OpenTune/OpenTuneCore/Tests/OpenTuneCoreTests/DJVoiceProfileTests.swift` (NEW, 23 tests)
  - `OpenTune/OpenTuneCore/Tests/OpenTuneCoreTests/DJVoiceScriptGeneratorTests.swift` (NEW, 16 tests)
  - `OpenTune/OpenTuneCore/Tests/OpenTuneCoreTests/DJVoiceImportExportTests.swift` (NEW, 10 tests)
  - `OpenTune/OpenTuneCore/Tests/OpenTuneCoreTests/DJVoiceCacheKeyTests.swift` (NEW, 7 tests)
  - `OpenTune/DJVoice/THIRD-PARTY-NOTICES.md` (NEW — note the path: the
    launch brief said `OpenTune/OpenTune/DJVoice/`, but the notices file
    lives at the feature root `OpenTune/DJVoice/`, alongside the Core
    package rather than inside the app target; the coordinator can move it
    with a reference update if the brief's path is preferred)
  - `KOKORO-DJ-VOICE-PROGRESS.md` (NEW, this file)
  - Total slice E tests: 69. Test counts above are by `@Test` function.

## Compile blockers (must land before anything builds)

The repo does not compile as of 2026-12-03, independent of slice E:

1. **`DJVoiceEngineKind` has no declaration.** `DJVoiceProfile.swift`
   (Core) stores `engine: DJVoiceEngineKind` and decodes it by raw value;
   the settings views switch over `.kokoroMLX` / `.kokoroCoreML`. No
   `enum DJVoiceEngineKind` exists anywhere in the repo. Slice A must land
   it; slice E's engine test asserts the brief's three cases
   (kokoroMLX/kokoroCoreML/appleSpeech) and is marked BLOCKED.
2. **`DJVoiceRequest` / `DJVoiceManager` / `DJVoiceState` / `DJVoiceAudio`
   have no declarations.** `DJVoicePlaybackCoordinator.swift` constructs a
   `DJVoiceRequest(text:voiceId:language:speechRate:processingFingerprint:)`
   and awaits `DJVoiceManager.shared.synthesize(request)`, and tracks a
   `DJVoiceState`. None of these types is declared. Slice A/D must land
   them; slice E's request-level cache-key tests are blocked on the request
   type (see "Gaps").

## What slice E tests cover (and what it deliberately does not)

Covered (pure logic only — no device, no model download, no engine):
catalog completeness for all 54 voices (presence, uniqueness, full BCP-47
tags, prefix-derived language/accent/gender for every language group,
default `af_heart`, unknown-id lookup, failable entry init, availability
vs download state, search, no model name in display names); profile
defaults and range clamping (speechRate/volume/ducking/fades on the
profile; pitch/gain/three-band EQ/compression/reverb on the nested
processing config), 1000-char custom-instructions truncation, unknown
voice → default voice with language following the voice, additive
decoding (missing keys / unknown enums / unknown voice / out-of-range all
fall back or clamp, never throw), store-document decoding, duplicate /
rename / delete / select / update / reset semantics, voice-level favorites
+ recently-used (max 8, most-recent-first, deduped), built-in presets
distinct and valid; feedback actions (durable `applying` + session-only
`overlay`, original never mutated, steps clamp); script generation
grounded in the real pick (title/artist/reason/year), real play counts
("3 times" for three real completions, never invented), real top artists,
frequency-off → nil, minimal frequency skips song intros but keeps
greetings, category gating via `enabledCategories`, brief shorter than
detailed, custom instructions capping length without injecting facts,
exact default preview script, generic preview fallbacks, time-of-day
greetings derived from the real hour, late-night following the actual
hour, English-only commentary in v1 (non-English profiles get nil),
safe behavior on empty memory; import/export (nested versioned envelope,
round-trip with fresh id on collision, rejection of wrong version /
missing fields / unknown voice id with a typed error naming the voice /
wrong kind / corrupt data, out-of-range values clamped on import, no
listening history or credentials ever carried); processing-fingerprint
determinism and sensitivity (every processing field changes it;
non-processing changes do not; locale-independent formatting);
the "Use Voice Model for DJ" toggle OFF default via its defaults key;
model-absent pure-logic behavior; enum round-trips (`DJPersonality`,
`DJVoiceProcessingPreset`, `DJCommentaryFrequency`,
`DJCommentaryLength`, `DJCommentaryCategory`, `DJVoiceFeedbackAction`).

Deliberately NOT written (cannot be unit-tested on Linux / need a device):
engine inference quality or latency, real Kokoro synthesis output, device
playback, ducking timing, download/resume behavior, on-device model
loading. No test mocks the real engine or presents a mock as verification
of inference. These are Mac-gate / device-gate checks, listed below.

## Gaps — slice E could not close these

- **Request-level cache keys: BLOCKED.** No `DJVoiceRequest` type exists,
  so the brief's cache-key tests (same inputs → same key; each input
  change → different key; filesystem-safe bounded key) cannot be written
  yet. The fingerprint tests in `DJVoiceCacheKeyTests.swift` cover only
  the processing half. Add the request tests when slice A/D lands the
  request type.
- **Toggle title constant: DOES NOT EXIST.** The follow-up asked for a test
  asserting a title constant of exactly "Use Voice Model for DJ". There is
  no such constant: the title is a string literal in two SwiftUI views
  (`Toggle("Use Voice Model for DJ", …)` in `DJCustomizeVoiceView` and
  `MacDJVoiceSettingsView`), and the setting itself is
  `@AppStorage("djvoice.useVoiceModel")` default `false`. Slice E pins the
  OFF default through that key from Core. The exact title is verified by
  inspection (both views literally contain it) and is a Mac-gate manual
  item below. If a shared constant is ever introduced, add the test then.
- **Corrupt-store fallback: UNTESTED.** The manager restores built-ins on a
  corrupt `profiles.json`, but its store URL is not injectable, so no unit
  test can exercise that path without touching the real store. Manual
  Mac-gate item.
- **Inference-route rationale: OWED by slice A** (Dylan delegated the
  choice; no rationale has been reported).
- **Multilingual G2P: OWED by slice A.** The full 54-voice catalog needs a
  G2P beyond English; the script generator is English-only in v1
  (non-English profiles get no commentary). If slice A lands on espeak-ng,
  the GPL consequence in the notices file applies — see "Licensing".

## Licensing

Full detail: `OpenTune/DJVoice/THIRD-PARTY-NOTICES.md`.

- Kokoro-82M weights: Apache-2.0 (hexgrad) — VERIFIED via the upstream model
  card. Full Apache-2.0 text included in the notices file.
- kokoro-ios: MIT (Copyright (c) 2025 Lassi Maksimainen; upstream
  `mlalma/kokoro-ios`, nonstrict-hq is a fork) — VERIFIED VERBATIM from the
  upstream LICENSE file. Referenced; bundle only if slice A uses it — still
  unconfirmed, since no SPM dependency or MLX import has landed.
- Misaki / MisakiSwift: Apache-2.0 (hexgrad / mlalma) — VERIFIED via GitHub
  licence metadata. Referenced; bundle only if slice A uses it. English G2P
  only — the multilingual G2P for the full catalog is UNVERIFIED, pending
  slice A.
- espeak-ng: GPL-3.0 — NOT BUNDLED in v1, explicitly excluded. The notices
  file spells out the GPL consequence in full: linking it would require the
  entire app's source to be distributed under GPL-3.0. If slice A lands on
  espeak-ng as the multilingual G2P, the launch must stop until Dylan
  resolves that consequence in writing. No slice-A G2P research doc had
  landed as of 2026-12-03.
- speech-swift / CoreML alternative: NOT bundled in v1.
- ZIPFoundation: already in use (MIT, 0.9.21) — referenced from
  `Package.swift`, not duplicated; no repo-wide notices file for it exists.
- Apple Speech fallback: system framework, no notice needed.

## Mac-gate checklist (Dylan's Mac — NOT verified on this VM)

- [ ] Land the missing declarations first: `DJVoiceEngineKind`,
  `DJVoiceRequest`, `DJVoiceManager`, `DJVoiceState`, `DJVoiceAudio`
  (the package does not compile without them)
- [ ] `cd OpenTune && xcodegen generate` (new test files + DJVoice files must be registered)
- [ ] `cd OpenTune/OpenTuneCore && swift package resolve`
- [ ] `cd OpenTune/OpenTuneCore && swift build && swift test` — first execution of the 69 slice-E tests
- [ ] Xcode build of the app + widgets (arm64 simulator, no signing)
- [ ] Real Kokoro inference on device (first synthesis, all 9 language groups spot-checked, not just English)
- [ ] Live DJ session with voice commentary end-to-end (voice on, voice model absent, voice model downloaded)
- [ ] "Use Voice Model for DJ" toggle: reads exactly "Use Voice Model for DJ", OFF by default, ON triggers on-demand download, DJ keeps working with it OFF
- [ ] Backup round-trip (profile export → import on a second device; no listening history or credentials in the export)
- [ ] Corrupt `profiles.json` restores built-ins with a load note (manager fallback, untestable here)
- [ ] Confirm at packaging time which referenced components (kokoro-ios, MisakiSwift, MLX Swift) are actually bundled; prune or keep the matching notices sections

## Known limitations

- No Swift toolchain on this VM: no test was executed, no benchmark was run,
  and no test result is claimed anywhere in slice E. "69 tests" is a count
  of written `@Test` functions, not of passing tests.
- The repo does not compile as of 2026-12-03 (missing type declarations —
  see "Compile blockers"); the first `swift build` will fail until slice A
  lands them, independent of the tests.
- Manager tests touch the test host's real Application Support store and
  UserDefaults (the manager has no injectable store); they are @MainActor +
  .serialized and assert only about profiles/voices they create, never
  global counts.
- Time-of-day script tests derive expectations from `Calendar.current`
  in-test, so they hold on any machine timezone.
- The "never invents stats" script tests are heuristic guardrails over exact
  phrases, not a proof that every possible generated wording is grounded.
- No existing repo-wide third-party-notices file was found for ZIPFoundation;
  if one is created later, the DJVoice notices should cross-reference it.

---

## Launch status — 2026-12-03, after push 2 (remote `893ce890`)

The stale notes above predate the launch. Current state, verified on disk
and on the remote:

- **Push 1 `9bc01a79`**: Core types + catalog/profiles/personality/commentary,
  Customize Voice UI, playback coordinator, audio processor, tracked edits,
  69 tests, merged notices, this doc.
- **Push 2 `893ce890`**: engine slice (manager, CoreML engine, AVSpeech
  fallback, model manager, cache manager), backup round-trip, Combine fix,
  R1/R2 coordinator fixes.
- **Push 3 (pending)**: mid-request neural→system-voice fallback in
  `DJVoiceManager.synthesize`.

### Inference route (Dylan delegated this; decision made 2026-12-03)

**Direct CoreML (`MLModel`), no third-party inference package.** The engine
loads `aufklarer/Kokoro-82M-CoreML` (`kokoro_5s.mlmodelc`, FP16) from the
on-demand download and calls `prediction` itself; feature names/shapes are
resolved at load time by inspecting the compiled model's own
`modelDescription`, never guessed. Rationale: zero new package dependencies
(no speech-swift, no kokoro-ios, no MLX Swift in the build), no GPL anywhere
in the path (dictionary G2P only in v1), and the model files come straight
from the verified Hugging Face repo. The MLX route and speech-swift remain
documented alternatives only; neither is bundled.

### Honest gaps (carry into the final report, do not hide)

- Neural speech has **never run**: no model file producible on this VM
  (325 MB, no Apple toolchain). First run on a Mac against a real
  downloaded model is the proof — especially the model-description
  introspection and the first real prediction.
- G2P encoder/decoder pair is **not driven**: words missing from
  `us_gold.json`/`us_silver.json` throw `.generationFailed` naming the word;
  digits throw ("numbers aren't supported"); punctuation is stripped before
  lookup. The dictionaries are English, so non-English neural synthesis
  will frequently fail cleanly and fall back to the system voice.
- Commentary is English-only in v1 (`supportsCommentaryLanguage` en-US/en-GB);
  34 non-English voices stay silent in sessions (they still speak previews).
- macOS: the pane edits profiles/settings, but DJ voice playback and the
  model download live in the iOS target only in v1 (manager/coordinator are
  not in the macOS target). The macOS engine picker still lists all engines.
- Ducking is dropped during active crossfades (`applyVolume` early return);
  coordinator `waitUntil` polls up to 600 s (async suspension, not a block);
  `ProfileManager.save()` still swallows errors silently.
- No test was executed here (no Swift toolchain). "69 tests" is a count of
  written `@Test` functions, not of passing tests.
