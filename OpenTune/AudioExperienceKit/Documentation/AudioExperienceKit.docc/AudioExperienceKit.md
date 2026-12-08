# Audio Experience

A local, seven-tier audio engine for playback, analysis, adaptive and spatial rendering, multi-stem
studio work, optimization and diagnostics.

## Overview

Audio Experience is one Swift package with a deliberately narrow public surface. Hosts create a
single `AudioExperience` actor and use its facade methods; everything below it is an implementation
detail.

The dependency graph is a DAG. Tier 0 contains real-time-safe C17/C++20 kernels. Tier 1 holds the
shared models, the `.ae` container and the lossless codec bridge. Tiers 2–4 add DSP and analysis,
spatial/studio/streaming/playback, then persistence, scheduling, diagnostics and host adapters.
Tier 5 is the facade. Tier 6 is SwiftUI and the `ae` command-line tool.

Three rules shape the API:

1. **Provenance is data.** `AESourceProvenance` records the real origin of a recording and no layer
   may upgrade it by inference.
2. **Verification is evidence.** An optimization profile is `optimized` only when every required gate
   ran and passed; the badge is never optimistic.
3. **Unimplemented capabilities throw.** They do not silently degrade or pretend.

## Getting started

```swift
import AudioExperienceKit

let sdk = try await AudioExperience.initialize(
    configuration: .default,
    hostBridge: MyHostBridge(),
    storageRoot: applicationSupport
        .appendingPathComponent("OpenTune/AudioExperience", isDirectory: true)
)

let report = try await sdk.inspectSource(at: url)
let analysis = try await sdk.analyzeFile(at: url)
let profile = try await sdk.optimize(track: track, intelligence: analysis)
```

`AudioExperience` is an actor. Call it with `await` from the main actor; real-time audio never calls
back into it.

## Topics

### Essentials

- `Documentation/ARCHITECTURE.md` — layers, concurrency and failure philosophy
- `Documentation/PROVENANCE.md` — fidelity rules and estimated-content labels
- `Documentation/INTEGRATION.md` — Listenify host wiring and feature flag
- `Documentation/LIMITATIONS.md` — the verified limitation list

### Wire formats

- `AEBF v1 container` — see `Specifications/AEBF-v1.md`
- `AELC v1 codec` — see `Specifications/AELC-v1.md`
- `Optimization profile v1` — see `Specifications/AEOptimization-Profile-v1.md`
- `Spatial scene and OTML v1` — see `Specifications/AESpatial-OTML-v1.md`
- `Diagnostic bundle v1` — see `Specifications/AESignalPath-Bundle-v1.md`

### Public facade

- `AudioExperience` — the single actor hosts use
- `AEConfiguration` — additive, versioned settings
- `AESourceProvenance` — the truth about a recording's origin
- `AEOptimizationProfile` — evidence, digest and verification result
- `AESignalPathReport` — what the render path is actually doing

### UI

- `AESupportedLabelUI` — the only view that renders the verified badge
- `AudioExperienceSettingsView` — the Audio Experience settings sections
- `OAXImmersiveMarketingUI` — the marketing card, sheet and onboarding surfaces

## Catalog placement

This catalog lives at `Documentation/AudioExperienceKit.docc`. DocC only associates a catalog with a
target when it is inside the target's source directory (or declared as a resource path). To build
documentation, copy or symlink this catalog into `Sources/AudioExperienceKit/` as
`AudioExperienceKit.docc`, or add it explicitly to the target's resources. The Markdown files are
complete as written; no symbol graph is required to read them.

## Versioning

The SDK reports `1.0.0`, container `AEBF v1.0`, codec `AELC v1.0` and analysis `mir-1`. Container
major versions are not backward compatible; profile schema versions invalidate rather than migrate.
