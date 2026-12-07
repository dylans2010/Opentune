# AEBF v1 — Audio Experience Binary File container

Status: implemented · Spec version 1.0 · Last reviewed against `Sources/AEFormat`

This document describes the on-disk container written and read by `AEFormat`. Every field below is
derived from `Sources/AEFormat/Spec/SuperblockHeader.swift`, `Sources/AEFormat/Spec/Chunks.swift`,
`Sources/AEFormat/Chunks/ChunkCodec.swift` and `Sources/AEFormat/Writer/AEContainerWriter.swift`.
Where this document and the code disagree, the code is authoritative.

## 1. Conventions

- Integers are **little-endian**.
- `u8`, `u16`, `u32`, `u64` are unsigned integers of that width; `i64` is signed.
- `f32` / `f64` are IEEE-754 binary32 / binary64.
- `FourCC` is exactly four printable ASCII bytes (`0x20…0x7E`).
- A **string** is a `u16` byte length followed by that many UTF-8 bytes. The reader caps a string at
  1 MiB unless a tighter cap is documented.
- `CRC-32C` is Castagnoli CRC-32 (polynomial `0x1EDC6F41`, reflected `0x82F63B78`), initial value
  `0xFFFFFFFF`, final XOR `0xFFFFFFFF`.
- A `.ae` file is a 64-byte superblock followed by 8-byte-aligned chunks.

## 2. Superblock (64 bytes, offset 0)

| Offset | Size | Field | Notes |
|---:|---:|---|---|
| `0x00` | 8 | `magic` | `41 45 42 46 0D 0A 1A 0A` (`AEBF\r\n\x1a\n`) |
| `0x08` | 2 | `versionMajor` | `1`; readers reject any other major |
| `0x0A` | 2 | `versionMinor` | `0` |
| `0x0C` | 4 | `layoutProfile` | `1` streamable, `2` archival, `3` sidecar-only |
| `0x10` | 8 | `featureFlags` | bit set, see §2.2 |
| `0x18` | 8 | `superclockRate` | ticks per second; `0 < rate ≤ 4 000 000 000` |
| `0x20` | 8 | `totalDurationTicks` | programme duration in superclock ticks |
| `0x28` | 8 | `primaryTocOffset` | absolute offset of the `SEEK` chunk |
| `0x30` | 4 | `provenanceSummary` | summary bits, see §2.3 |
| `0x34` | 4 | `headerFlags` | see §2.4 |
| `0x38` | 4 | `reserved` | must be `0` in v1.0 |
| `0x3C` | 4 | `crc32c` | CRC-32C over bytes `0x00…0x3B` |

The CRC is verified before any other field is trusted. A mismatch is an `AEError.integrityFailure`
and the file is rejected. An unknown major version is rejected with `AEError.unsupported`; the minor
version is carried through for forward-compatible readers.

### 2.1 Layout profiles

| Value | Profile | Chunk order |
|---:|---|---|
| 1 | Streamable | `PROV`, `STRM`, `SEEK`, optional `MRKL`, `MDAT`, then optional `RSFE`, `FOOT` |
| 2 | Archival | Metadata chunks, optional `MRKL`, `MDAT`, `SEEK` at the tail, then optional `RSFE`, `FOOT` |
| 3 | Sidecar-only | Metadata chunks only; no audio packets |

In both audio profiles the writer emits only the chunks the payload actually needs. `MRKL` is written
when Merkle integrity is requested and packets exist; `RSFE` when FEC is requested; `FOOT` when the
container is finalized.

### 2.2 Feature flags (`featureFlags`, `u64`)

| Bit | Name | Meaning |
|---:|---|---|
| 0 | `losslessNative` | payload is native lossless audio |
| 1 | `compatibilityStream` | a compatibility rendition is present |
| 2 | `multiStem` | more than one audio stream, declared as stems |
| 3 | `nativeObjects` | authored spatial objects are present |
| 4 | `hoaBed` | a higher-order ambisonics bed is present |
| 5 | `acousticEnvironment` | room/acoustic description is present |
| 6 | `synchronizedLyrics` | timed lyrics are present |
| 7 | `fecRecovery` | an `RSFE` chunk protects the prefix |
| 8 | `merkleIntegrity` | an `MRKL` chunk is present |
| 9 | `masteringResidual` | a residual stream is present |
| 10 | `translation` | translated lyrics are present |
| 11 | `artwork` | artwork is embedded |

