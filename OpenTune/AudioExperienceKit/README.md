# Audio Experience

Audio Experience is Listenify's local audio engine: a seven-tier Swift package with C17/C++20
real-time kernels, a lossless container and codec, musical analysis, adaptive and spatial rendering,
a multi-stem studio, a background optimization scheduler, on-device persistence and a SwiftUI
settings surface.

Everything runs on the device. There is no network service, no account, no third-party dependency
and no bundled model weights or HRTF datasets.

- Public product name: **Audio Experience**
- Verified badge text: **Listenify Optimized** (only for verified profiles)
- Container extension: `.ae`
- SDK version: `1.0.0` · container `AEBF v1.0` · codec `AELC v1.0` · analysis `mir-1`

## Requirements

| Requirement | Value |
|---|---|
| Swift tools | 6.2 (`swift-tools-version: 6.2`) |
| Language mode | Swift 6, strict concurrency |
| Platforms | iOS 26, macOS 13 (Apple-only tiers are guarded by `#if canImport(...)`) |
| Dependencies | none |
| C/C++ | C17 and C++20 kernels, no external libraries |
| System frameworks | Foundation, Accelerate, AudioToolbox, CoreAudio, AVFoundation, CoreMotion, SwiftUI, Swift Charts, SQLite (linked `sqlite3`) |

The package declares `.iOS("26.0")` and `.macOS(.v13)`. The portable tiers (`AEFoundation`,
`AEFormat`, `AECodec`, `AEDSP`, `AEIntelligence`, `AEOptimization`) do not import Apple-only
frameworks and are structured so they can be built on other Swift platforms; the playback, hardware,
UI and CLI layers use Apple frameworks behind availability checks.

## Tier map

| Tier | Targets | Responsibility |
|---|---|---|
| 0 | `CAERuntime`, `CAEDSP`, `CAECodec` | lock-free primitives, checksums, arena; biquads, dynamics, resampling, convolution, HOA, FDN, loudness, WSOLA; AELC and Reed–Solomon kernels |
| 1 | `AEFoundation`, `AEFormat`, `AECodec` | shared models; `.ae` container reader/writer; codec bridge, WAV/AIFF/CAF, conversion and verification |
| 2 | `AEDSP`, `AEIntelligence`, `AEOptimization` | render-graph compilation, EQ design; MIR; optimization profiles and gates |
| 3 | `AEHardware`, `AESpatial`, `AEStudio`, `AEStreaming`, `AEPlayback` | routes and HAL; HOA/HRTF/rooms; stems and practice; range streaming and radio; unified playback host |
| 4 | `AEPersistence`, `AEScheduler`, `AEDiagnostics`, `AEHostAdapters` | SQLite catalog and blob store; queue and governor; privacy-safe diagnostics; host bridges |
| 5 | `AudioExperienceKit` | public actor facade (`AudioExperience`) |
| 6 | `AEUI`, `AECLI` | SwiftUI settings/badge/marketing surfaces; the `ae` command-line tool |

A target may import only targets in a strictly lower tier. The authoritative rules are in
[`CONTRACT.md`](CONTRACT.md).

## Products

| Product | Kind | Use |
|---|---|---|
| `AudioExperienceKit` | library | the complete SDK and its facade |
| `AudioExperienceCore` | library | portable tiers without playback or UI |
| `AudioExperienceUI` | library | SwiftUI views, badge and settings |
| `ae` | executable | inspection, encoding, verification, analysis, benchmarks |

## Quick start

```swift
import AudioExperienceKit

// One instance per process. A storage root enables persistence and the background scheduler.
let sdk = try await AudioExperience.initialize(
    configuration: .default,
    hostBridge: hostBridge,
    storageRoot: applicationSupport
        .appendingPathComponent("OpenTune/AudioExperience", isDirectory: true)
)

// Inspect before decoding: format, provenance, stream and stem counts, warnings.
let inspection = try await sdk.inspectSource(at: fileURL)
print(inspection.provenance?.summary ?? "unknown provenance")

// Analysis decodes the file and runs the local MIR pipeline.
let analysis = try await sdk.analyzeFile(
    at: fileURL,
    includeWaveform: false,
    includeFingerprint: false
)

// Optimization returns evidence, not a promise. Only a verified profile may show the badge.
let track = AETrackDescriptor(
    id: songID,
    title: title,
    artist: artist,
    album: album,
    durationSeconds: inspection.durationSeconds,
    sourceURL: fileURL,
    provenance: inspection.provenance!
)
let profile = try await sdk.optimize(track: track, intelligence: analysis)
if profile.isVerified {
    // Render "Listenify Optimized" with AESupportedLabelUI(state: profile.state).
}
```

Playback goes through the single unified host:

```swift
try await sdk.playFile(at: fileURL, track: track, mode: .adaptive)
let path = await sdk.signalPath()          // what is actually running
let null = try await sdk.verifyOriginalAudio()  // decoded PCM == output PCM
```

Spatial and studio entry points:

```swift
let bank = try await sdk.binauralFilters(for: hrirSet, order: 2)
let binaural = try await sdk.renderBinaural(soundfield: hoa, bank: bank)

try await sdk.studio.load(stems: stems, sampleRate: 48_000)
try await sdk.studio.setSettings([frontLeft, vocal, drums])
let block = try await sdk.studio.render(frames: 512)
```

