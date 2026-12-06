# OpenTunes Account, Devices, Synchronization and Continuity

This document describes the account-centric cloud layer added to OpenTunes:
`OpenTunesCloudKit`, the trusted Vercel account API, and the Firestore/Realtime
Database security model. It also lists what is verified today and what still
requires app wiring or a deployed environment.

## Overview

- **Identity authority**: Auth0 (unchanged). The backend verifies the Auth0 ID
  token against the tenant JWKS, then resolves it to a permanent
  `OpenTunesUserID` (`otu_<uuid>`) stored in Firestore.
- **Session authority**: Firebase Auth. The existing Auth0→Firebase custom
  token exchange is reused; its Firebase UID remains the stable
  normalized Auth0 subject (`|` → `_`), so existing social data is preserved.
  `accounts/{openTunesUserID}.firebaseUID` maps that identity to the account.
- **Durable account data**: Cloud Firestore, written only by the trusted API
  (Admin SDK). Firestore rules deny all client access to `accounts/**`.
- **Live state**: Firebase Realtime Database, written directly by the
  authenticated client for playback presence and by the Admin SDK for remote
  commands and handoffs.
- **Local state**: Application Support (`OpenTune/CloudKit/<accountID>/`) holds
  the pending-operation outbox, sync cursor, tombstones, restoration
  checkpoints and accepted intelligence revisions. Keychain holds the
  installation `DeviceID` and the active-account marker.

## Identity model

| Identifier | Where it lives | Notes |
|---|---|---|
| `OpenTunesUserID` | `accounts/{id}`, client identity store | Server-generated, immutable, `otu_<uuid>` |
| `Auth0SubjectID` | `auth0Subjects/{sub}` | Verified provider identity; raw Auth0 `sub` |
| `FirebaseUID` | `firebaseUIDs/{uid}` | Normalized Auth0 subject, preserves existing data |
| `DeviceID` | Keychain, `accounts/{id}/devices/{deviceID}` | `dev_<uuid>`, one per installation |
| `SessionID` | `accounts/{id}/sessions/{sessionID}` | `ses_<uuid>`, revocable |
| Email | account document | Contact only; never resolves or authorizes an account |

Account creation is one Firestore transaction keyed by `auth0Subjects/{sub}`,
so concurrent first sign-ins from several devices cannot create two accounts.
Email addresses alone never link identities: linking requires a second verified
Auth0 token whose `email_verified` claim is true and whose email matches.

## Firestore schema (server-only)

```text
auth0Subjects/{sub}                     -> { accountID }
firebaseUIDs/{firebaseUID}              -> { accountID }
accounts/{openTunesUserID}
  profile fields (email, displayName, createdAt, schemaVersion)
  identities/{subject}                  -> linked identity records
  devices/{deviceID}                    -> registration, session/revocation state, capabilities
  sessions/{sessionID}                  -> state, expiresAt, deviceID
  records/{category__recordID}          -> action, revision, payloadJSON | payloadBase64
  changes/{sequence}                    -> append-only sync journal (payload included)
  syncOperations/{operationID}          -> idempotency ledger
  syncState/current                     -> { sequence, revision }
  processedEvents/{eventID}             -> listening-event dedupe
  listeningEvents/{eventID}             -> durable event payload
  intelligenceState/checkpoint          -> last processed event
  intelligenceSnapshots/{system}        -> newest snapshot per system
  playbackCommands/{commandID}          -> server-authorized command record
  handoffs/{handoffID}                  -> server-authorized handoff record
  backups/{backupID}                    -> manifest (checksum, byteCount, objectPath)
```

Large intelligence artifacts and backups are stored in Cloud Storage under
`accounts/{id}/intelligence/...` and `accounts/{id}/backups/...`; Firestore only
holds the descriptor, checksum and revision.

## Realtime Database

```text
playback/{firebaseUID}/{deviceID}         live playback snapshot
playbackOwnership/{firebaseUID}          current owning device + epoch
remoteCommands/{firebaseUID}/{deviceID}/{commandID}   server-written
commandAcknowledgments/{firebaseUID}/{commandID}      server-written
handoffs/{firebaseUID}/{handoffID}        server-written
presence/{firebaseUID}                    existing presence tree
```