Flags describe what was written, never what the encoder hopes to add later.

### 2.3 Provenance summary (`u32`)

| Bit | Name |
|---:|---|
| 0 | lossy origin |
| 1 | stems are estimated |
| 2 | objects are estimated |
| 3 | re-encoded by the host |

### 2.4 Header flags (`u32`)

| Bit | Name | Meaning |
|---:|---|---|
| 0 | `headerComplete` | all declared header chunks were written |
| 1 | `finalized` | `FOOT` was written and the file is sealed |
| 2 | `seekable` | `SEEK` contains a usable table |
| 3 | `hasFooter` | a `FOOT` chunk exists |

## 3. Chunk framing

Each chunk is:

| Offset | Size | Field |
|---:|---:|---|
| `0` | 4 | `fourCC` |
| `4` | 4 | `chunkFlags` (`u32`) |
| `8` | 8 | `payloadLength` (`u64`) |
| `16` | 4 | `sequenceID` (`u32`) — the zero-based write order |
| `20` | *n* | payload |
| `20+n` | *p* | zero padding |
| `20+n+p` | 4 | `crc32c` over the 20-byte header **and** the payload (padding excluded) |

`p` is chosen so that `20 + n + 4 + p` is a multiple of 8. The chunk therefore starts 8-byte aligned
and the next chunk starts 8-byte aligned. `SEEK`'s chunk index lists every chunk except `SEEK`,
`RSFE` and `FOOT`; `MRKL` is listed when present.

Chunk flags (`u32`):

| Bit | Name |
|---:|---|
| 0 | critical |
| 1 | compressed |
| 2 | has Merkle leaf |
| 3 | FEC protected |
| 4 | stream fragment |

## 4. FourCC registry

| FourCC | Payload | Critical |
|---|---|---|
| `PROV` | source provenance (§5.1) | yes |
| `STRM` | stream declarations (§5.2) | yes |
| `SYNC` | synchronisation points | yes |
| `MDAT` | audio packets (§5.3) | yes |
| `SEEK` | chunk index + seek table (§5.4) | no |
| `STEM` | stem descriptors | no |
| `AOBJ` | spatial object descriptors | no |
| `OTML` | object automation (§5.5) | no |
| `ACST` | acoustic environment | no |
| `LOUD` | loudness descriptors | no |
| `ANLY` | analysis payload | no |
| `TRNS` | transition cues | no |
| `LYRC` | timed lyrics | no |
| `LTRN` | translated lyrics | no |
| `ARTW` | artwork | no |
| `RSFE` | Reed–Solomon FEC region (§5.7) | no |
| `MRKL` | Merkle tree (§5.6) | no |
| `XMET` | extended metadata | no |
| `FOOT` | footer (§5.8) | no |

Unknown non-critical chunks must be skipped by a conforming reader; an unknown critical FourCC is a
hard error. `PROV`, `STRM`, `SYNC` and `MDAT` are classified as critical in `AEFourCC.critical`.
The current writer emits `PROV`, `STRM` and `MDAT` but not `SYNC`; the reader accepts its absence,
so `SYNC` is reserved for a future synchronisation payload rather than required on disk today.

## 5. Payload layouts

### 5.1 `PROV`

```
string   sourceContainer      // "wav", "aiff", "flac", "m4a", "mp3", "ae", "hls", "http"
string   sourceCodec          // "LPCM", "FLAC", "AAC", "MP3", "Opus", "AELC" …
u32      bitrateKbps          // 0xFFFFFFFF = unknown
f64      sampleRate
u8       bitDepth
u8       channelCount
u8       flags                // bit0 lossy, bit1 native container, bit2 estimated stems,
                              // bit3 estimated objects, bit4 re-encoded
string   encodedBy            // empty when unknown
string   channelLayout        // empty when unknown
u8       digestLength         // ≤ 64
u8[]     sourceDigest         // raw SHA-256 bytes, may be empty
u16      noteCount            // ≤ 256
string[] notes
```

