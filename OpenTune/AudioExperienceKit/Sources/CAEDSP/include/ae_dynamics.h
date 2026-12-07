#ifndef AE_DYNAMICS_H
#define AE_DYNAMICS_H

#ifdef __cplusplus
extern "C" {
#endif

// ── Compressor ──────────────────────────────────────────────────────────────

typedef struct ae_compressor ae_compressor;

ae_compressor *ae_compressor_create(
    int channels,
    double sample_rate,
    double threshold_db,
    double ratio,
    double attack_ms,
    double release_ms,
    double knee_db,
    double makeup_db
);
void ae_compressor_destroy(ae_compressor *compressor);
void ae_compressor_reset(ae_compressor *compressor);
void ae_compressor_set_parameters(
    ae_compressor *compressor,
    double threshold_db,
    double ratio,
    double attack_ms,
    double release_ms,
    double knee_db,
    double makeup_db
);
/// Stereo-linked peak compressor operating on planar double buffers.
void ae_compressor_process(
    ae_compressor *compressor,
    const double *const *input,
    double *const *output,
    int frames
);
double ae_compressor_gain_reduction_db(const ae_compressor *compressor);

// ── Limiter ─────────────────────────────────────────────────────────────────

/// Lookahead, stereo-linked true-peak limiter.
typedef struct ae_limiter ae_limiter;

ae_limiter *ae_limiter_create(
    int channels,
    double sample_rate,
    double ceiling_dbtp,
    double lookahead_ms,
    double release_ms
);
void ae_limiter_destroy(ae_limiter *limiter);
void ae_limiter_reset(ae_limiter *limiter);
void ae_limiter_set_ceiling(ae_limiter *limiter, double ceiling_dbtp);
/// Latency in samples that the limiter introduces (the lookahead).
int ae_limiter_latency_samples(const ae_limiter *limiter);
/// Processes planar double buffers. The output is delayed by `latency` samples and never exceeds
/// the configured ceiling.
void ae_limiter_process(
    ae_limiter *limiter,
    const double *const *input,
    double *const *output,
    int frames
);
double ae_limiter_gain_reduction_db(const ae_limiter *limiter);

/// 4x oversampled inter-sample peak estimate, linear amplitude.
double ae_true_peak_estimate(const double *const *channels, int channel_count, int frames);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_DYNAMICS_H
