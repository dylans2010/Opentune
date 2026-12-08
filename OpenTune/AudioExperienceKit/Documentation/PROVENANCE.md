# Provenance

Audio Experience never upgrades a source's quality by inference. Every displayed fidelity claim comes
from `AESourceProvenance`, which is captured at inspection, carried through decode and conversion,
written into the container, copied into profiles and sidecars, and rendered by the UI.

## 1. The record

| Field | Meaning |
|---|---|
| `sourceContainer` | original container (`wav`, `aiff`, `flac`, `m4a`, `mp3`, `ae`, `hls`, `http`) |
| `sourceCodec` | original codec (`LPCM`, `ALAC`, `FLAC`, `AAC`, `MP3`, `Opus`, `AELC`) |
| `bitrateKbps` | original bitrate when known; `nil` when the source did not expose one |
| `sampleRate`, `bitDepth`, `channelCount` | decoded source format |
| `channelLayout` | layout name when known |
| `encodedBy` | encoder or tool when known |
| `sourceDigest` | lowercase hex SHA-256 of the source payload; empty when never computed |
| `isLossyOrigin` | true if the signal passed through any lossy encoder, ever |
| `isNativeContainer` | true for a native `.ae` container |
| `stemsAreEstimated` | true when stems came from a separation model |
| `objectsAreEstimated` | true when objects were derived from analysis |
| `reencoded` | true when the host re-wrapped or transcoded the file |
| `notes` | known limitations worth telling the user |

## 2. Quality tiers

`qualityTier` is computed only from the record:

| Tier | Rule |
|---|---|
| `lossyHigh` | lossy origin and `bitrateKbps ≥ 256` |
| `lossyStandard` | lossy origin below 256 kbps (or unknown bitrate) |
| `highResolutionLossless` | not lossy, `bitDepth ≥ 24` and `sampleRate ≥ 88 200` |
| `lossless` | not lossy, `bitDepth ≥ 16` |
| `unknown` | neither condition holds |

A lossy source can never become lossless. Transcoding it into a `.ae` container records the original
lossy codec and sets `reencoded`, so the badge and the signal path still tell the truth.

## 3. Estimated content

Derived content is labelled, never hidden:

- separated stems carry `stemsAreEstimated` and a model version on each estimated stem descriptor;
- upmixed objects carry `objectsAreEstimated` and `isEstimated` on each object;
- a stereo-to-immersive result reports that it was derived from stereo, not captured as immersive;
- a synthetic HRTF is `AEHRTFProvenance.syntheticSphericalHead`, whose attribution explicitly says it
  is not a measurement.

## 4. Where provenance is enforced

| Stage | Enforcement |
|---|---|
| inspection | `AEConversionEngine.inspect` fills the record from real headers and decoded sample data |
| decode | `AEDecodedAudio.provenance` is carried unchanged |
| conversion | the converter preserves the original record and sets `reencoded` when it rewrites |
| container | `PROV` stores every field; `AEProvenanceSummary` mirrors the four disclosure-critical bits |
| profile | the profile embeds the full record and gates reject incomplete provenance |
| sidecar | the sidecar manifest embeds the record |
| UI | the signal-path sheet and settings show the tier; the badge never implies lossless for a lossy source |
| diagnostics | the bundle reports capabilities and counts, not titles or file paths |

## 5. Honesty rules

1. Do not infer a better codec, bit depth or sample rate from an extension or a file name.
2. Do not mark a profile verified when the source digest is missing.
3. Do not show **Listenify Optimized** for `notAnalyzed`, `queued`, `analyzing`, `optimizing`,
   `outdated`, `unsupported` or `failed`.
4. Do not call a synthetic HRIR measured.
5. Do not present estimated stems or objects as artist-authored.
6. Do not claim a measured performance number that was not measured on the machine in question.

## 6. Digest rules

`sourceDigest` is SHA-256 over the source payload (or decoded PCM where documented) and is lowercase
hex. The profile digest covers the profile body excluding `profileDigest` and `createdAt`, so
re-planning identical inputs is deterministic. The invalidation key additionally covers the analysis
version, profile schema version, format spec version and the settings digest; cosmetic settings do
not invalidate profiles.
