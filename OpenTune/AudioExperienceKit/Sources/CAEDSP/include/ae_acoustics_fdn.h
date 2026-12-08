#ifndef AE_ACOUSTICS_FDN_H
#define AE_ACOUSTICS_FDN_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    double delay_seconds;
    double azimuth_deg;
    double elevation_deg;
    double gain;
    int reflection_order;
} ae_early_reflection;

typedef struct ae_image_source ae_image_source;

ae_image_source *ae_image_source_create(
    double width_meters,
    double depth_meters,
    double height_meters,
    int maximum_order
);
void ae_image_source_destroy(ae_image_source *model);
int ae_image_source_generate(
    const ae_image_source *model,
    double source_x,
    double source_y,
    double source_z,
    double listener_x,
    double listener_y,
    double listener_z,
    double wall_absorption,
    ae_early_reflection *out,
    int capacity
);

typedef struct ae_fdn_reverb ae_fdn_reverb;

ae_fdn_reverb *ae_fdn_reverb_create(
    double sample_rate,
    double rt60_low,
    double rt60_mid,
    double rt60_high,
    double room_scale,
    double modulation_depth
);
void ae_fdn_reverb_destroy(ae_fdn_reverb *reverb);
void ae_fdn_reverb_reset(ae_fdn_reverb *reverb);
void ae_fdn_reverb_process(
    ae_fdn_reverb *reverb,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
);

#ifdef __cplusplus
}
#endif

#endif
