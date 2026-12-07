# AEOptimization profile v1

Status: implemented · Schema version 1 · Last reviewed against `Sources/AEOptimization`

An optimization profile is the persisted evidence that one recording was analysed, planned and
verified. It is a JSON document (Foundation `JSONEncoder`/`JSONDecoder`) and is stored beside the
sidecar manifest or inside a host database. It never exists as a binary container chunk in v1.

## 1. Document shape

```json
{
  "schemaVersion": 1,
  "trackID": "string",
  "contentDigest": "sha256 hex",
  "provenance": { "...": "AESourceProvenance" },
  "metrics": { "...": "AEAnalysisMetrics" },
  "processingMode": "originalAudio | adaptive | immersive | studio",
  "steps": [ { "...": "AEProcessingStep" } ],
  "loudness": { "...": "AELoudnessRecord" },
  "transitionReady": false,
  "capabilities": { "...": "AECapabilityMatrix" },
  "verification": { "...": "AEVerificationResult" },
  "invalidationKey": "sha256 hex",
  "profileDigest": "sha256 hex",
  "createdAt": 1735689600
}
```

`loudness` is optional. Dates inside the digest are encoded as seconds since 1970. Unknown fields are
ignored by `JSONDecoder`; new fields must be optional so older profiles still decode.

### 1.1 `AEProcessingStep`

| Field | Type | Meaning |
|---|---|---|
| `id` | UUID | stable step identity |
| `kind` | string | `loudnessGain`, `parametricEQ`, `dynamicEQ`, `compressor`, `limiter`, `spatializer`, `acousticRoom`, `resampler`, `dither`, `stemMixer` |
| `name` | string | display label |
| `gainDB` | double | gain applied by this step |
| `eqBands` | `[AEEQBand]` | parametric EQ design |
| `compressor` | `AECompressorParameters` | compressor design |
| `limiter` | `AELimiterConfiguration` | limiter ceiling and release |
| `spatial` | `AESpatialNodeParameters` | spatial node settings |
| `roomPreset` | optional string | acoustic preset identifier |
| `inputSampleRate` / `outputSampleRate` | double | rate conversion context |
| `ditherBits` / `ditherMode` | int / string | dither design |
| `note` | string | human-readable rationale |

### 1.2 `AELoudnessRecord`

| Field | Type | Meaning |
|---|---|---|
| `targetLUFS` | double | configured target |
| `trackLUFS` | double | measured integrated loudness before gain |
| `truePeakDBTP` | double | measured true peak |
| `appliedGainDB` | double | gain the planner chose |
| `isPeakLimited` | bool | gain was reduced to respect the ceiling |

### 1.3 `AEVerificationResult`

| Field | Type | Meaning |
|---|---|---|
| `checks` | array | one entry per gate, see §3 |
| `passedRequired` | bool | every required gate ran and passed |
| `state` | string | `AEOptimizationState` raw representation |
| `evaluatedAt` | date | when the gates ran |
| `policyAllowsPartial` | bool | whether a verified subset may be disclosed |

Each check carries `id`, `title`, `passed`, `wasEvaluated`, `isRequired` and `detail`. A gate that did
not run is **not** a pass: `wasEvaluated == false` fails the required set.

## 2. Digest

`profileDigest` is the lowercase hex SHA-256 of the canonical JSON of the profile **excluding**
`profileDigest` and `createdAt`. Canonical encoding uses sorted keys, unescaped slashes and
`secondsSince1970` dates, so re-planning the same inputs is deterministic.

A profile with an empty or mismatched digest is never treated as verified, even if every other gate
passes.

## 3. Verification gates

`VerificationGate.evaluate` produces exactly these checks, in order:

| `id` | Title | Required by default | Passes when |
|---|---|---|---|
| `integrity` | Source integrity | yes | sample rate in `8 000…768 000` Hz, channel count `1…128`, non-empty source digest and codec |
| `analysis` | Musical analysis | yes | metrics exist; integrated loudness finite and in `−70…3` LUFS (when mode ≠ `originalAudio`); true peak finite and in `−60…12` dBTP; other measured values finite |
| `profileChecksum` | Profile checksum | yes | `profileDigest` equals the recomputed digest |
| `transitionMetadata` | Transition metadata | profile-dependent (`AEGateRequirements.full`) | beat grid and downbeats are available |
| `nativeContainer` | Native container | no (sidecar-first policy) | a native `.ae` container exists when the policy demands one |

Outcomes:

- every required check evaluated and passed → `.optimized`;
- otherwise, if `policyAllowsPartial` **and** `integrity` and `profileChecksum` passed →
  `.partiallySupported(reason:)` naming the missing checks;
- otherwise → `.failed(reason:)` listing each failing required check and its detail.

Missing evidence never upgrades a state. The UI badge is shown only for `.optimized` (or explicitly
for `.partiallySupported` when the policy permits disclosure).

## 4. Invalidation key

```
invalidationKey = SHA256(
    lowercased(contentDigest)     + 0x1F +
    analysisVersion               + 0x1F +
    profileSchemaVersion          + 0x1F +
    formatSpecVersion             + 0x1F +
    settingsDigest
)
```

`settingsDigest` is the sorted-key JSON SHA-256 of only the settings that change the compiled plan;
cosmetic preferences are excluded. A stored profile is outdated when its key differs from the
expected key or its `schemaVersion` differs from `AEOptimizationProfile.currentSchemaVersion`.

`contentDigest` is the SHA-256 of the decoded source PCM or of the original payload, depending on
what the inspector computed; it is never a path or a modification date.

## 5. Lifecycle states

`notAnalyzed` → `queued` → `analyzing` → `optimizing` → `optimized`

Failure and exception states: `partiallySupported(reason:)`, `outdated`, `unsupported(reason:)`,
`failed(reason:)`. Only `optimized` and `partiallySupported` are "verified" in the type system;
`isTerminalFailure` is true for `unsupported` and `failed`.

## 6. Sidecar manifest (`.aesidecar`)

When the policy is sidecar-first, the same evidence is stored as JSON with this shape:

```json
{
  "schemaVersion": 1,
  "contentDigest": "sha256 hex",
  "analysisVersion": "mir-1",
  "profileSchemaVersion": 1,
  "invalidationKey": "sha256 hex",
  "optimizationState": "optimized",
  "provenance": { },
  "metrics": { },
  "loudness": { },
  "transition": { },
  "createdAt": "ISO-8601",
  "updatedAt": "ISO-8601",
  "notes": [],
  "custom": {}
}
```

All keys except `contentDigest` decode with defaults when absent. `custom` preserves unknown
host-specific fields across a decode/encode cycle. The sidecar is metadata only: it never contains
audio, artwork pixels, lyrics text or user identifiers.

## 7. Guarantees

- A profile is data, not a claim: `isVerified` requires the digest, the required gates and
  `.optimized`.
- "Optimized" never means "lossless" for a lossy source. `provenance.isLossyOrigin` is carried
  unchanged and is shown to the user.
- Profiles are invalidated, not silently migrated, when analysis or format versions change.
