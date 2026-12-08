#ifndef AE_AELC_H
#define AE_AELC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    AE_AELC_PROFILE_FAST = 0,
    AE_AELC_PROFILE_BALANCED = 1,
    AE_AELC_PROFILE_ARCHIVAL = 2,
} ae_aelc_profile;

size_t ae_aelc_max_frame_bytes(int channels, int block_frames, int bit_depth);
size_t ae_aelc_max_stream_bytes(int channels, int64_t frame_count, int bit_depth);

int ae_aelc_encode(const int32_t *const *planes,
                   int channels,
                   int64_t frame_count,
                   int bit_depth,
                   int profile,
                   uint8_t *out,
                   size_t out_capacity,
                   size_t *out_size);

#define AE_AELC_OK 0
#define AE_AELC_ERR_INVALID (-1)
#define AE_AELC_ERR_TRUNCATED (-2)
#define AE_AELC_ERR_CORRUPT (-3)
#define AE_AELC_ERR_UNSUPPORTED (-4)
#define AE_AELC_ERR_NO_MEMORY (-5)
#define AE_AELC_ERR_STATE (-6)

int ae_aelc_decode(const uint8_t *data,
                   size_t size,
                   int32_t *const *out_planes,
                   int channels,
                   int64_t capacity_frames,
                   int64_t *out_frames);

typedef struct ae_aelc_decoder ae_aelc_decoder;

ae_aelc_decoder *ae_aelc_decoder_create(void);
void ae_aelc_decoder_destroy(ae_aelc_decoder *decoder);
int ae_aelc_decoder_feed(ae_aelc_decoder *decoder, const uint8_t *data, size_t size);
int ae_aelc_decoder_info(ae_aelc_decoder *decoder,
                         int *channels,
                         int *bit_depth,
                         int64_t *total_frames);
int64_t ae_aelc_decoder_frames_available(const ae_aelc_decoder *decoder);
int64_t ae_aelc_decoder_read(ae_aelc_decoder *decoder,
                             int32_t *const *planes,
                             int64_t request_frames);
int ae_aelc_decoder_seek(ae_aelc_decoder *decoder, int64_t frame);
void ae_aelc_decoder_reset(ae_aelc_decoder *decoder);
const char *ae_aelc_decoder_last_error(const ae_aelc_decoder *decoder);

int ae_aelc_inspect(const uint8_t *data,
                    size_t size,
                    int *channels,
                    int *bit_depth,
                    int64_t *total_frames,
                    int *profile,
                    uint32_t *stream_crc);

#ifdef __cplusplus
}
#endif

#endif
