# Provenance and the verified badge

## Three fidelity claims

1. **Bit-perfect decoding** — decoder output equals stored PCM.
2. **Unprocessed application output** — zero app DSP; the OS or wireless transport may still alter
   samples.
3. **Bit-perfect hardware path** — only Original Audio + rate-matched exclusive wired DAC + no DSP +
   no software volume.

`AESignalPathReport.fidelity` reports one of these, or `enhancedAudioExperience` when processing is
active. The report lists every real node, its latency and gain, plus honest limitations (Bluetooth,
AirPlay, resampling, lossy source).

## The badge

`AESupportedLabelUI` renders the exact string **OpenTunes Optimized**. It is visible only for a
verified state (`AESupportedLabelGate`). Nothing about playback, downloads or queueing can set the
state to `.optimized`; only the verification gates can.

## Sources that cannot be upgraded

- A lossy source stays `isLossyOrigin` forever, including inside a `.ae` container.
- A stereo up-mix is `Immersive Rendering of Stereo`, never artist-authored.
- Estimated stems are tagged with their model version.
- A wrapped ALAC/FLAC stream keeps its own codec name and is never called AELC.

## Invalidation

Profiles carry `SHA256(content || analysisVersion || profileSchemaVersion || formatSpecVersion ||
settingsDigest)`. Changing any input marks the profile `.outdated` and schedules a rebuild.
