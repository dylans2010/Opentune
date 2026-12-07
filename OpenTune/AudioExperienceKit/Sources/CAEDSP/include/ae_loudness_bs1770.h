#ifndef AE_LOUDNESS_BS1770_H
#define AE_LOUDNESS_BS1770_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Results of an ITU-R BS.1770-5 / EBU R128 measurement. Unmeasured fields are NAN.
typedef struct {
    double integrated_lufs;
    double loudness_range_lu;
    double true_peak_dbtp;
    double sample_peak_dbfs;
    double momentary_max_lufs;
    double short_term_max_lufs;
    int64_t gated_block_count;
    int64_t total_block_count;
    int channel_count;
} ae_loudness_result;

/// Streaming loudness meter. All memory is allocated in `create`.
typedef struct ae_loudness_meter ae_loudness_meter;

ae_loudness_meter *ae_loudness_meter_create(int channel_count, double sample_rate);
void ae_loudness_meter_destroy(ae_loudness_meter *meter);
/// Processes planar double samples. No allocation after creation.
void ae_loudness_meter_process(ae_loudness_meter *meter, const double *const *channels, int frames);
/// Computes the final gated measurement. Returns 0 on success.
int ae_loudness_meter_finalize(ae_loudness_meter *meter, ae_loudness_result *out);
void ae_loudness_meter_reset(ae_loudness_meter *meter);

/// One-shot analysis with the same semantics as the meter.
int ae_loudness_analyze(
    const double *const *channels,
    int channel_count,
    int64_t frames,
    double sample_rate,
    ae_loudness_result *out
);

/// 4x-oversampled true peak in dBTP for the supplied buffers.
double ae_loudness_true_peak_db(const double *const *channels, int channel_count, int64_t frames);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_LOUDNESS_BS1770_H
