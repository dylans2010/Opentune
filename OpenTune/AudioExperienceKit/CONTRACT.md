# AudioExperienceKit — internal build contract

This file is the coordination contract for the layered build. It is not user documentation.

## Global rules

- Swift 6 language mode, strict concurrency. Everything crossing a concurrency boundary is
  `Sendable`. Public value types are `Codable` + `Sendable` + `Hashable` where plausible.
- No third-party dependencies. Foundation / Accelerate / AudioToolbox / CoreAudio / AVFoundation /
  CoreMotion / Metal / Core ML / SwiftUI only, behind `#if canImport(...)`.
- Tiers build on macOS and Linux (except Tiers 3–6 Apple-only files). Never import `OpenTuneCore`.
- Do not add `fatalError` on parseable user input; return `AEError` values.
- Never claim fidelity that was not measured. Provenance fields carry the truth.

## Tier ownership and imports

| Target | May import | Notes |
|---|---|---|
| CAERuntime | C++ stdlib only | RT-safe primitives, checksums, arena |
| CAEDSP | CAERuntime | Biquad/ZDF, dynamics, limiter, resampler, convolver, HOA, FDN, loudness, time-pitch |
| CAECodec | CAERuntime | Bitstream, AELC encode/decode, Rice/rANS, Reeds-Solomon |
| AEFoundation | Foundation | Shared models (authoritative, written first) |
| AEFormat | AEFoundation, CAERuntime (C checksums), CAECodec (FEC only) | `.ae` container |
| AECodec | AEFoundation, AEFormat, CAERuntime, CAECodec | codec bridge, conversion, verification |
| AEDSP | AEFoundation, CAERuntime, CAEDSP | graph compilation, EQ design, offline render |
| AEIntelligence | + AEDSP | MIR |
| AEOptimization | + AEFormat, AECodec | profiles, transitions |
| AEHardware | AEFoundation | routes, HAL, head tracking |
| AESpatial | AEFoundation, AEFormat, AEDSP, AEHardware, CAEDSP | HOA/scene/binaural |
| AEStudio | + AECodec | stem mixer, practice, separation |
| AEStreaming | AEFoundation, AEFormat, AECodec, AEIntelligence | transport, radio |
| AEPlayback | all lower tiers | playback host |
| AEPersistence | AEFoundation, AEFormat, AEIntelligence, AEOptimization | SQLite + blob store |
| AEScheduler | + AEPersistence, AEStudio | queue/governor |
| AEDiagnostics | + AEPlayback etc. | telemetry |
| AEHostAdapters | + AEPlayback, AEStudio, AEOptimization | bridges |
| AudioExperienceKit | all Tier 1–4 | facade |
| AEUI | AudioExperienceKit | SwiftUI |
| AECLI | AudioExperienceCore (+ Tier 3/4 on macOS) | executable |

## Naming

- Public product name: **Audio Experience**. Never render `OAX`, `AEBF`, `AELC`, `CAE` publicly.
- `OAXImmersiveMarketingUI`, `AESupportedLabelUI`, `Assets UI`, `AudioImmersiveSettingsUIService`
  are exact, mandatory names/paths.
- Verified badge text: **Listenify Optimized** only, only for `.optimized` state.

## AEFoundation type index (authoritative; read the source before extending)

- `AEAudioFormat`, `AESampleFormat`, `AEChannelLayout`, `AESampleTime`, `AESuperclock`, `AEIntegerPCM`,
  `AEFloatPCM`.
- `AESourceProvenance`, `AEQualityTier`, `AEFidelityClass`, `AECapabilityMatrix`, `AETrackDescriptor`.
- `AEOptimizationState`, `AEProcessingMode`, `AESignalPathNode`, `AESignalPathReport`, `AEError`.
- `AEConfiguration` (+ nested `Immersive`, `Adaptive`, `Acoustics`, `Quality`, `Studio`, `Intelligence`,
  `Optimization`, `Storage`, `Hardware`), `AEDSPConfiguration`, `AEEQBand`, `AELimiterConfiguration`.
- `AECacheStore`, `AESourceSeparatorProvider`, `AEHardwareProvider`, `AEHostBridge`, `AEHostLibraryHook`.
- `AERealtimeTelemetry`, `AEProgressUpdate`, `AEDiagnosticEvent`, `AEAnalysisMetrics`.
- `AESHA256`, `AEHex`, `AEBinaryReader`, `AEBinaryWriter`, `AEVarint`, `AEVersionInfo`.

## C kernels

Headers under `Sources/CAERuntime/include`, `Sources/CAEDSP/include`, `Sources/CAECodec/include`.
Include them from C++ with `#include "ae_*.h"`. Swift imports the module name (`import CAEDSP`).

## Test gates

Every target ships XCTest coverage for its mathematically checkable behavior. No snapshots of
fabricated data. Tests must assert real invariants (bit-exactness, null tests, byte layout).
