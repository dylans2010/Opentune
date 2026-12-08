#ifndef AE_HOA_SPATIAL_H
#define AE_HOA_SPATIAL_H

#ifdef __cplusplus
extern "C" {
#endif

int ae_hoa_channel_count(int order);

void ae_hoa_eval_sh(int order, double azimuth_deg, double elevation_deg, double *out);

void ae_hoa_encode(int order, double azimuth_deg, double elevation_deg, double spread_deg, double *out);

void ae_hoa_encode_frames(
    int order,
    double azimuth_deg,
    double elevation_deg,
    double spread_deg,
    const double *mono,
    double *const *sh_frames,
    int frames
);

typedef struct ae_hoa_rotator ae_hoa_rotator;

ae_hoa_rotator *ae_hoa_rotator_create(int order);
void ae_hoa_rotator_destroy(ae_hoa_rotator *rotator);
void ae_hoa_rotate(
    ae_hoa_rotator *rotator,
    double yaw_deg,
    double pitch_deg,
    double roll_deg,
    const double *coefficients,
    double *rotated
);

typedef struct ae_allrad_decoder ae_allrad_decoder;

ae_allrad_decoder *ae_allrad_decoder_create(
    int order,
    const double *azimuths_deg,
    const double *elevations_deg,
    int speaker_count
);
void ae_allrad_decoder_destroy(ae_allrad_decoder *decoder);
int ae_allrad_speaker_count(const ae_allrad_decoder *decoder);
void ae_allrad_decode(const ae_allrad_decoder *decoder, const double *coefficients, double *speakers);
double ae_allrad_max_re_weight(int order, int degree);

typedef struct ae_hoa_binaural ae_hoa_binaural;

ae_hoa_binaural *ae_hoa_binaural_create(
    int order,
    const double *azimuths_deg,
    const double *elevations_deg,
    const double *hrirs,
    int direction_count,
    int hrir_taps,
    int filter_taps
);
void ae_hoa_binaural_destroy(ae_hoa_binaural *binaural);
void ae_hoa_binaural_reset(ae_hoa_binaural *binaural);
int ae_hoa_binaural_filter_taps(const ae_hoa_binaural *binaural);
void ae_hoa_binaural_render(
    ae_hoa_binaural *binaural,
    const double *const *sh_frames,
    double *left,
    double *right,
    int frames
);

#ifdef __cplusplus
}
#endif

#endif
