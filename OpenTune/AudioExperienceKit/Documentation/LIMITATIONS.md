# Limitations

This list is deliberately narrow: each item is a real limitation of the current code, not a roadmap
promise. Items are added only after verifying the behavior in source or tests.

## Format and codec

- **AELC encodes integer PCM only** at 16, 24 or 32 bits. Float PCM must be converted first.
- **AELC v1 stores `totalFrames` in 32 bits.** A single stream longer than 4 294 967 295 frames
  (about 24.8 hours at 48 kHz) cannot be represented.
- **AEBF v1 readers accept only major version 1.** Unknown critical chunks are rejected.
- **FLAC and ALAC decoding uses the platform converter.** On Apple platforms `ExtAudioFile` decodes
  both at the file's own bit depth; bit-exactness is covered by tests against ffmpeg-encoded fixtures.
  Ogg-encapsulated FLAC and lossy MPEG-4 audio are still rejected.
- **Chunked HDF5 storage is supported only without filters.** The reader follows the v1 chunk B-tree;
  a chunk that uses HDF5 compression or a filter is rejected with a real error, not decoded blind.
- **SOFA import is a strict subset.** Exactly two receivers, at most 4096 taps, a 256 MiB file cap and
  the documented dataset paths are required. Other conventions are rejected instead of guessed.
- **The container is 8-byte aligned with a 20-byte chunk header.** There is no "compact" packing mode.

## Spatial

- **No HRTF dataset is bundled.** The procedural HRIR is a Woodworth ITD + rigid-sphere head-shadow
  model. It is labelled `Synthetic Spherical Head` and must never be described as measured. A real
  binaural result requires a user-supplied SOFA file or a licensed dataset.
- **HOA order is limited to 1–3.**
- **Room acoustics is an image-source + FDN model**, not a wave-equation solver. It does not model
  diffraction around arbitrary geometry.
- **FDN decay is measured, not certified.** `AERoomAcousticsEngine.measureRT60` renders the impulse
  response and fits T30 per octave group; the preset table is only a fallback when the IR is too
  short. The model is still an image-source + FDN approximation, not a wave solver.
- **Stereo-to-immersive is a decomposition, not a remix.** Direct/ambient separation cannot recover
  information that was never in the stereo master, and the result stays marked as derived.

## DSP and playback

- **Formant preservation is a post-correction stage.** `FormantPreserver` restores the source
  cepstral envelope after WSOLA, which keeps resonances near their original frequencies. It is a
  whole-signal/overlap envelope correction, not a phase-vocoder resynthesis, so dense polyphonic
  material can still show some smearing.
- **WSOLA time/pitch quality depends on the source.** Transients and sustained pitched material are
  the hard cases; no quality claim is made.
- **The AVFoundation graph is tested offline, not on device.** `AERealtimeAudioOutput` is rendered in
  `AVAudioEngine` manual-rendering mode (non-silent, correctly framed, clean stop); real hardware
  latency and route changes still need a device check.
- **Live transition handoff is a pre-rendered buffer swap.** `AEUnifiedPlaybackHost` renders the
  overlap once, swaps decks at the fade boundary and starts the next deck at its incoming cue; the
  real-time graph must consume `renderBlock` output for this to be heard.
- **Head tracking is availability-checked at runtime.** No head-tracked session is exercised in CI, and
  no claim is made about latency on a specific device.
- **Exclusive access (hog mode) is macOS-only** and requires the device to support it.

## Analysis and optimization

- **Analysis is local and heuristic.** Tempo, key, chords, structure and cue points are estimates;
  confidence values are reported where the estimator provides them.
- **A profile is only verified when every required gate actually ran.** Missing metrics produce
  `failed`, not `optimized`.
- **The verified badge requires `.optimized`** (or an explicitly disclosed `.partiallySupported`
  state). There is no optimistic badge.
- **No loudness certification is claimed.** BS.1770/EBU R128-style measurement is implemented, but the
  implementation is not certified by a standards body and was not measured against a reference
  suite in this repository.
- **No performance numbers are published.** `ae benchmark` prints measured throughput for the machine
  that runs it; those numbers are not portable guarantees.

## UI

- The SwiftUI surfaces are rendered offscreen in tests (`ImageRenderer`/`NSHostingView`) to prove the
  view trees draw real pixels, but **the layout has not been reviewed by a person on a device**.
  Check Dynamic Type, VoiceOver and reduced-motion behavior before shipping.
- The macOS and iOS settings share views; platform-specific rows are hidden the other platform, but
  only compilation verifies that split.

## Platform

- The package declares iOS 26 and macOS 13. The portable tiers avoid Apple frameworks, but the
  package manifest itself targets Apple platforms.
- Background optimization on iOS depends on `BGTaskScheduler`; the system decides when the task runs.
- Diagnostics never include media or identifiers, which also means they cannot reproduce an
  audio-specific bug from the bundle alone.
