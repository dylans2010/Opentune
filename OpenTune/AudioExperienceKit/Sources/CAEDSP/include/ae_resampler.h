#ifndef AE_RESAMPLER_H
#define AE_RESAMPLER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ae_resampler ae_resampler;

ae_resampler *ae_resampler_create(double input_rate, double output_rate, int channels, int taps);
void ae_resampler_destroy(ae_resampler *resampler);
void ae_resampler_reset(ae_resampler *resampler);
int ae_resampler_latency(const ae_resampler *resampler);
double ae_resampler_output_rate(const ae_resampler *resampler);
int ae_resampler_process(
    ae_resampler *resampler,
    const double *const *input,
    int input_frames,
    double *const *output,
    int output_capacity
);
int64_t ae_resampler_total_output(const ae_resampler *resampler);

typedef struct ae_oversampler ae_oversampler;

ae_oversampler *ae_oversampler_create(int factor);
void ae_oversampler_destroy(ae_oversampler *oversampler);
void ae_oversampler_reset(ae_oversampler *oversampler);
int ae_oversampler_factor(const ae_oversampler *oversampler);
void ae_oversampler_process(ae_oversampler *oversampler, const double *input, double *output, int frames);

void ae_dither_tpdf(double *samples, int frames, int bits, uint64_t *rng_state);
void ae_dither_noise_shaped(double *samples, int frames, int bits, uint64_t *rng_state);

#ifdef __cplusplus
}
#endif

#endif
