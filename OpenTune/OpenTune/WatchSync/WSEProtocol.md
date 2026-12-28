# WatchSyncEngine (WSE) wire protocol — iPhone side (authoritative notes)

Shared types live in `OpenTune/WatchIntegration/Sources/WatchSyncEngine/` (compiled into both apps, no import needed in app targets; module `WatchSyncEngine` in the macOS test package).

Every WSE message is a `WSEEnvelope` (JSON, ISO-8601 dates) carried in the WatchConnectivity dictionary under key `wse.envelope` (`WSEConstants.envelopeKey`).
Envelope: `messageID`, `protocolVersion` (2), `type`, `originDeviceID`, `destinationDeviceID?`, `accountScope?`, `sentAt`, `expiresAt?`, `requiresAcknowledgement`, `correlationID?`, `payload` (encoded body), `rejectReason?`.
Transports used by the iPhone:
- `.pairingResponse` (watch -> iPhone): `transferUserInfo` (queued).
- iPhone -> watch pairing approval/rejection/settings/grant: `transferUserInfo` (queued).
- `.snapshotManifest`, `.deltaBatch`, `.mutationAck`, `.helloReply`, `.stateReport` answers, `.receipt`, `.snapshotRequest` answers: `transferUserInfo`.
- Snapshot segments, audio, artwork: `transferFile(_:metadata:)`.
- `sendMessage` only for interactive commands when reachable (ping/hello); callers must not depend on reachability for delivery.
- `updateApplicationContext` is used only for the latest replaceable `stateReport` / playback state, never as an event journal.

## Pairing (six digits, typed on the watch)
1. iPhone generates a 6-digit code (`WSEPairingCodeManager`, 120 s, single-use, 5 wrong attempts). The code is shown in Listenify Connect and typed in Listenify on the watch.
2. Watch -> iPhone, `.pairingResponse`, body `WSEPairingConfirmation`:
   `sessionID` (may be empty when typed on the watch), `code` (6 digits), `deviceID` (watch installation id), `accepted: true`, `device: WSEDeviceIdentity?`, `capabilities: WSECapabilities?`.
   Envelope `accountScope` may be nil; pairing handshake envelopes are exempt from account/known-device checks.
3. On mismatch/expiry/limit the iPhone sends `.pairingRejected` (queued, empty payload, envelope `rejectReason` = user-safe reason string).
4. On success the iPhone sends, all queued in this order:
   - `.pairingApproved`, body `WSEPairingApproval`:
     `sessionID`, `secretBase64` (32-byte shared secret, Keychain on both sides), `accountScope`, `responderDeviceID` (iPhone installation id), `device: WSEDeviceIdentity` (iPhone), `negotiated: WSECapabilities`, `grantID?`.
   - legacy LCW `.authorizationGrant` envelope (`lcw.envelope`, body `LCWAuthorizationGrant`: `id`, `watchInstallationID`, `accountScope`, `scopes` = watch.library.read / watch.playback.control / watch.lyrics.read / watch.transfer.receive, `issuedAt`, `expiresAt` = +30 days) — same shape as before.
   - `.settingsUpdate`, body `LCWSettingsUpdate` (`preferences: LCWSyncPreferences`, `playbackMode`, `updatedAt`).
5. iPhone immediately starts the bootstrap (no confirmation screen): `.snapshotManifest` then the segment file(s).
6. Watch stores secret/credential, sends `.hello` body `WSEHelloBody { device: WSEDeviceIdentity, capabilities: WSECapabilities }`; iPhone answers `.helloReply` with the same body (queued).

Revocation: iPhone sends `.deviceRemoval` (payload `WSEDeviceRemovalBody { installationID, removeLocalData: true, revokedGrantID? }`) plus a legacy LCW `.deviceRemoval` and `.deviceRevocation` envelope with the same body, then forgets the credential. Watch clears its pairing secret, credential, and synced files and returns to code entry. A failed sync never unpairs.

