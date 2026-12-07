# AELC v1 — Audio Experience Lossless Codec

Status: implemented · Spec version 1.0 · Last reviewed against `Sources/CAECodec` and `Sources/AECodec`

AELC is an integer-reversible codec for 16-, 24- and 32-bit planar integer PCM. Decoding an encoded
stream reproduces the original samples exactly; the round trip is asserted by
`Tests/AECodecTests`. Implementation: `Sources/CAECodec/src/ae_aelc_encoder.c`,
`ae_aelc_decoder.c`, `ae_aelc_internal.h`; Swift wrappers in `Sources/AECodec/Native/`.

All integers are little-endian. Bit-level fields are written most-significant-bit first by the
bit writer in `ae_bitstream.c`.

## 1. Stream layout

```
stream header (20 bytes)
frame 0
frame 1
…
```

### 1.1 Stream header

| Offset | Size | Field | Value |
|---:|---:|---|---|
| `0` | 4 | `magic` | `41 45 4C 43` (`AELC`) |
| `4` | 1 | `version` | `1` |
| `5` | 1 | `bitDepth` | `16`, `24` or `32` |
| `6` | 1 | `channels` | `1…128` |
| `7` | 1 | `profile` | `0` fast, `1` balanced, `2` archival |
| `8` | 4 | `totalFrames` | `u32` frame count of the whole stream |
| `12` | 2 | `blockFrames` | `4096` for fast/balanced, `8192` for archival |
| `14` | 2 | `reserved` | `0` |
| `16` | 4 | `crc32c` | CRC-32C over bytes `0…15` |

The CRC is checked before decoding. A file whose `totalFrames` exceeds `0xFFFFFFFF` cannot be
represented in v1 and is rejected.

## 2. Frame header

Every frame starts with a 22-byte fixed header.

| Offset | Size | Field | Notes |
|---:|---:|---|---|
| `0` | 2 | `sync` | `FF F8` |
| `2` | 4 | `frameBytes` | bytes from offset 6 through the frame CRC |
| `6` | 4 | `frameIndex` | zero-based frame counter |
| `10` | 4 | `firstFrame` | first sample frame covered by this frame |
| `14` | 4 | `frameFrames` | samples in this frame (≤ block size) |
| `18` | 1 | `channels` | must equal the stream header |
| `19` | 1 | `bitDepth` | must equal the stream header |
| `20` | 1 | `transform` | 0 independent, 1 mid/side, 2 left/side, 3 right/side, 4 lifting |
| `21` | 1 | `reserved` | `0` |

If `transform == 4` (lifting), the header is followed by `channels − 1` × `i16` lifting weights,
before the first channel subframe. Transformed channels may use one extra residual bit for the
side/difference signal (`+1` bit for mid/side, left/side and right/side; `+4` bits for the lifting
chain).

Frame sizes vary. A frame is split into sub-blocks below `blockFrames` when the encoder detects a
transient: `1024` samples when one 256-sample bucket's summed absolute first difference exceeds six
times the average, `2048` when it exceeds three times, otherwise the full block.

After the last subframe, a `u32` CRC-32C covers every frame byte from offset 0 up to (not including)
the CRC itself.

## 3. Channel subframe

Each channel is coded as one subframe with a 12-byte header.

| Offset | Size | Field | Notes |
|---:|---:|---|---|
| `0` | 1 | `mode` | 0 verbatim, 1 fixed polynomial, 2 LPC, 3 LPC + integer NLMS |
| `1` | 1 | `lsbShift` | samples shifted right before prediction |
| `2` | 1 | `order` | predictor order |
| `3` | 1 | `entropy` | 0 partitioned Golomb–Rice, 1 rANS |
| `4` | 1 | `partitionExp` | Rice partition exponent |
| `5` | 1 | `coefficientQ` | `12` for LPC modes, `0` otherwise |
| `6` | 1 | `sampleBits` | residual width |
| `7` | 1 | `reserved` | `0` |
| `8` | 4 | `payloadBytes` | payload length |
| `12` | *n* | payload | see §3.1 |

### 3.1 Payload

