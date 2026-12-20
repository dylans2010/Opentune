# Listenify Engine — Stability

## 1. Lyrics-seeking crash: evidence and root cause

**Available evidence:** No crash stack trace for this specific lyric-seek crash
was present in the device logs copied earlier to `/tmp/device-crashes*`
(the available `.ips` files there are an earlier CPU-resource log and a
JetsamEvent, not a lyric-seek crash). The crash was therefore not reproduced
with a stack trace in this session, and no claim is made that a specific stack
frame was observed.

**Actual hazards found by the code audit (fixed):**

1. **Unsequenced audio-graph mutation during seek/activation race.**
   `AudioEnginePlayer.seek(to:)` previously tore down the real-time graph
   (`stopRealtimeState()`, `engine.stop()`, node disconnect/detach) synchronously
   and then started a detached `Task { activateRealtimeSing(...) }`. A new song's
   initial `activateRealtimeSing` task could still be suspended at `await
   prepareModel()` / `await startRealtimePlayback(...)` while the seek ran. Both
   paths are main-actor methods but each await is an interleaving point: the
   seek stopped the engine and detached `attachedRealtimeNode`, and the stale
   activation could resume and attach/detach nodes or call `stopRealtimeState`
   after the graph had already changed. Multiple rapid lyric taps also spawned
   multiple competing activation tasks while the old node was being detached.
2. **Unconditional node detach.** Graph teardown called
   `engine.disconnectNodeOutput(node); engine.detach(node)` whenever
   `attachedRealtimeNode` was non-nil, without checking that the node was still
   attached to this engine. Error/abort paths and repeated seeks could attempt
   to detach an already-detached node, an `AVAudioEngine` graph-lifecycle
   violation.
3. **Seek during activation lost playback intent.** `Player.seek(to:)` during
   lyric tap while paused calls `seek` then `toggle()` (`play`). A real-time seek
   captured `wasPlaying = false` and started an activation with
   `playWhenReady: false`; the subsequent `play()` could run on the old normal
   graph while the activation was suspended, and the delayed handover then
   paused playback. Rapid taps also left stale `isPlaying`/state callbacks.
4. **No coalescing/generation token.** A stale activation result had weak
   protection: `generation` was incremented inside each activation task, so a
   newer seek did not prevent an older suspended activation from reaching
   handover and stopping the coordinator's playback.

## 2. Implemented fixes

### Centralized seek coordination

- **New `SingSeekCoordinator`**
  (`OpenTune/OpenTune/Audio/SingSeekCoordinator.swift`, main actor): stores one
  pending request, counts accepted/coalesced requests, and drops intermediate
  taps so the newest target wins.
- **`AudioEnginePlayer`** (`OpenTune/OpenTune/Audio/AudioEnginePlayer.swift`):
  - Real-time seek path now validates `url/videoId`, increments the playback
    `generation`, updates `seekFrameOffset`/`lastPlayedFrame` immediately (so the
    lyrics timeline and progress stay in sync), tears down the old render graph
    safely with `teardownRealtimeGraph()`, and enqueues the request through
    `SingSeekCoordinator`.
  - `runRealtimeSeekLoop()` serializes activation with
    `activateRealtimeSing(... expectedGeneration: gen)`. A newer seek increments
    `generation`; stale activations fail their `gen == generation` guards after
    every await, stop their half-created playback session if they own it, and
    leave the newest activation to finish.
  - `activateRealtimeSing` publishes `singSeekURL`/`singSeekVideoId` and counts
    in-flight activations (`realtimeActivationCount`), so a lyric tap during the
    initial activation also enters the coordinated seek path instead of falling
    into the normal graph path.
  - `play()`/`pause()` during an in-flight seek record `realtimeSeekWantsPlay`
    and defer to the activation completion, so tap-to-seek while paused resumes
    correctly.
  - `detachAttachedRealtimeNode()` checks `node.engine === engine` before
    disconnecting/detaching; `stopRealtimeState()` cancels the seek loop,
    invalidates generation and clears coordinator state. `teardownRealtimeGraph()`
    only stops/detaches graph resources, preserving seek bookkeeping.
  - Seek recovery duration is recorded through
    `AESingEngine.diagnostics.recordSeekRecovery(seconds:)` and host state
    transitions (`seeking`, `recovering`, `processing`, `paused`) go through
    `AESingEngine.reportHostState(_:)`.

