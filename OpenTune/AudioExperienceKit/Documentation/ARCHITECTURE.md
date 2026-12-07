# Architecture

Audio Experience is a layered, on-device audio engine. The dependency graph is a DAG: a target may
import only targets in a strictly lower tier. This keeps the real-time kernels independent of
Apple frameworks and makes each layer testable on its own.

## 1. Layers

```
Tier 6  AEUI            AECLI
           \             /
Tier 5      AudioExperienceKit (facade actor)
              |
Tier 4  AEPersistence  AEScheduler  AEDiagnostics  AEHostAdapters
              \             |            |              /
Tier 3  AEHardware  AESpatial  AEStudio  AEStreaming  AEPlayback
              \         |         |         |          /
Tier 2  AEDSP     AEIntelligence     AEOptimization
              \         |                /
Tier 1  AEFoundation  AEFormat  AECodec
              \         |        /
Tier 0  CAERuntime  CAEDSP  CAECodec
```

### Tier 0 — real-time kernels

- `CAERuntime`: single-producer/single-consumer ring buffers, epoch snapshots, arena allocation,
  watchdog, CRC-32C/16/8 and XXH64. No allocation or locks on the audio thread.
- `CAEDSP`: ZDF/biquad filters, Linkwitz–Riley crossovers, compressor/limiter, polyphase resampler,
  partitioned convolution, HOA and MagLS, FDN reverb, BS.1770 loudness, psychoacoustic models,
  WSOLA time/pitch, render-graph kernels.
- `CAECodec`: bit writer/reader, AELC encoder and incremental decoder, Rice/rANS entropy backends,
  Reed–Solomon erasure coding.

Kernels expose C headers under `Sources/CAE*/include` and are imported directly by Swift.

### Tier 1 — models, container, codec bridge

- `AEFoundation` owns the shared value types: audio format and PCM buffers, provenance, optimization
  state, configuration, errors, telemetry, SHA-256 and binary IO. It is the single source of truth for
  models used by every other target.
- `AEFormat` implements the AEBF v1 container: superblock, chunk framing, payload codecs, reader,
  writer, seek table, Merkle tree, FEC region and the sidecar manifest.
- `AECodec` bridges the AELC kernel, reads and writes WAV/AIFF/CAF, detects other formats, converts
  with provenance preservation and verifies bit-exact round trips.

### Tier 2 — processing, analysis, optimization

- `AEDSP` compiles a typed node graph into an executable render plan with latency compensation, EQ
  design, limiter control, room parameter solving and deterministic offline rendering.
- `AEIntelligence` runs the local MIR pipeline: spectral and temporal descriptors, beat/downbeat
  tracking, key and chord estimation, loudness, structure, vocal activity, cue points, fingerprints
  and a waveform pyramid.
- `AEOptimization` turns analysis into a serialisable processing plan, seals it with a digest and
  evaluates the verification gates described in
  [`../Specifications/AEOptimization-Profile-v1.md`](../Specifications/AEOptimization-Profile-v1.md).

### Tier 3 — devices, space, stems, streaming, playback

- `AEHardware` observes output routes, queries CoreAudio devices, requests exclusive access, reads
  head tracking, handles interruptions and imports audiograms.
- `AESpatial` builds scenes, renders HOA, compiles binaural filter banks from HRIR sets, decodes to
  speaker layouts, decomposes stereo into direct/ambient and models room acoustics.
- `AEStudio` synchronises multiple stems, provides per-stem channel strips, pitch/tempo practice,
  beat-snapped loops, mix presets and the single separation orchestrator.
- `AEStreaming` handles HTTP range fetches, a jitter buffer, progressive `.ae` demuxing, resumable
  partial files and bounded live-radio processing.
- `AEPlayback` is the one playback host: it owns the render graph, the Original Audio bypass, dual
  decks for transitions, serialized graph mutation, the real-time watchdog and the AVFoundation
  output.

### Tier 4 — persistence, scheduling, diagnostics, adapters

- `AEPersistence` stores a SQLite catalog, a content-addressed blob store and eviction policy under a
  quota with a free-space floor.
- `AEScheduler` runs a persistent, deduplicated optimization queue, governed by thermal and battery
  state, with a download-completion hook and platform background tasks.
- `AEDiagnostics` collects lock-free telemetry, latency histograms, graph snapshots and exports the
  privacy-safe bundle described in
  [`../Specifications/AESignalPath-Bundle-v1.md`](../Specifications/AESignalPath-Bundle-v1.md).
- `AEHostAdapters` adapts playback, creative, discovery and system services for a host application.

### Tier 5 — facade

`AudioExperience` is a single actor that owns exactly one playback host, intelligence engine,
optimization engine, converter, hardware observer, diagnostics center, spatial engine, studio
controller and — when a storage root is supplied — one persistence store and its scheduler. Hosts
must not construct competing instances. The facade re-exports `AEFoundation` and curates everything
else behind extension files: playback, spatial/studio, intelligence/optimization, conversion and
verification, diagnostics.

### Tier 6 — surfaces

- `AEUI` provides the Audio Experience settings sections, the marketing card, the Now Playing sheets
  and `AESupportedLabelUI`, the only view allowed to render **OpenTunes Optimized**.
- `AECLI` provides the `ae` tool for inspection, encoding, verification, analysis and measured
  benchmarks.

## 2. Concurrency model

- Kernels are real-time safe and are called from the audio render thread through preallocated buffers.
- State that crosses threads is `Sendable`; mutable engines are actors or guarded by the serialized
  graph mutation actor.
- `AudioExperience`, `AEConversionEngine`, `AESpatialEngine`, `AEPersistenceStore`, the scheduler and
  the diagnostics center are actors or actor-like; UI observes snapshots, never live kernel memory.
- Telemetry and signal-path reports travel through `AsyncStream`s. Slow consumers drop stale
  intermediate values rather than blocking audio.

## 3. Original Audio guarantee

`AEProcessingMode.originalAudio` bypasses every optional stage. `verifyOriginalAudio()` renders the
loaded buffer through the bypass path and asserts sample identity (`decoded PCM == output PCM`) before
returning. The UI reports the verified path; it does not merely assume it.

## 4. Provenance flow

Provenance enters through the inspector, is carried by the decoded audio, written into every `PROV`
chunk, copied into profiles and sidecars, and read by the UI. No layer may upgrade a quality tier by
inference. See [`PROVENANCE.md`](PROVENANCE.md).

## 5. Storage model

```
Application Support/OpenTune/AudioExperience/
  configuration.json          host-visible settings
  Library.sqlite              catalog (tracks, profiles, queue)
  Blobs/                      content-addressed analysis and artwork blobs
  MixPresets/                 studio presets
  Diagnostics/                exported bundles
```

The scheduler and persistence store live under the same root; a second store on the same files is
never created. Eviction respects a byte quota and a free-space floor and never deletes originals.

## 6. Failure philosophy

- Parseable user input never crashes: containers return `AEError` with a specific reason.
- A missing or unrun verification gate is a failure, not a pass.
- A capability that is not implemented throws `.capabilityUnavailable` rather than degrading silently.
- Diagnostics describe measured state; absent measurements stay absent.
