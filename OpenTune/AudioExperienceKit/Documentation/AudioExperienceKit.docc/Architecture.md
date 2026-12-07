# Architecture

## Seven tiers

| Tier | Targets | Purpose |
|---|---|---|
| 0 | `CAERuntime`, `CAEDSP`, `CAECodec` | real-time safe C/C++ kernels, checksums, FEC |
| 1 | `AEFoundation`, `AEFormat`, `AECodec` | portable models, `.ae` container, lossless codec + PCM |
| 2 | `AEDSP`, `AEIntelligence`, `AEOptimization` | graph planning, MIR, profiles |
| 3 | `AEHardware`, `AESpatial`, `AEStudio`, `AEStreaming`, `AEPlayback` | platform audio, spatial, studio, streaming |
| 4 | `AEPersistence`, `AEScheduler`, `AEDiagnostics`, `AEHostAdapters` | storage, background work, telemetry, host bridges |
| 5 | `AudioExperienceKit` | public facade |
| 6 | `AEUI`, `AECLI` | SwiftUI and the `ae` tool |

A target may only depend on lower tiers. Tiers 0–2 have no Apple-framework dependency and build on
Linux.

## Ownership

- `AudioExperience` is the single actor roots the subsystem graph.
- `AEUnifiedPlaybackHost` is the only playback engine; the app must not create another.
- `AEPlaybackEngine` exposes async streams for signal path and render telemetry.
- `AEIntelligenceEngine` caches by content digest; a second analysis store is never opened.
- `AELibraryScheduler` owns the single `AEPersistenceStore` for its root.

## Real-time boundary

Control threads compile graphs and publish them atomically. The render thread only reads snapshots,
runs kernels from preallocated memory and writes telemetry atomics. See
`Specifications/AERT-Safety-Contract.md`.
