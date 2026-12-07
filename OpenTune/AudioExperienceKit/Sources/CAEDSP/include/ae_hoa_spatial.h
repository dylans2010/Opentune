#ifndef AE_HOA_SPATIAL_H
#define AE_HOA_SPATIAL_H

#ifdef __cplusplus
extern "C" {
#endif

/// ACN channel count for an ambisonic order (1 = 4, 2 = 9, 3 = 16).
int ae_hoa_channel_count(int order);

/// Evaluates the real SN3D/ACN spherical harmonics at a direction.
/// Azimuth 0 is front, positive to the right; elevation positive is up.
void ae_hoa_eval_sh(int order, double azimuth_deg, double elevation_deg, double *out);

/// Encodes a plane wave at (azimuth, elevation) with angular spread in degrees.
/// Spread 0 is a point source; 360 is a diffuse field.
void ae_hoa_encode(int order, double azimuth_deg, double elevation_deg, double spread_deg, double *out);

/// Same-direction encode into multiple frames (mono source).
void ae_hoa_encode_frames(
    int order,
    double azimuth_deg,
    double elevation_deg,
    double spread_deg,
    const double *mono,
    double *const *sh_frames,
    int frames
);

// ── Rotation ────────────────────────────────────────────────────────────────

typedef struct ae_hoa_rotator ae_hoa_rotator;

ae_hoa_rotator *ae_hoa_rotator_create(int order);
void ae_hoa_rotator_destroy(ae_hoa_rotator *rotator);
/// Rotates a soundfield. Yaw is around up, pitch around right, roll around forward, in degrees.
void ae_hoa_rotate(
    ae_hoa_rotator *rotator,
    double yaw_deg,
    double pitch_deg,
    double roll_deg,
    const double *coefficients,
    double *rotated
);

// ── Speaker decoding ────────────────────────────────────────────────────────

typedef struct ae_allrad_decoder ae_allrad_decoder;

/// AllRAD-style max-rE projection decoder for arbitrary speaker directions.
ae_allrad_decoder *ae_allrad_decoder_create(
    int order,
    const double *azimuths_deg,
    const double *elevations_deg,
    int speaker_count
);
void ae_allrad_decoder_destroy(ae_allrad_decoder *decoder);
int ae_allrad_speaker_count(const ae_allrad_decoder *decoder);
void ae_allrad_decode(const ae_allrad_decoder *decoder, const double *coefficients, double *speakers);
/// max-rE weight for order `degree` at total order `order`.
double ae_allrad_max_re_weight(int order, int degree);

// ── Binaural decoding ───────────────────────────────────────────────────────

typedef struct ae_hoa_binaural ae_hoa_binaural;

/// Designs binaural decoding filters from a set of measured HRIRs.
/// `hrirs` is laid out as [direction][ear][tap]; ear 0 = left, ear 1 = right.
/// `filter_taps` limits the decoder impulse response length.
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
/// Renders one block. `sh_frames` holds one plane per SH channel, each `frames` long.
void ae_hoa_binaural_render(
    ae_hoa_binaural *binaural,
    const double *const *sh_frames,
    double *left,
    double *right,
    int frames
);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_HOA_SPATIAL_H
