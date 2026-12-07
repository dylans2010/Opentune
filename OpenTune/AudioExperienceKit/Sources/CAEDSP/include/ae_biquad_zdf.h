#ifndef AE_BIQUAD_ZDF_H
#define AE_BIQUAD_ZDF_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Second-order filter topologies. Values are stable on the wire and in presets.
typedef int32_t ae_filter_type;
#define AE_FILTER_PEAKING 0
#define AE_FILTER_LOW_SHELF 1
#define AE_FILTER_HIGH_SHELF 2
#define AE_FILTER_LOW_PASS 3
#define AE_FILTER_HIGH_PASS 4
#define AE_FILTER_NOTCH 5
#define AE_FILTER_ALL_PASS 6
#define AE_FILTER_TILT_SHELF 7

/// Normalized biquad coefficients (a0 has been divided out).
typedef struct {
    double b0;
    double b1;
    double b2;
    double a1;
    double a2;
} ae_biquad_coeffs;

/// Designs one section. `slope` is in dB/octave for shelves (ignored otherwise).
/// Returns 0 on success, negative on invalid parameters.
int ae_biquad_design(
    ae_filter_type type,
    double sample_rate,
    double frequency,
    double gain_db,
    double q,
    double slope_db_per_octave,
    ae_biquad_coeffs *out
);

/// Designs a Butterworth low/high-pass of `order` (2, 4, 6, 8, 12) split into biquads.
/// Writes up to `capacity` sections and returns the number written, or a negative error.
int ae_biquad_design_butterworth(
    int high_pass,
    double sample_rate,
    double frequency,
    int order,
    ae_biquad_coeffs *out,
    int capacity
);

/// Signed magnitude in dB of a section at `frequency`.
double ae_biquad_magnitude_db(const ae_biquad_coeffs *coeffs, double frequency, double sample_rate);

// ── Direct form II transposed ────────────────────────────────────────────────

/// Processes one channel. `z1`/`z2` hold the filter state across calls.
void ae_biquad_process(
    const ae_biquad_coeffs *coeffs,
    double *z1,
    double *z2,
    const double *input,
    double *output,
    int frames
);

// ── Cascade ─────────────────────────────────────────────────────────────────

typedef struct ae_biquad_cascade ae_biquad_cascade;

ae_biquad_cascade *ae_biquad_cascade_create(int maximum_stages);
void ae_biquad_cascade_destroy(ae_biquad_cascade *cascade);

/// Replaces the active sections. Returns the number accepted.
int ae_biquad_cascade_set_sections(ae_biquad_cascade *cascade, const ae_biquad_coeffs *sections, int count);
int ae_biquad_cascade_section_count(const ae_biquad_cascade *cascade);

/// Designs and installs a filter. For low/high-pass `order` selects the Butterworth order.
/// Returns the number of sections installed, or negative on failure.
int ae_biquad_cascade_design(
    ae_biquad_cascade *cascade,
    ae_filter_type type,
    double sample_rate,
    double frequency,
    double gain_db,
    double q,
    double slope_db_per_octave,
    int order
);

void ae_biquad_cascade_reset(ae_biquad_cascade *cascade);
void ae_biquad_cascade_process(ae_biquad_cascade *cascade, const double *input, double *output, int frames);
void ae_biquad_cascade_process_stereo(
    ae_biquad_cascade *cascade,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
);

// ── Linkwitz-Riley crossovers ───────────────────────────────────────────────

typedef struct ae_lr_crossover ae_lr_crossover;

/// `order` is 4 or 8. Both bands are phase-coherent LR filters of that order.
ae_lr_crossover *ae_lr_crossover_create(int order, double sample_rate, double frequency);
void ae_lr_crossover_destroy(ae_lr_crossover *crossover);
void ae_lr_crossover_reset(ae_lr_crossover *crossover);
int ae_lr_crossover_order(const ae_lr_crossover *crossover);
int ae_lr_crossover_latency(const ae_lr_crossover *crossover);
void ae_lr_crossover_process_stereo(
    ae_lr_crossover *crossover,
    const double *left_in,
    const double *right_in,
    double *low_left,
    double *low_right,
    double *high_left,
    double *high_right,
    int frames
);

typedef struct ae_lr_crossover_4band ae_lr_crossover_4band;

/// Splits into low / low-mid / high-mid / high using a Linkwitz-Riley tree.
ae_lr_crossover_4band *ae_lr_crossover_4band_create(
    int order,
    double sample_rate,
    double low_frequency,
    double mid_frequency,
    double high_frequency
);
void ae_lr_crossover_4band_destroy(ae_lr_crossover_4band *crossover);
void ae_lr_crossover_4band_reset(ae_lr_crossover_4band *crossover);
void ae_lr_crossover_4band_process(
    ae_lr_crossover_4band *crossover,
    const double *input,
    double *band0,
    double *band1,
    double *band2,
    double *band3,
    int frames
);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_BIQUAD_ZDF_H
