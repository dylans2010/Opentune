#ifndef RECOMMENDATION_NATIVE_H
#define RECOMMENDATION_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    RK_OK = 0,
    RK_ERR_NULL = 1,
    RK_ERR_EMPTY = 2,
    RK_ERR_INVALID = 3,
    RK_ERR_TOO_LARGE = 4,
    RK_ERR_INSUFFICIENT = 5,
    RK_ERR_NO_ESTIMATE = 6,
    RK_ERR_ALLOC = 7
} RKStatus;

typedef struct {
    double rms;
    double zero_crossing_rate;
    double spectral_centroid_hz;
    double spectral_rolloff_hz;
    double spectral_flux;
    double tempo_bpm;
    double crest_factor_db;
    int32_t analyzed_frames;
} RKAudioFeatures;

double rk_cosine_similarity(const double *a, const double *b, size_t count);

int32_t rk_l2_normalize(double *values, size_t count);

RKStatus rk_analyse_audio(const float *samples, size_t frame_count, double sample_rate, RKAudioFeatures *out);

RKStatus rk_estimate_tempo(const float *samples, size_t frame_count, double sample_rate, double *bpm_out);

#ifdef __cplusplus
}
#endif

#endif