## Initial bootstrap
- iPhone builds `WSESongLibrarySnapshot` from the real Library (every playlist song included in `songs`; stable ids = `Song.videoId`; favorites; playlists; folders; saved albums/artists; recently played; preferences), normalized.
- Compressed with `WSESnapshotBuilder.build(...)` (LZFSE), split into segments of `WSEConstants.snapshotSegmentBytes`.
- `.snapshotManifest` (queued) body = prototype `WSESnapshotManifest` (segmentIndex 0, segmentCount N).
- Each segment is a `transferFile` with metadata:
  - `wse.file.kind` = `"snapshot"` (N == 1) or `"snapshotSegment"`
  - `wse.transferID` = transfer id
  - `wse.snapshotID` = snapshotID
  - `wse.segment.index` = Int
  - `wse.segment.count` = Int
  - `wse.checksum` = segment SHA-256 hex
  - `wse.manifest` = `Data` (JSON of that segment's `WSESnapshotManifest`)
- Watch moves the received file out of the temporary URL immediately (before returning), validates each segment with `WSESnapshotImporter.validateSegment`, assembles with `WSESnapshotImporter.assemble(segments:policy:)`, stages then atomically replaces its library (`WSETransactionManager`), verifies counts, and replies `.snapshotAck` (queued) with body `WSETransferReceipt`:
  `transferID` = segment 0 transfer id, `snapshotID`, `kind: .snapshot`, `state: .complete` or `.failed`, `bytes` (compressed bytes), `checksum` (full snapshot checksum), `importedRevision` (snapshot baseRevision), `importedSongCount`, `importedPlaylistCount`, `error?`.
  When the iPhone sees a successful receipt with matching `snapshotID`, it marks every queue task for that snapshot acknowledged/complete, resets the journal to `importedRevision`, and sends any changes made after the snapshot was built as a `.deltaBatch` (from `importedRevision`). On failure the queue retries with backoff; pairing stays.

## Incremental sync (authoritative iPhone)
- iPhone keeps authoritative `WSESongLibrarySnapshot`, `revision`, `WSEChangeJournal`. On real library changes it diffs (WSEDeltaEngine.diff), assigns `revision = previous + 1` to each change (one revision per batch), appends to the journal and sends `.deltaBatch` (queued):
  `WSELibraryDelta { batchID, baseRevision: previous, targetRevision: new, changes: [...], requiresSnapshot: false }`.
- Watch applies with `WSEDeltaEngine.apply(delta:to:)` when `baseRevision == local revision`; otherwise it replies `.stateReport` so the iPhone resends.
- Watch -> iPhone `.stateReport`, body `WSEDeviceState` (installationID, libraryRevision, watchRevision, syncState, pendingMutationCount, importedSongCount, importedPlaylistCount, availableStorageBytes, lastSyncAt, lastError, reportedAt). Sent after pairing, after import, after each delta, and on `Sync Now`/reconnect.
- iPhone on `.stateReport`: if journal has changes since `watchRevision` -> `.deltaBatch(baseRevision: watchRevision, targetRevision: journal.latestRevision, changes)`; if `watchRevision == authoritative revision` -> nothing (synchronized); if the journal cannot serve the range (gap/ahead/unknown) -> builds a replacement snapshot (new snapshotID) and sends `.snapshotManifest` + files. No re-pairing.
- Watch -> iPhone `.deltaAck` body `WSEDeviceState` (queued) after applying a delta.
- Watch -> iPhone `.snapshotRequest` body `WSESnapshotRequestBody { reason: String, full: Bool }` (queued) when it needs a replacement snapshot; `full: true` forces replacement, otherwise the iPhone sends a delta when possible.
- `.snapshotRequest` / `.stateReport` also drive Listenify Connect "Sync Now".

## Bidirectional mutations (watch -> iPhone)
- Watch -> iPhone `.mutationBatch` (queued) body `WSEMutationBatch { batchID, baseRevision, mutations: [WSEChangeRecord] }`. Supported kinds today: `.favoriteAdded`, `.favoriteRemoved` (entityID/songID = song id); all other kinds are validated and applied to the WSE snapshot; playlist kinds that map safely to the real Library (rename, add/remove song, reorder) are applied best-effort and rejected honestly otherwise.
- iPhone validates with `WSEDeltaEngine.apply(mutations:to:context:applied:tombstones:)`; accepted favorites are applied to the real `Library` (toggleLike when needed); accepted changes get authoritative revisions and are appended to the journal.
- iPhone replies `.mutationAck` (queued) body `WSEMutationAck { batchID, acceptedIDs, rejected: [WSEMutationRejection], authoritativeRevision, delta: nil }`. Duplicate mutation ids are acknowledged without reapplying. The authoritative state then reaches the watch through the normal `.deltaBatch` reconcile (or a replacement snapshot).

## Media files
- Audio (only files Listenify owns on disk: `song.isLocalTrack` and songs in `Library.offline(_:)`; never provider/Apple Music audio):
  - `.fileOffer` (queued) body `WSEFileOffer { transferID, kind: .audio, itemID: song videoId, byteSize, checksum, title, artist }`.
  - `transferFile` with metadata: `wse.file.kind = "audio"`, `wse.transferID`, `wse.itemID = song videoId`, `wse.checksum` (SHA-256 hex), `wse.size` (Int64).
  - Watch verifies size + checksum, stores under its engine downloads folder, replies `.receipt` (queued) body `WSETransferReceipt { transferID, kind: .audio, state: .complete/.failed, bytes, checksum, error? }`. iPhone acknowledges or retries with exponential back-off.
- Download removal: iPhone sends `.settingsUpdate` with `LCWSyncPreferences.syncedTrackIDs` = desired offline song ids; the watch deletes its audio copies for ids no longer listed.
- Artwork (kept on the legacy LCW channel so existing watch artwork code works): watch sends legacy LCW envelope `.artworkRequest` body JSON `LWArtworkTransfer { artworkID (thumbnail URL), data: empty, pixelSize: 200 }`; iPhone answers legacy LCW `.artworkResponse` (queued) body same struct with downscaled JPEG `data`. iPhone caches downscaled thumbnails under `Caches/OpenTune/WatchArtwork` (bounded, LRU). No full-resolution bulk artwork is sent.
- Snapshot segment files and audio files are kept until their receipt is acknowledged, then removed from the iPhone engine folder.

## Persistence on the iPhone (`Application Support/OpenTune/WatchSyncEngine/iphone/`)
`pairing.json` (credential + watch state, no secret), `state.json` (sync status, queue, journal, applied mutations, tombstones, preferences, logical clock), `library.json` (authoritative snapshot), `snapshots/<snapshotID>/…`, `inbox/`. Pairing secret and grants live in Keychain (`com.opentune.ios.watch` service).