### Safe session and DSP reset

- Every real-time seek creates a fresh `AESingRealtimePlayback` with new rings
  and a fresh `AESingInferenceEngine` mask state; `AESingEngine.startRealtimePlayback`
  stops the previous playback before creating a session. Old decoder/inference
  tasks are cancelled through `AESingStreamProcessor.Token` and session IDs, so
  stale buffers cannot enter the new rings.
- The mixer keeps the vocal attenuation gain (`targetGain`) when a new session
  starts, because `AudioEnginePlayer` passes the current `vocalLevel` into every
  activation (preserving the Sing attenuation level across seeks).
- Validation and clamping: `AudioEnginePlayer.seek(to:)` clamps to
  `[0, duration]`, targets the nearest frame at the file sample rate and guards
  against invalid timestamps (`seconds.isFinite` in `Player.seek`).
- Near start/end, forward/backward seek, paused seek, lyric taps during
  activation and rapid consecutive taps all flow through the same loop; a
  failed activation restores ordinary playback at the requested frame without
  touching any legacy model.
- No audio graph mutation occurs inside the real-time render callback; the
  source callback only touches the preallocated mixer and C++ rings.

## 3. Lyric timeline synchronization

`Player.seek(to:)` updates `position` immediately and calls
`audioEnginePlayer.seek(to:)`. In Listenify mode the real-time engine's
`currentTime` is `seekFrameOffset + renderedSeconds`; the coordinator sets
`seekFrameOffset` to the validated target before the new playback starts, and
after handover `renderedFrames` starts at zero. Lyrics therefore read the new
timeline from the seek target onward; stale buffers from the previous position
are discarded with the old playback session. The `generation` token prevents
stale activations from submitting audio or overwriting the position.

## 4. Recording compatibility

Video Sing (`VXOverlayView`, `VXCameraController`, `VXRecorder`) uses the same
`Player`/`AudioEnginePlayer` path for playback and overlay lyrics. Changes in
this pass preserve its interface. In the camera flow the controller pauses,
seeks to 0 during countdown, and starts recording and playback together; the
camera screen does not expose lyric tap seeking, so no recording/playback
timeline split is introduced there. Recording capture does not call any legacy
model entry point (Sing activation in Listenify mode is native only), and
vocal-level changes go through the lock-free mixer gain without restarting the
engine or interrupting camera/microphone capture. Audio session handling is
unchanged (`AVAudioSession` category setup in `AudioEnginePlayer`/`Player`).

**Not verified on device in this session:** microphone/camera recording,
Bluetooth/wired route switching, audio interruptions during recording, and
real-device rapid lyric tapping were not exercised here. They should be checked
on the paired iPhone.

## 5. Regression tests and checks

- `AudioExperienceKit/Tests/AESingTests/AESingKernelTests.swift` (12 tests
  passed): ring/crossfade/gain/bypass/underrun/no-clip mixer behavior, native
  separator output quality and real-time speed, native engine preparation with
  no model files, legacy access-policy denial, engine state in diagnostics.
- `OpenTuneCore/Tests/OpenTuneCoreTests/SingTests.swift` (15 tests passed):
  existing DSP/model catalog and legacy separation/FFT tests plus new
  Listenify authorization/isolation and persisted-restore tests.
- Builds: iPhone device build (`scheme OpenTune`, destination
  `id=00008150-001A39AE2293401C`) succeeded and the app was installed on the
  paired iPhone; macOS `OpenTuneMac` build succeeded and `/Applications/OpenTune.app`
  was updated.

## 6. Remaining limitations

- The original lyric-seek crash stack was not available, so this fix is based
  on the concrete race/graph-lifecycle defects found in code rather than a
  reproduced stack trace. Real-device rapid lyric tap testing is still needed
  to confirm the crash is gone.
- `AVAudioEngine` graph reconfiguration still requires stopping/starting the
  engine on handover and seek; the seek loop now serializes this safely, but a
  short interruption (tens of milliseconds) during handover is expected.
- Video Sing recording with seeking during an active take is not offered by the
  current UI; if added later, the recording controller must offset the movie
  timeline when playback seeks.
