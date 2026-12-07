#ifndef AE_AELC_H
#define AE_AELC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * AELC v1 — Audio Experience Lossless Codec.
 *
 * Every stage is integer-reversible: decode(encode(x)) == x for all int32 PCM payloads at
 * 16/24/32-bit. Predictions use int64 accumulators. Bitstream layout:
 *
 *   stream header (20 bytes): "AELC", version, bitDepth, channels, profile,
 *                             totalFrames u32, blockFrames u16, reserved u16, CRC-32C u32
 *   frames: sync 0xFFF8 | frameBytes u32 | frameIndex u32 | firstFrame u32 | frameFrames u32 |
 *           channels u8 | bitDepth u8 | transform u8 | reserved u8 |
 *           channel subframes... | CRC-32C u32 over the frame body
 *
 * Channel subframe: mode u8 | lsbShift u8 | order u8 | entropy u8 | partitionExp u8 |
 *                   coefficientQ u8 | sampleBits u8 | reserved u8 | payloadBytes u32 | payload.
 *
 * Transform ids: 0 independent, 1 mid/side, 2 left/side, 3 right/side, 4 lifting chain.
 * Entropy ids:   0 partitioned Golomb-Rice, 1 rANS.
 * Modes:         0 verbatim, 1 fixed polynomial predictor, 2 LPC, 3 LPC + integer NLMS.
 */

typedef enum {
    AE_AELC_PROFILE_FAST = 0,
    AE_AELC_PROFILE_BALANCED = 1,
    AE_AELC_PROFILE_ARCHIVAL = 2,
} ae_aelc_profile;

/* A safe upper bound for one encoded frame of `block_frames` at `bit_depth`. */
size_t ae_aelc_max_frame_bytes(int channels, int block_frames, int bit_depth);
/* A safe upper bound for a whole encoded stream. */
size_t ae_aelc_max_stream_bytes(int channels, int64_t frame_count, int bit_depth);

/*
 * Encodes planar int32 PCM into a complete AELC stream.
 * `out_capacity` must be at least `ae_aelc_max_stream_bytes`. Returns 0 on success.
 */
int ae_aelc_encode(const int32_t *const *planes,
                   int channels,
                   int64_t frame_count,
                   int bit_depth,
                   int profile,
                   uint8_t *out,
                   size_t out_capacity,
                   size_t *out_size);

/* Result codes for the encoder and decoder. */
#define AE_AELC_OK 0
#define AE_AELC_ERR_INVALID (-1)
#define AE_AELC_ERR_TRUNCATED (-2)
#define AE_AELC_ERR_CORRUPT (-3)
#define AE_AELC_ERR_UNSUPPORTED (-4)
#define AE_AELC_ERR_NO_MEMORY (-5)
#define AE_AELC_ERR_STATE (-6)

/* One-shot decode. `capacity_frames` bounds writes into `out_planes`. */
int ae_aelc_decode(const uint8_t *data,
                   size_t size,
                   int32_t *const *out_planes,
                   int channels,
                   int64_t capacity_frames,
                   int64_t *out_frames);

typedef struct ae_aelc_decoder ae_aelc_decoder;

ae_aelc_decoder *ae_aelc_decoder_create(void);
void ae_aelc_decoder_destroy(ae_aelc_decoder *decoder);
/* Appends encoded bytes and decodes every complete frame. */
int ae_aelc_decoder_feed(ae_aelc_decoder *decoder, const uint8_t *data, size_t size);
/* Reads stream metadata after the header has been parsed. */
int ae_aelc_decoder_info(ae_aelc_decoder *decoder,
                         int *channels,
                         int *bit_depth,
                         int64_t *total_frames);
int64_t ae_aelc_decoder_frames_available(const ae_aelc_decoder *decoder);
/* Copies up to `request_frames` decoded samples into the provided planes. */
int64_t ae_aelc_decoder_read(ae_aelc_decoder *decoder,
                             int32_t *const *planes,
                             int64_t request_frames);
/* Sample-accurate seek. Requires the complete stream to have been fed. */
int ae_aelc_decoder_seek(ae_aelc_decoder *decoder, int64_t frame);
void ae_aelc_decoder_reset(ae_aelc_decoder *decoder);
const char *ae_aelc_decoder_last_error(const ae_aelc_decoder *decoder);

/* Parses a stream header without decoding audio. */
int ae_aelc_inspect(const uint8_t *data,
                    size_t size,
                    int *channels,
                    int *bit_depth,
                    int64_t *total_frames,
                    int *profile,
                    uint32_t *stream_crc);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* AE_AELC_H */
