#ifndef AE_RESAMPLER_H
#define AE_RESAMPLER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ae_resampler ae_resampler;

/// Polyphase windowed-sinc resampler with a Kaiser window. `taps` is the filter length per phase
/// (16...256, even). The design is causal, so the reported latency is `taps / 2` input samples.
ae_resampler *ae_resampler_create(double input_rate, double output_rate, int channels, int taps);
void ae_resampler_destroy(ae_resampler *resampler);
void ae_resampler_reset(ae_resampler *resampler);
int ae_resampler_latency(const ae_resampler *resampler);
double ae_resampler_output_rate(const ae_resampler *resampler);
/// Consumes `input_frames` and writes at most `output_capacity` frames. Returns the number written.
int ae_resampler_process(
    ae_resampler *resampler,
    const double *const *input,
    int input_frames,
    double *const *output,
    int output_capacity
);
int64_t ae_resampler_total_output(const ae_resampler *resampler);

// ── Oversampling ────────────────────────────────────────────────────────────

typedef struct ae_oversampler ae_oversampler;

/// `factor` is 2, 4 or 8. Mono only; use one instance per channel.
ae_oversampler *ae_oversampler_create(int factor);
void ae_oversampler_destroy(ae_oversampler *oversampler);
void ae_oversampler_reset(ae_oversampler *oversampler);
int ae_oversampler_factor(const ae_oversampler *oversampler);
/// Reads `frames` input samples and writes `frames * factor` output samples.
void ae_oversampler_process(ae_oversampler *oversampler, const double *input, double *output, int frames);

// ── Dither ──────────────────────────────────────────────────────────────────

/// Adds triangular PDF dither appropriate for quantizing to `bits`.
void ae_dither_tpdf(double *samples, int frames, int bits, uint64_t *rng_state);
/// Adds first-order noise-shaped dither (error feedback) for `bits`.
void ae_dither_noise_shaped(double *samples, int frames, int bits, uint64_t *rng_state);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_RESAMPLER_H
