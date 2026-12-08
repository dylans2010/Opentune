#ifndef AE_BIQUAD_ZDF_H
#define AE_BIQUAD_ZDF_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int32_t ae_filter_type;
#define AE_FILTER_PEAKING 0
#define AE_FILTER_LOW_SHELF 1
#define AE_FILTER_HIGH_SHELF 2
#define AE_FILTER_LOW_PASS 3
#define AE_FILTER_HIGH_PASS 4
#define AE_FILTER_NOTCH 5
#define AE_FILTER_ALL_PASS 6
#define AE_FILTER_TILT_SHELF 7

typedef struct {
    double b0;
    double b1;
    double b2;
    double a1;
    double a2;
} ae_biquad_coeffs;

int ae_biquad_design(
    ae_filter_type type,
    double sample_rate,
    double frequency,
    double gain_db,
    double q,
    double slope_db_per_octave,
    ae_biquad_coeffs *out
);

int ae_biquad_design_butterworth(
    int high_pass,
    double sample_rate,
    double frequency,
    int order,
    ae_biquad_coeffs *out,
    int capacity
);

double ae_biquad_magnitude_db(const ae_biquad_coeffs *coeffs, double frequency, double sample_rate);

void ae_biquad_process(
    const ae_biquad_coeffs *coeffs,
    double *z1,
    double *z2,
    const double *input,
    double *output,
    int frames
);

typedef struct ae_biquad_cascade ae_biquad_cascade;

ae_biquad_cascade *ae_biquad_cascade_create(int maximum_stages);
void ae_biquad_cascade_destroy(ae_biquad_cascade *cascade);

int ae_biquad_cascade_set_sections(ae_biquad_cascade *cascade, const ae_biquad_coeffs *sections, int count);
int ae_biquad_cascade_section_count(const ae_biquad_cascade *cascade);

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

typedef struct ae_lr_crossover ae_lr_crossover;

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
}
#endif

#endif
