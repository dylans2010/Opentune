# Listenify Engine — Performance

## 1. Previous architecture and bottlenecks

Before this change, the Listenify Sing engine (`AudioExperienceKit/.../AESing`)
still depended on the legacy Core ML UVR MDX-Net Voc FT model:

- `AESingModelManager` located/compiled an on-disk `.mlpackage`;
  `AESingRealtimeBackend.prepare()` compiled and loaded it; `Player` and
  `AudioEnginePlayer` refused to activate the engine unless the model package
  was present.
- `AESingInferenceEngine.separateSegment` ran 262,144-sample windows (about
  5.94 s) through 256 frames of 6,144-point STFT/ISTFT and a `[1,4,3072,256]`
  Core ML input/output. The first processed audio waited for a full 262,144-frame
  decode and model inference; the processed ring was sized to `262144` frames.
- Model loading on first activation cost time and memory, and the engine was not
  independent of third-party models. That whole model path has been removed from
  the native engine.

## 2. Implemented native engine

- **Native DSP separator:** `AESingInferenceEngine`
  (`AudioExperienceKit/Sources/AudioExperienceKit/AESing/AESingInferenceEngine.swift`)
  has no Core ML import and no model files. It uses Accelerate/vDSP-backed STFT
  and ISTFT (`AESingDSP.swift`, Hann window, 1,024-point FFT, 256-sample hop)
  over short 16,384-sample windows (0.37 s). For each time/frequency bin it
  estimates the phase-coherent centre signal from `mid = (L + R) / 2` and
  `side = (L - R) / 2`, applies a frequency-weighted vocal mask (90–180 Hz
  low roll-off, 200–700 Hz presence weighting, 6.5–11 kHz air roll-off) with
  temporal smoothing (fast attack / slower release), and derives the
  instrumental estimate as `original - centreVocal`. Side content, stereo width
  and transients remain in the instrumental estimate; `mid`/`side` analysis is
  done per bin without extra channel transforms.
- **Streaming pipeline:** `AESingStreamProcessor` decodes the current source at
  44.1 kHz stereo in 8,192-frame chunks with a bounded `AVAudioPCMReader`,
  writes to the original ring, runs the native separator on each 16,384-frame
  window, overlap-adds half-window (8,192-frame) outputs via the existing
  equal-power crossfade and writes 4-channel (vocal/instrumental) data into the
  processed ring. No full-song pass, no file output and no persistent stems are
  created.
- **Real-time mixer:** `CAESing.cpp` keeps its preallocated ring buffers and
  lock-free/allocation-free `caes_render_process`: render callback only reads
  rings, applies gain smoothing (8 ms), bypass blend (15 ms), original→processed
  crossfade (default 120 ms) and 2 ms underrun fallback fade; output is clamped.
- **Immediate activation and prefill:** `AESingEngine.prepareModel()` only warms
  FFT tables/setup caches and a silence window (no files). `AudioEnginePlayer`
  keeps existing playback running while `AESingRealtimePlayback.waitUntilPrimed`
  buffers 12,288 original frames (about 0.28 s) with a 250 ms cap, then hands
  over to the source node. There is no model download, compile or full-song
  preparation step.
- **Slider:** `Player.setSingVocalLevel` → `AudioEnginePlayer.setVocalLevel` →
  `AESingRealtimePlayback.setVocalIntensity` → `caes_render_set_gain`. It changes
  a target gain atomically; no engine restart, graph rebuild, seek or processing
  session is created. `AESingDiagnostics.recordSliderUpdate()` counts updates.
  The percentage preparation pill is bypassed in Listenify mode
  (`SingVocalLevelControl` shows the slider immediately and activates on drag).
- **Memory:** per-session bounded buffers:
  - original ring: `262,144` frames × 2 channels × 4 bytes ≈ 2.0 MB,
  - processed ring: `196,608` frames × 4 channels × 4 bytes ≈ 3.0 MB,
  - decoder/converter buffers: two 8,192-frame `AVAudioPCMBuffer`s,
  - window arrays are bounded by the 16,384-frame segment and released when the
    stream task is cancelled; no accumulated song-length buffers.
  `AESingRealtimePlayback.stop()` cancels the stream task and releases the
  session; `AESingEngine.releaseResources()` unloads native state.
- **Thermal/battery:** `AESingResourceManager` and `AESingQualityManager` are
  still updated from `AppPerformanceSystem` policy. Under critical thermal
  pressure/low power + serious pressure, the stream processor bypasses vocal
  separation for that window (original mix passes through) and keeps playback
  alive without touching any model. The native DSP is much lighter than the old
  262,144-sample Core ML window, so throttling should be rare.
- **Diagnostics:** `AESingDiagnosticsSnapshot` now includes `engineState`,
  `modelInitializationMs` (native warm-up), activation latency (time to first
  processed block), last/average processing time, real-time factor (relative to
  the 8,192-frame hop), ring utilization, underruns, resident memory, thermal
  state, fallback/blocked events, `lastSeekRecoveryMs`, `seekRecoveryCount`,
  `sliderUpdateCount`, and explicit zero persistent separated bytes / zero
  full-song preprocessing count. Core authorization reports blocked legacy
  operations (`SingBackendAuthorization.diagnostics()`).

## 3. Engine lifecycle

`AESingEngineState` (`inactive`, `initializing`, `ready`, `processing`,
`seeking`, `paused`, `recovering`, `stopping`, `failed`) is tracked centrally by
`AESingEngine` (main actor) and updated on prepare, session start/stop, host
seeking/pause/recover transitions and release. `AESingEngine` is the single
owner of the active real-time playback (`AESingPlaybackCoordinator` stops older
playback on attach); the UI observes player Sing state while this layer reports
engine readiness.

## 4. Measurements

Measured on this Mac (macOS, `swift test --filter AESingKernelTests`, debug test
configuration) on 2026-12-20:

- Native `separateSegment` for one 16,384-sample window: **46.8 ms** in the
  test run (`testNativeSeparatorIsFasterThanRealTime` asserts it is below the
  playback window duration). The hop it produces is 8,192 frames = **185.8 ms**
  of audio, so the measured real-time factor is about **0.25×** (test build,
  first-call allocation effects included).
- Activation no longer waits for model compile/load; `prepareModel()` warms one
  silence window and cache tables.

What was **not** measured: no Instruments Time Profiler/Allocations or thermal
measurement was run on the iPhone in this session, and no before/after device
benchmark of the old Core ML pipeline was reproducible here (the legacy model
package is not present in this workspace). The 46.8 ms number is a macOS debug
measurement, not a device performance claim.

## 5. Remaining limitations

- The native separator is DSP-based (centre-channel spectral masking), not a
  neural source separator; it attenuates center-panned vocals and preserves side
  content/stereo width, but hard-panned or reverb-heavy vocals are only partially
  attenuated. Quality differs from the legacy UVR model; the legacy backend
  remains available when the user disables **Use Listenify Engine**.
- Per-window Swift arrays allocate on the background processing task (never in
  the audio render callback); this is bounded per window but not allocation-free
  in the streaming task. The render callback itself allocates nothing and takes
  no locks.
- `AESingQualityProfile` currently does not change FFT/window complexity (the
  native path is already far below real time); adaptive profile labels are kept
  for diagnostics/UI continuity.
- No device thermal/battery profiling was run in this session.
