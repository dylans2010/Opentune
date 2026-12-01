# OpenTune — Backup & Restore: Implementation Progress

- Launch authorized by Dylan: "Yes, launch on main" (2026-12-01 08:51 PST). That authorizes the launch ONLY.
- Repo: `dylans2010/Opentune`, branch `main`, base remote tip `4d586831` (Dylan's "Fix iOS Release build errors and Swift 6 warnings", pulled 2026-12-01). Tree clean at start.
- Environment: no Swift toolchain / Xcode on this VM — static-only verification. Mac gate (Xcode build, real export, AirDrop/Files transfer to a second device, real import) is Dylan's.
- Task: full Backup & Restore system. Export ALL settings + song playlists into `OpenTune-Backup-{dateFormatted}.zip`; import on another device running OpenTune. Views/UIs + functionality. Reuse ZIPFoundation 0.9.21 (already a dependency) for ZIP creation, same secure-extraction rules on import. Versioned JSON manifest inside the ZIP; validate on import.

## Owed decisions (launch yes does NOT answer these — never default them)
1. Audio files in the ZIP vs metadata-only: export UI has an explicit "Include audio files" toggle with a size estimate, default OFF (metadata-only) purely because silently bundling gigabytes is unsafe. Manifest format must support both (optional audio payload entries). STILL OWED.
2. Import merge vs replace: import flow lets the USER choose at import time (Merge / Replace, with confirmation for Replace). Deferred to the importing user in-product.
3. Secrets: EXCLUDE all Keychain items, API keys, tokens from the backup, always. Security rule, not a preference.
4. Scope edge: settings + playlists only. Do NOT add listening history/statistics/downloaded-track records. STILL OWED if Dylan wants them.

## Audits
- Library/playlist model + export/share audit: DONE (2026-12-01). Key findings: `videoId` is the stable identity for streamed tracks; local tracks use device-local `local-<id>` (need the audio file bundled to restore); `LibraryStore.exportBackup` already does whole-library JSON; ZIP extractor is audio-only — restore needs a manifest-aware extractor; OpenShare adapter maps Song->OpenShareTrack with identity compare.
- Settings inventory audit: RUNNING.

## Workstreams — status
| Slice | Scope | Status | Commits |
|---|---|---|---|
| Audit | Settings inventory; library/export model | Settings audit running | — |
| Engine | Backup manifest + ZIP creation (Core) | PENDING | — |
| Import | Manifest validation + secure extraction + merge/replace | PENDING | — |
| UI | Backup & Restore views (export flow, import flow, progress, states) | PENDING | — |

## Push log
- (none yet)

## Engine slice (writer A — Backup ENGINE, Core package) — DONE, committed locally, NOT pushed (blocked, see below)
- Files (new): `OpenTune/OpenTuneCore/Sources/OpenTuneCore/Backup/BackupManifest.swift` (versioned manifest: format `opentune.backup`, version 1, appVersion, exportedAt, source device model/OS only, settings payload, playlist payload incl. per-track ISRC + local-track `ImportedIdentity` dedup fields, optional audio entries; additive `decodeIfPresent`, unknown fields tolerated, `validated()` rejects wrong format / future version / local track without identity), `BackupArchiveWriter.swift` (`OpenTune-Backup-YYYY-MM-DD-HHmm.zip` via `Archive(.create)`, entries manifest.json / settings.json / library.json (verbatim `LibraryStore.exportBackup()` data) / `artwork/<id>.jpg` / `audio/<videoId>.<ext>` only when requested; provider-chunked JSON entries + streaming file entries, `.deflate` for JSON / `.none` for media; caps: 10k entries, 512 MiB/entry, 4 GiB total, 256 MiB free-space headroom; audio cross-checked against manifest, partial archive removed on failure), `BackupSettingsSnapshot.swift` (plain Codable struct filled by the app layer from the allowlist — Core never reads UserDefaults, no secret fields; blobs stored as decoded JSON objects; speed clamped 0.5–2.0, vocalLevel 0–1, enum raw values validated), `OpenTune/OpenTuneCore/Tests/OpenTuneCoreTests/BackupEngineTests.swift` (12 tests: manifest round-trip + unknown-field tolerance + validation, snapshot clamping, thumbnail https-only, writer end-to-end read-back, audio-not-in-manifest refusal, total-cap enforcement).
- ZIPFoundation 0.9.21 API verified against the tagged source: no `addEntry(with:data:)` — JSON entries use the provider variant (`uncompressedSize: Int64`); `Archive(url:accessMode: .create)` throws; `CompressionMethod` is top-level.
- Static-only verification (no Swift toolchain here): brace/paren balance clean, API signatures checked against 0.9.21 source, enum raw values grounded in repo (`RepeatMode` off/all/one, `ShuffleMode` standard/intelligent, colorScheme system/light/dark). Mac gate (swift build/test, real export) is Dylan's.
- ⚠️ BLOCKED FROM PUSHING — manifest contract collision with the Import slice: `BackupManifestValidator.swift` (Import writer, untracked in this checkout) also declares `public struct BackupManifest` with a DIFFERENT contract — format `opentune-backup` (vs my spec'd `opentune.backup`), fields `formatVersion`/`createdAt`/`sections`/`entries`/`downloadedTracks` (vs my `version`/`exportedAt`/`sourceDevice`/`settings`/`playlists`/`audio`). Two `BackupManifest` types in one module will not compile, and the two shapes are not interchangeable. Needs a parent decision on the single manifest contract before either slice pushes; my slice is committed locally, not pushed, so main stays green at `4d586831`.

## Audits (complete)
- Library/playlist model + export/share audit: DONE. `videoId` is the stable identity for streamed tracks; local tracks use device-local `local-<id>` (need audio file bundled to restore); `LibraryStore.exportBackup` already does whole-library JSON; ZIP extractor is audio-only — restore needs a manifest-aware extractor; OpenShare adapter identity compare exists.
- Settings inventory audit: DONE. 54 live UserDefaults keys + 6 legacy migration-only; NO central SettingsStore (explicit allowlist required); zero Keychain usage in repo; no sign-in; settings NOT in library.json (existing backup copy falsely claims it holds settings — SettingsLibraryView.swift:64). File-backed stores: IntelligentDownloads/preferences.json, MusicMemory/settings.json, OpenShare sync settings, AudioProfiles/profiles.json, Transitions/transitions.json, SectionRepeat/sections.json. Excludes: statistics.liveTrackingStartedAt, widget snapshot, transfer.onboardingShown, transition migration flag, Open Share sync links, audio-profile route assignments (hardware-specific). Recommended manifest: separate `settings.json` in the zip, versioned, unknown keys ignored, per-key skip-and-log on bad values.