### 5.2 `STRM`

```
u16 count                     // ≤ AELimits.maximumStreamCount (128)
repeat count:
  u16    streamID
  u8     role                 // 0 master, 1 bed, 2 stem, 3 object, 4 residual, 5 compatibility
  string codec
  f64    sampleRate
  u8     bitDepth
  u16    channelLayout.registryCode
  u32    preRollFrames
  u64    frameCount
  string name
```

### 5.3 `MDAT`

```
u32 packetCount
repeat packetCount:
  u16  streamID
  u64  sampleStart            // frame position in the stream
  u32  frameCount
  u32  byteLength
  u8[] data
```

A packet's `data` is an opaque encoded block; for AELC streams it is one or more AELC frames.

### 5.4 `SEEK`

```
u32 chunkCount                // excludes SEEK, RSFE and FOOT
repeat chunkCount:
  FourCC fourCC
  u64    byteOffset
  u64    totalLength          // header + payload + padding + CRC
  u32    sequenceID
u32 seekCount
repeat seekCount:
  i64  tick
  u64  sampleFrame
  u64  byteOffset
  u16  streamID
  u16  reserved               // 0
```

`primaryTocOffset` in the superblock points at this chunk.

### 5.5 `OTML` (object automation)

```
u16 trackCount                // ≤ AELimits.maximumObjectCount (256)
repeat trackCount:
  u16 objectID
  u32 keyframeCount           // ≤ 1 000 000
  repeat keyframeCount:
    varint  tickDelta         // signed zig-zag varint, delta from previous tick
    f32     azimuthDegrees
    f32     elevationDegrees
    f32     distanceMeters
    f32     spreadDegrees
    f32     gainDB
    u8      curve             // AEInterpolationCurve raw value
```

The chunk is binary; the `.otml` name is historical and does not imply JSON.

### 5.6 `MRKL`

```
u32   leafCount
u8[32] root
u8[32][] leaves               // one leaf per MDAT packet, in packet order
```

A leaf is `SHA-256(0x00 || packetPayload)`; an internal node is
`SHA-256(0x01 || left || right)`. A reader recomputes every leaf and the root; any mismatch is an
integrity failure.

### 5.7 `RSFE`

```
u8    version                 // 1
u64   rangeStart              // absolute file offset of the protected region
u64   rangeLength
u32   shardSize               // ≤ 64 MiB
u32   dataShardCount
u32   parityShardCount        // data + parity ≤ 255
u32   parityLength            // must equal parityShardCount * shardSize
u8[]  parity
```

The protected region is every byte before this chunk. Recovery reconstructs up to
`parityShardCount` missing or corrupt shards.

### 5.8 `FOOT`

```
u64   totalFileSize
u64   tocOffset
u8[32] digest                 // SHA-256 of every byte before the FOOT chunk
```

## 6. Limits enforced while parsing

| Limit | Value | Source |
|---|---:|---|
| Max chunk payload | 512 MiB | `AELimits.maximumChunkPayloadBytes` |
| Max chunks | 4 096 | `AELimits.maximumChunkCount` |
| Max streams | 128 | `AELimits.maximumStreamCount` |
| Max objects | 256 | `AELimits.maximumObjectCount` |
| Max seek entries | 1 000 000 | `AELimits.maximumSeekEntries` |
| Max file size | 32 GiB | `AELimits.maximumContainerFileBytes` |
| Max sample rate | 768 000 Hz | `AELimits.maximumSampleRate` |

Counts are validated against the remaining payload length before any allocation.

## 7. Versioning

- A reader accepts only major version 1.
- New optional fields must be appended to a payload and guarded by a new minor version or an
  existence flag; existing field offsets never change within v1.
- New chunk types use a new FourCC and must be non-critical for v1 readers.
- Writers must not set a feature flag unless the corresponding data was written.

## 8. Sidecar alternative

When a source must not be re-containerized (the default for lossy downloads), the metadata lives in a
`.aesidecar` JSON manifest instead of a `.ae` file. See
[`AEOptimization-Profile-v1.md`](AEOptimization-Profile-v1.md) §6 for its schema.
