# Apple Watch music synchronization

## Two categories

| Category | Contents | Purpose |
|---|---|---|
| Library synchronization | track ids, titles, artists, albums, playlists, artwork, favourites, listening history, lyrics | browse the library on the watch and ask the iPhone to play |
| Offline audio synchronization | real audio files, only where Listenify may legally put them on the watch | listen without the iPhone |

Audio eligibility is decided by `LCWMusicSyncCoordinator` on the iPhone from the
real library:

- `Song.isLocalTrack` (the user's own imported file) and songs already in
  `Application Support/OpenTune/Downloads` are `.offline`.
- Provider-resolved songs (YouTube) are `.requiresCompanion`; their metadata and
  artwork still sync.
- Anything Listenify may not copy is `.notEligible` and is reported, never
  queued.
- Apple Music audio is never extracted.

Every row the setup or library shows carries one of the labels: Available
offline, Metadata only, Requires iPhone, Requires internet, Not eligible for
transfer.

## Manifest

`LCWSyncManifest` is the iPhone's description of the desired watch content.
Each `LCWManifestEntry` has: content id, provider id, asset kind, content
revision, expected byte size, optional SHA-256, eligibility, dependencies,
priority, state and the owning track id.

`LCWManifestPlanner.diff(desired:existing:)` produces `LCWManifestDiff`:

- `missing` — not on the watch yet,
- `updated` — same item, new revision,
- `corrupted` — the watch marked it failed,
- `valid` — already correct, never re-sent,
- `unsupported` — not eligible,
- `removed` — no longer desired (audio, artwork, lyrics only; metadata entries
  are rewritten by the next snapshot).

A full library is never re-sent. Only the difference travels.

## Transfer priorities

`LCWTransferPriority`: authorization 1, configuration 5, playback state 10,
library metadata 20, current artwork 25, favourites metadata 30, selected audio
40, upcoming artwork 50, remaining artwork 60, lyrics and recommendations 70.
Interactive messages never wait behind bulk transfers.

## Integrity

A file is usable only after `LWTransferVerifier` passes:

1. content id has no `/` and no `..` (a remote path is never trusted),
2. file extension and kind match,
3. size equals the manifest size,
4. SHA-256 equals the manifest checksum when one was sent,
5. duplicate detection by checksum,
6. staging file moved atomically into the account folder,
7. the write is durable, then the entry is marked `.complete` and reported.

A failure removes the staged file, marks the entry failed (retryable) and keeps
the previous valid copy.

## Job state and recovery

`LCWSyncJob` is persisted after every item (completed, failed, pending,
verified bytes, expected bytes). Relaunch resumes the same job. Retries use
bounded exponential back-off, three attempts per item. WatchConnectivity gives no
byte-level resume, so recovery is per asset: a failed asset is requested again,
never assumed complete.

## Automatic sync

Options are per watch installation: favourites, selected playlists, recently
played, frequently played, new music in selected playlists, removal of deleted
tracks, artwork, lyrics, metadata refresh, eligible new downloads, prefer Wi-Fi,
prefer charging, allow cellular, and a manual-only switch. They are stored in
`LCWSyncPreferences` and travel to the watch.

Charging, network and background scheduling are **best-effort conditions**.
watchOS decides when background work runs. No screen promises an instant or
scheduled start.

## Storage

- Measured: what the watch reports (`LCWStorageReport`: free bytes, audio,
  artwork, metadata, limit). Estimated: a selection before it is transferred.
- `LCWStorageMath` reserves 10 % (at least 50 MB) so Listenify never fills the
  watch, and respects the user's limit.
- Short on space: artwork is evicted first, then the queue is reported as
  blocked with the shortfall in bytes. Audio is never silently skipped.
- Automatic removal of older downloads only removes Listenify's own copies. It
  never removes a song from the library.

## Provider restrictions

Downloading on the iPhone does not make audio transferable. Only files Listenify
already owns on disk (imported files and its own downloads) move to the watch.

## Library and audio delivery (2026-12-27)

`LCWContentSender` (iOS) sends what the watch needs after pairing:

- `librarySnapshot` — real playlists, track titles, artists, durations,
  favorites and playlist membership, so the watch shows names, not ids.
- `transferManifest` — one entry per item with its eligibility.
- `transferOffer` and `transferFile` for each audio entry whose eligibility is
  `.offline` (files Listenify owns on disk). The file carries `entryID`,
  `contentID` and `kind` in its metadata so the watch verifies and stores it
  under the right entry.

Artwork and lyrics entries are `metadataOnly`: they carry identifiers and no
file, so the watch marks them complete once stored. Nothing pretends a provider
stream was copied.

The watch reports back with `syncState` and the shared `LCWStateSummary`. An
earlier build sent a different struct here, so the iPhone dropped every report
and showed no real counts.
