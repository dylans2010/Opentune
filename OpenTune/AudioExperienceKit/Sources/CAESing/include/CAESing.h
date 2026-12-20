#ifndef CAESING_H
#define CAESING_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct caes_ring caes_ring;

caes_ring *caes_ring_create(uint32_t capacity_frames, uint32_t channels);
void caes_ring_destroy(caes_ring *ring);
void caes_ring_reset(caes_ring *ring);
uint32_t caes_ring_write_planar2(caes_ring *ring, const float *ch0, const float *ch1, uint32_t frames);
uint32_t caes_ring_write_planar4(caes_ring *ring, const float *ch0, const float *ch1, const float *ch2, const float *ch3, uint32_t frames);
uint64_t caes_ring_write_count(const caes_ring *ring);
uint64_t caes_ring_read_count(const caes_ring *ring);
uint32_t caes_ring_available(const caes_ring *ring);
uint32_t caes_ring_discard(caes_ring *ring, uint32_t frames);

typedef struct caes_render caes_render;

caes_render *caes_render_create(caes_ring *original, caes_ring *processed, uint32_t sample_rate);
void caes_render_destroy(caes_render *render);
void caes_render_reset(caes_render *render);
void caes_render_set_gain(caes_render *render, float target_gain);
void caes_render_set_crossfade_ms(caes_render *render, float milliseconds);
void caes_render_process(caes_render *render, float *out_left, float *out_right, uint32_t frames);
uint64_t caes_render_rendered_frames(const caes_render *render);
uint64_t caes_render_processed_frames(const caes_render *render);
uint32_t caes_render_underruns(const caes_render *render);
void caes_render_reset_underruns(caes_render *render);
bool caes_render_is_processed_active(const caes_render *render);

#ifdef __cplusplus
}
#endif

#endif
