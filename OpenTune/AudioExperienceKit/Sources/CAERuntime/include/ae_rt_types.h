#ifndef AE_RT_TYPES_H
#define AE_RT_TYPES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AE_CACHE_LINE 64
#define AE_RT_OK 0
#define AE_RT_INVALID (-1)
#define AE_RT_RANGE (-2)
#define AE_RT_ALLOC (-3)
#define AE_RT_STATE (-4)
#define AE_RT_FULL (-5)

typedef struct {
    float *const *channels;
    int32_t channel_count;
    int32_t frame_count;
} ae_audio_buffer_f32;

typedef struct {
    double *const *channels;
    int32_t channel_count;
    int32_t frame_count;
} ae_audio_buffer_f64;

typedef struct {
    int64_t numerator;
    int64_t denominator;
} ae_rational;

typedef struct {
    uint64_t render_count;
    uint64_t underrun_count;
    double render_microseconds;
    double peak_render_microseconds;
    double budget_microseconds;
    int32_t active_node_count;
    int32_t quality_shed_level;
    int32_t reserved;
} ae_rt_telemetry;

#ifdef __cplusplus
}
#endif

#endif