Rules allow reads/writes only for the authenticated UID; command, ack and
handoff nodes are read-only for clients and written by the Admin SDK.

## Synchronization

`CloudSyncEngine` (actor) performs **push then pull**:

1. Pending operations are pushed in atomic batches (max 50) with per-operation
   idempotency records; accepted operations are removed from the durable
   outbox, rejected ones are reported and dropped, transient failures stay
   queued.
2. Changes are pulled incrementally by numeric cursor, applied in sequence
   order, and checkpointed after every page. A duplicate sequence or tombstone
   suppresses the change.
3. Deletions create tombstones locally and server-side records with
   `action: delete`; a stale device cannot resurrect deleted content.

Conflict policies are per category (`SyncConflictPolicies`):

| Category | Policy |
|---|---|
| Settings | Field-level merge with per-field revisions and device-id tie-break |
| Listening events | Append-only, idempotent by event id |
| Playlists | Stable entry ids and deterministic order |
| Intelligence / Music Memory | Versioned snapshot revision; stale snapshots rejected |
| Library, downloads, lyrics, OpenShare, playback session | Server revision and timestamp |

Settings documents carry per-field revisions, timestamps, device ids,
tombstones and unknown values from newer app versions. Device-scoped keys
(audio output, window state, widget snapshot, route assignments) are never
uploaded.

## Intelligence

`IntelligenceSnapshotEnvelope` contains account id, system, schema/algorithm/
model versions, revision, checksum (SHA-256 over the uncompressed payload),
zlib-compressed payload and compatibility tags. The store rejects snapshots
whose account differs, whose checksum fails, or whose revision is not newer.
Artifacts above 700 KB are uploaded to Cloud Storage through a signed URL.

Portable state implemented in the package:

- `MusicMemoryProfile`: artist/song/genre affinities with observation counts,
  skip/replay/completion counts, forgotten favorites, explicit instructions,
  last processed event. Merge is observation-weighted; an empty local profile
  cannot erase an established cloud profile.
- `RecommendationProfile`: ranking weights, genre/mood affinities, exploration/
  novelty/energy preferences, recommendation history, exposures, processed
  event IDs and checkpoint.
- Listening events: stable ids, durable dedupe, order-independent aggregates.
- The backend can aggregate uploaded listening events into a portable
  `recommendationKit` snapshot (`/api/intelligence/recompute`).

## Devices and playback

- `DeviceRegistryService` + `ManageDevicesView`: list, rename, revoke, remove,
  sign out all other devices. All records come from the backend.
- Revocation marks device and sessions revoked; `requireAuthorizedDevice`
  rejects future sync, device and playback requests with HTTP 403
  `session-revoked`. A revoked device may only return after a fresh Auth0
  login (`auth_time` within five minutes).
- `PlaybackPresencePublisher` writes at most one snapshot per 15 s (or on a
  meaningful change); readers extrapolate position from timestamp.
- `RemoteCommandLedger` rejects expired, misdirected, invalid and replayed
  commands, and only records success after the target device acknowledges.
- `PlaybackHandoffCoordinator` prepares the destination, pauses the source,
  starts the destination, confirms live playback, and resumes the source on
  any failure.

## Backend routes implemented

```text
POST   /api/account/bootstrap      GET    /api/account/profile
POST   /api/account/snapshot       POST   /api/account/restore
POST   /api/account/migrate        POST   /api/account/link
DELETE /api/account
POST   /api/auth/firebase-token    POST   /api/auth/session/refresh
POST   /api/auth/session/revoke
GET    /api/devices                POST   /api/devices/register
GET    /api/devices/:id            PATCH  /api/devices/:id
DELETE /api/devices/:id            POST   /api/devices/:id/revoke
POST   /api/devices/revoke-others
GET    /api/sync/changes           POST   /api/sync/batch
GET    /api/sync/status
POST   /api/intelligence/events    GET    /api/intelligence/snapshot
POST   /api/intelligence/snapshot  POST   /api/intelligence/recompute
POST   /api/playback/command       PATCH  /api/playback/command
POST   /api/playback/handoff
GET    /api/backups                POST   /api/backups
POST   /api/backups/:id
```