- **Verbatim (`mode 0`).** Bit-packed samples, `sampleBits` per sample, MSB first, zero-padded to a
  byte boundary.
- **Fixed polynomial (`mode 1`).** Residuals only; no coefficient table.
- **LPC (`mode 2`)** and **LPC + NLMS (`mode 3`).** The payload begins with `order` × `i16`
  coefficients in Q12 (fixed-point with 12 fractional bits), then the entropy-coded residual stream.
  The NLMS stage is only attempted for `profile == archival`; when it lowers the payload size the
  coefficients stored are the NLMS-adapted ones and `mode` is `3`.

The decoder applies the inverse shift, inverse transform and inverse prediction in that order.

## 4. Profiles

| Profile | Value | Block | Predictor orders tried | Entropy backends |
|---|---:|---:|---|---|
| Fast | 0 | 4096 | 2, 8 | Rice (`exp` ∈ {2, 4, 6}) |
| Balanced | 1 | 4096 | 2, 8, 16 | Rice (`exp` ∈ {0, 2, 4, 6}) |
| Archival | 2 | 8192 | 2, 4, 8, 16, 24, 32 | Rice and rANS, plus NLMS stage |

Predictor order is capped at `AELimits.maximumLPCOrder` = 32. The encoder tries every listed order,
every entropy choice and every Rice partition exponent, and keeps the smallest payload for each
channel.

## 5. Residual mapping and entropy coding

### 5.1 Zig-zag mapping

Signed residuals map to unsigned integers before entropy coding:

```
mapped = (residual << 1) XOR (residual >> 63)        // arithmetic shift
```

This is the standard zig-zag transform; the decoder inverts it exactly.

### 5.2 Partitioned Golomb–Rice

The Rice payload starts with one byte containing `partitionExp`. The exponent is clamped to `0…6`,
so the residual block is split into `2^partitionExp` partitions (at most 64, bounded by the sample
count). Each partition is written as:

```
6 bits   k                     // 0…40, or 63 = escape
per sample:
  unary  mapped >> k           // k == 63: write the full 64-bit mapped value instead
  k bits mapped & ((1<<k)-1)
```

Unary is written as `quotient` zero bits followed by a one bit. If `k == 63`, each sample is stored
as 64 raw bits after the 6-bit escape code. The writer aligns to a byte boundary at the end.

### 5.3 rANS

Archival profile only, and only when the residual count is at least 1024. The encoder builds an
adaptive frequency table over the zig-zag symbols, escapes rare symbols, and keeps rANS only if it
produces a strictly smaller payload than the best Rice candidate. A `4`-byte final state is written
into the payload; the decoder reads it when `entropy == 1`.

## 6. Stereo and multichannel transforms

For two channels the encoder compares independent coding against:

| Id | Transform | Side signal |
|---:|---|---|
| 1 | Mid/side | `side = L − R`, `mid = R + (side >> 1)` |
| 2 | Left/side | left kept, right replaced by `side = L − R` |
| 3 | Right/side | right kept, left replaced by `side` |

The transform with the smallest total absolute energy is chosen per frame. For more than two channels
the lifting chain (id 4) predicts each channel from the previous one with an `i16` weight and codes
the difference.

## 7. Streaming decode

`ae_aelc_decoder_feed` accepts arbitrary byte chunks, buffers partial frames and decodes each complete
frame. `ae_aelc_decoder_read` returns decoded planar samples; `ae_aelc_decoder_seek` performs a
sample-accurate seek once the full stream has been fed. `ae_aelc_inspect` parses only the 20-byte
header and reports channels, bit depth, total frames, profile and stream CRC.

## 8. Error handling

| Code | Meaning |
|---:|---|
| `0` | success |
| `-1` | invalid argument |
| `-2` | truncated bitstream |
| `-3` | corrupt bitstream (CRC or structure) |
| `-4` | unsupported PCM width |
| `-5` | out of memory |
| `-6` | invalid state |

Swift maps these to `AEError` cases in `AELCStatus.throwIfNeeded`.

## 9. Versioning

Version 1 is frozen. A future version must change the stream magic or the `version` byte; it may not
reinterpret v1 fields. The stream CRC and per-frame CRC are both mandatory in v1.