The facade is an actor. Calls from the main actor must be `await`ed; real-time audio never calls back
into the actor.

## Command line

Build and run the tool from the package directory:

```sh
swift build --product ae
.build/debug/ae help
```

| Command | Purpose |
|---|---|
| `ae inspect <file> [--json] [--chunks]` | inspect a source or `.ae` container |
| `ae encode <in> -o <out.ae> [--profile P]` | encode lossless AELC into `.ae` |
| `ae decode <in.ae> -o <out.wav> [--verify]` | decode to bit-exact PCM |
| `ae convert <in> -o <out> [--format F]` | convert while preserving provenance |
| `ae verify <file.ae> [--json]` | verify CRCs, frames and the Merkle tree |
| `ae repair <corrupted.ae> -o <out.ae>` | verify and rewrite a recoverable container |
| `ae analyze <file> [--json] [--write-sidecar]` | run the local MIR pipeline |
| `ae optimize <file> [--json]` | build a verified optimization profile |
| `ae extract-metadata <in.ae> [--lyrics]` | extract chunks and metadata |
| `ae extract-stems <in.ae> -o <dir>` | extract native stems to WAV |
| `ae pack-immersive --manifest <scene.json>` | author an immersive `.ae` container |
| `ae render-binaural <in.ae> -o <out.wav>` | render a binaural version |
| `ae diff-pcm <a> <b> [--json]` | compare two files sample by sample |
| `ae signal-path [--device <id>]` | list audio output devices (macOS) |
| `ae benchmark [--codec] [--dsp] [--mir]` | measured throughput on generated signals |
| `ae capabilities [--json]` | report compiled capabilities |
| `ae version` | print SDK and spec versions |

Exit codes: `0` ok, `1` error, `2` usage, `3` validation, `4` unsupported or unavailable,
`5` PCM mismatch. Every command that accepts `--json` prints machine-readable output and never mixes
it with progress text.

## Platform matrix

| Capability | iOS | macOS | Notes |
|---|---|---|---|
| AEBF container / AELC codec | yes | yes | portable Swift + C |
| Analysis, optimization profiles | yes | yes | on-device |
| Playback through AVFoundation | yes | yes | the AVFoundation output path is not covered by automated tests |
| CoreAudio HAL, exclusive access | — | yes | guarded by `canImport(CoreAudio)` |
| Head tracking | yes | — | CoreMotion availability checked at runtime |
| SwiftUI settings and badge | yes | yes | macOS uses the same views |
| Background scheduler | yes | yes | BGTaskScheduler on iOS |
| `ae` CLI | — | yes | executable target |
| SOFA import | yes | yes | user-supplied file; no dataset bundled |

## Package layout

```
Sources/
  CAERuntime, CAEDSP, CAECodec     Tier 0 C/C++ kernels and Swift overlays
  AEFoundation, AEFormat, AECodec  Tier 1 models, container, codec bridge
  AEDSP, AEIntelligence, AEOptimization
  AEHardware, AESpatial, AEStudio, AEStreaming, AEPlayback
  AEPersistence, AEScheduler, AEDiagnostics, AEHostAdapters
  AudioExperienceKit               public facade
  AEUI, AECLI                      UI and tool
Specifications/                    wire formats and profile schema
Documentation/                     architecture, provenance, integration, limitations
Tests/                             XCTest suites per tier
```

## Verification

```sh
cd OpenTune/AudioExperienceKit
swift build
swift test
swift test --filter "AEUITests."
```

The test suites assert real invariants: bit-exact AELC round trips, container CRC and Merkle
verification, crossover and loudness math, HRTF and upmix behavior, queue deduplication, settings
round-trips and badge gating. No test asserts fabricated measurements.

## Honest limitations

The full list is in [`Documentation/LIMITATIONS.md`](Documentation/LIMITATIONS.md). The most important
ones:

- **No HRTF dataset is bundled.** The procedural HRIR is a synthetic rigid-sphere model and is labelled
  as such; it is not a measurement of any person.
- **FLAC and ALAC are detected, not decoded.** They are inspected for provenance and routed to a host
  decoder; native decoding is WAV, AIFF, CAF and `.ae`.
- **Formant-preserving pitch shifting is not implemented.** The WSOLA kernel rejects that request
  instead of quietly shifting formants.
- **FDN reverberation times are approximate**, computed from the feedback matrix design rather than
  measured from an impulse response.
- **The AVFoundation output path is untested** in CI; the null-verifiable render path is tested.
- **The HDF5 reader rejects chunked datasets.** A SOFA file using HDF5 chunking must be re-saved with
  contiguous storage.
- **No performance number in this repository is a guarantee.** `ae benchmark` measures the machine it
  runs on; results vary by device, build and thermal state.

## Licence

See [`LICENSES/THIRD_PARTY.md`](LICENSES/THIRD_PARTY.md) and [`LICENSES/NOTICE.md`](LICENSES/NOTICE.md).
The package has no third-party dependencies and bundles no datasets, audio or model weights.