Vercel routes `/api/*` through `firebase/exchange/api/[...route].js`. The
existing `/api/exchange` endpoint remains and now shares one Auth0 verification
implementation with the account API.

## Environment variables

Required on Vercel (server-side only):

- `AUTH0_DOMAIN`, `AUTH0_CLIENT_ID` — existing
- `FIREBASE_SERVICE_ACCOUNT` — existing (base64 or raw service-account JSON)
- `FIREBASE_PROJECT_ID` — optional (`opentune-social-app`)
- `FIREBASE_DATABASE_URL` — optional
- `FIREBASE_STORAGE_BUCKET` — optional

No Admin/Auth0 management credential may be shipped in the apps.

## App wiring (implemented)

- `CloudShared/CloudAccountServices.swift` is constructed by both apps at
  launch. It observes `OpenAuthManager`, bootstraps from a fresh Auth0 ID token
  plus the Firebase ID token from `SocialAuthService.freshIDToken()`, and owns
  the live client, session, device registry, settings sync, sync engine,
  diagnostics and restoration coordinator. No state is fabricated.
- iOS Settings → **Account Sync** opens `CloudAccountSettingsView`, which shows
  the real Cloud Sync screen (status, last sync, pending changes, revision,
  Sync Now, Sync Details, Manage Devices, Restore from Cloud).
- iOS Settings → **Manage Devices** opens the device list directly.
- macOS Settings gains a **Cloud Sync** tab with the same screen.
- Playlist edits are captured by diffing each playlist's `updatedAt` against a
  per-account state file, queued through the durable outbox, and applied from
  remote changes only when the remote copy is newer (`CloudPlaylistSync` on iOS,
  `MacCloudPlaylistSync` on macOS, backed by `LibraryStore.upsertCloudPlaylist`).
- Settings are captured/applied through `UserDefaultsSettingsStore` with the
  real app keys, including the iOS/macOS accent-key difference.
- Sync runs on connect, every five minutes, on foreground, and from Sync Now;
  pending edits survive offline because the outbox is on disk.
- Playback presence is published every 15 seconds and on every change; commands
  addressed to this device execute against the real `Player` and are
  acknowledged only after execution (unsupported commands report `failed`).
- Every `ListeningSession` and like/dislike from `ListeningEventBus` is written
  to the durable ingestor and uploaded; the backend de-duplicates by event id.
- Existing local playlists and settings are uploaded on first connect, which is
  the migration path for current installations; remote application never
  overwrites a newer local edit.

## Verified

- `cd OpenTune/OpenTunesCloudKit && swift build` — clean, no warnings.
- `swift test` — 58 tests, 0 failures (identity, settings merge, snapshots,
  listening dedupe/order, playback extrapolation, commands, handoff rollback,
  sync push/pull/idempotency/tombstones/offline, restoration resume, error
  mapping, change routing).
- `cd firebase/exchange && node --test tests/` — 6 tests, 0 failures (handler
  shape, route parsing, category coverage, identifier formats, Auth0 subject
  normalization).
- `node --check` on every backend file; RTDB rules and indexes parse as JSON.
- `xcodegen generate`, full iOS simulator build and full macOS build with the
  package and shared coordinator linked — both `BUILD SUCCEEDED`.

## Not yet verified / remaining work

- No deployed backend test: routes have not been exercised against a real
  Firebase project, and rules have not been run through the Firebase emulator
  here. Sign-in, device revocation and multi-device sync therefore need a live
  environment check.
- Intelligence snapshots, listening-event upload, Music Memory and
  recommendation-profile sync are implemented in the package and API but are
  not yet connected to the native intelligence managers.
- Live playback presence, remote commands and handoff are implemented in the
  package and RTDB rules but are not yet driven by `Player`.
- Backup creation/restore UI, DJ voice, Audio Experience, OpenShare activity
  and lyrics-preference adapters remain unwired.
- Smart playlist/folder edge cases beyond stable entry ids, and server-side
  recommendation processing beyond aggregate affinity state.
