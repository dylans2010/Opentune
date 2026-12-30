# Watch Offline Playback

The goal of Automatic Download Library is that Listenify on Apple Watch works as a completely independent offline music player: browse the replicated library, open playlists, start playback, skip, seek, shuffle, repeat, lock the wrist, and keep listening with the iPhone powered off and no network. This document describes how the watch resolves, protects and plays replicated audio.

Apple references: AVFoundation <https://developer.apple.com/documentation/avfoundation>, `AVAudioSession` <https://developer.apple.com/documentation/avfaudio/avaudiosession>, `AVURLAsset` (playability loading) <https://developer.apple.com/documentation/avfoundation/avurlasset>, MediaPlayer / Now Playing (via the existing `WPEPlaybackEngine`), CryptoKit <https://developer.apple.com/documentation/cryptokit>, FileManager <https://developer.apple.com/documentation/foundation/filemanager>.

---

## 1. Permanent, verified, content-addressed storage

- Root: `Application Support/OpenTune/WatchReplication/Accounts/<sanitized account>/` (the `OpenTune` folder name is retained on purpose by the project's identity rules; it lives in Application Support, never in Caches/tmp, so cache-eviction infrastructure such as the artwork cache cannot purge it). The account root is marked `isExcludedFromBackup = true`.
- Subdirectories: `Audio/`, `Artwork/`, `Lyrics/`, `Manifests/`, `Database/`, `Staging/`, `Segments/`, `Quarantine/`, `Journals/`, `Recovery/` (`WLREFilesystemLayout`).
- Permanent audio files are named `<sanitized sha256>.<format>` (`WLREFilesystemLayout.audioFileName(sha256:format:)`). Identical verified content is stored once even when multiple tracks or assets reference it.
- A file becomes visible as audio only after: byte count check, incremental SHA-256 equal to the envelope/manifest digest, `AVURLAsset.load(.isPlayable)` true, atomic move/copy into `Audio/`, SQLite storage record + inventory entry committed. Staged or partially handled files stay in `Staging/` and are never resolved by playback.
- Replacing a newer asset version never deletes the old file before the new one is installed and committed; the old file is removed later only when no storage record references it and no playback lease protects it.
- Rejected bytes (checksum mismatch) go to `Quarantine/` for 24 h and are never exposed as audio.

---

## 2. Playback source resolution

`WLREPlaybackSource` (`WLREOffline.swift`):

```swift
enum WLREPlaybackSource: Sendable, Equatable {
    case verifiedLocalFile(URL)
    case authorizedIndependentStream(URL)
    case explicitlyRequestedRemotePlayback
    case unavailable
}
```

`WLREOfflinePlaybackResolver.resolve(trackID:index:networkAvailable:phoneReachable:allowIndependentStreaming:remotePlaybackExplicitlyRequested:streamURL:)` applies strict offline-first ordering:

1. If the availability index has a file URL for the track **and the file exists on disk**, return `.verifiedLocalFile(url)`. No remote URL is requested or consulted, even when the network and the iPhone are available.
2. Otherwise, remote playback is returned only when it was explicitly requested by the user and the iPhone is reachable (`.explicitlyRequestedRemotePlayback`).
3. Otherwise, an authorized independent stream (`.authorizedIndependentStream(url)`) is returned only when independent streaming is allowed, the network is available and a stream URL was resolved.
4. Otherwise `.unavailable` with a reason (“This song is not downloaded to Apple Watch.”). Offline playback never silently falls back to remote iPhone playback.

`WLREOfflineAvailabilityIndex` is an O(1), lock-protected, in-memory map rebuilt from verified storage records and the committed desired assets (`WLREWatchReceiver.rebuildOfflineIndex`). It stores file URLs and asset metadata only — never audio bytes. `WLREInstalledAsset` carries asset id/version, sha256, byte count, file URL, the track ids that map to it and `isVerified`.

---

## 3. Integration with the watch playback stack

`LWAppCoordinator` (`OpenTune/ListenifyWatch/App/LWAppCoordinator.swift`) wires `WLREWatchReceiver` into the existing `LWPlaybackManager` / `WPEPlaybackEngine` (`AVPlayer`, `AVAudioSession`, Now Playing, remote commands, shuffle, repeat, seeking):

- **`localResolver`** resolves a `songID` to `WPEQueueItem`s: first `WLREWatchReceiver.verifiedLocalFileURL(forTrack:)` (metadata from the library store, transferred tracks, or the replicated manifest via `trackSnapshot(forTrack:)`), then the legacy `engine.audioDownloads()` download. A missing file returns nil so nothing broken is queued.
- **`streamQueueResolver`** also prefers a verified local file over streaming for every queued item; only tracks without a local file become stream items.
- **`playSong(_:queueIDs:)`**: if the tapped song has a verified local asset, the watch plays locally **in every playback mode, including Companion mode**, using the queue filtered to locally available items. Only when no verified local file exists does Companion mode send the command to the iPhone; Independent mode never delegates.
- **`playPlaylist(id:songIDs:)`** and **`playCollection(songIDs:)`**: when the first song has a verified local asset, `playLocalQueue` starts local playback with all locally available items in order; otherwise the previous behavior applies.
- **`playLocalQueue(songIDs:)`**: accepts legacy downloads and WLRE verified assets; preserves the caller's order (playlist order, album order, library order) after filtering; the tapped song must resolve or the call returns false.
- **`onLocalTrackStarted`**: calls `WLREWatchReceiver.updatePlaybackLease(trackID:)` before recording history, so the asset being played is leased for as long as the player owns it.

Playback mode (`LCWPlaybackMode.companion` / `.independent`) still exists for iPhone-authored behavior for non-replicated content and existing controls; it no longer prevents local playback of verified downloads.

---

## 4. Independent library browsing

The watch keeps its own persistent library database (`library_entities`, `desired_assets`, `manifest_roots`, `manifest_pages` on the watch). After a manifest commit:

- `WLREWatchReceiver.replicatedLibrary()` projects the committed entities into `LCWLibraryTrack`s, `LCWPlaylistSummary`s and playlist order: track metadata, playlists and their ordered members (`playlistEntry.position`), favorites, added dates, play counts, last played, and `isAvailableOffline` from the verified index.
- `LWAppCoordinator.applyReplicatedLibrary()` merges the projection into `LWLibraryStore.applyReplicatedLibrary(tracks:playlists:playlistSongOrder:)`, which:
  - inserts tracks that exist only in the replication manifest (for example saved-album tracks the legacy snapshot does not carry) so they are browsable and playable;
  - updates existing tracks' metadata and playlist memberships (manifest membership is authoritative for replicated playlists; watch-created `watch-*` playlists are preserved);
  - preserves local favorites, local play history, watch-created playlists and local play counts;
  - persists the merged library (`library.json`) so the library is available after relaunch with no iPhone.
- The projection refresh runs after every commit, every verified install, every control action that changes installed assets, and whenever the legacy library snapshot is applied (`applyLibrary` then `applyReplicatedLibrary`).
- Browsing, playlist navigation, queue construction and playback do not require any WatchConnectivity message, heartbeat, or iPhone reachability. `LWAppCoordinator` does not wait for device discovery at launch; the receiver is configured from persisted pairing state and calls `recoverOnLaunch` locally.

---

## 5. Playback validation and leases

- **Before installation:** expected container/extension check, size check, SHA-256 check, `AVURLAsset(url:).load(.isPlayable)`. Failure → explicit rejection receipt (`.unsupportedAudioFormat` / `.checksumMismatch` / `.filePreparation`), quarantined/removed bytes, asset retried by the sender.
- **Before constructing a player item:** `localResolver` requires the file to exist; the offline resolver requires existence before returning `.verifiedLocalFile`.
- **`WLREOfflinePlaybackValidator.validate(_:verifyDigest:)`** checks existence, non-empty size, expected byte count, supported extension (`m4a, mp3, aac, wav, aif, aiff, flac, caf, mp4`) and optionally recomputes the digest. Results: `.valid`, `.missingFile`, `.sizeMismatch`, `.digestMismatch`, `.unsupportedFormat`.
- **Verify Downloaded Library** (user control) re-validates every installed storage record off-main with full digest verification. Invalid records/inventory entries are removed; files not leased by active playback are deleted and reported (`installedAssetInvalid` failure report) so the sender resends only those assets. Leased files are deferred and reported.
- **`WLREPlaybackAssetLeaseManager`** keeps in-memory leases (`acquire`, `release`, `releaseAll(owner:)`, `isLeased(assetID:)`, `leasedAssetIDs()`, `activeLeases()`). `updatePlaybackLease(trackID:)` releases the previous `watch-player` leases and acquires one for the asset of the current track. Leases are intentionally in-memory: playback cannot survive process termination, so no stale lease outlives the player. Removal, pruning, verification-driven deletion and replacement skip leased assets and report `deferredByPlaybackLease`.

---

## 6. Audio session, background audio and system integration

Playback continues to be performed by the existing `WPEPlaybackEngine` (AVPlayer/AVQueuePlayer backed) with the existing `AVAudioSession` configuration, Now Playing info, remote command center and queue snapshots mirrored by `LWPlaybackManager` (play/pause, seek, next/previous, shuffle, repeat, playlist/queue playback, background audio, Bluetooth routes). WLRE does not replace or reconfigure the audio session; it only supplies verified local file URLs and track metadata for queue items. The watch app already declares the `audio` background mode (`UIBackgroundModes` / `WKBackgroundModes`) for real audio playback. Replicated playback does not use a network connection for audio bytes and does not require network authentication for previously authorized local content.

---

## 7. Offline queue restoration

- `playLocalQueue` and `playLocal` build items from the current verified index; non-local items are omitted from a local queue.
- `LWPlaybackManager` mirrors queue/upcoming/history from `WPEPlaybackEngine.queue` and `order`, so shuffle and repeat operate on the local queue.
- After relaunch with the iPhone off, `LWLibraryStore` loads the persisted merged library, `WLREWatchReceiver` rebuilds the offline index from SQLite storage records and the committed manifest, and playback resolves the same local files. No remote request is required.
- If an item's file disappeared between sessions, the resolver returns nil, the item is skipped, and the asset stays missing in the inventory so the iPhone resends it when connected.

---

## 8. Known limitations and required verification

- **AVFoundation on watchOS supports a smaller codec/container set than iOS, and Bluetooth route behavior differs per watch model.** The playability check rejects containers watchOS cannot play and reports them as unsupported; built-in speaker output limitations are model behavior, not a WLRE failure. A format matrix and Bluetooth route test must be run on hardware.
- **No actual audio playback was executed in this environment** (no watchOS runtime or audio hardware). The following required tests are specified in the Testing doc and remain unexecuted:
  - construct an `AVURLAsset` from a verified local fixture, load required properties, start `AVPlayer` playback, confirm playback time advances, seek, advance to next track and confirm the next track also resolves locally;
  - playlist playback and shuffle with the iPhone disconnected and no network;
  - relaunch with the iPhone powered off; watch restart followed by local playback;
  - lock the wrist during background audio playback;
  - Bluetooth route change (connect/disconnect headphones) during local playback;
  - playback while removal/prune runs (lease protection).
- The resolver/locator ordering in `LWAppCoordinator` was verified by static review and is covered by unit tests at the resolver/lease/validator level; UI-level behavior must be checked on a simulator or device.
