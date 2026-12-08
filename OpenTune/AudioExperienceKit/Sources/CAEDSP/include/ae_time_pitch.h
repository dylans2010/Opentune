#ifndef AE_TIME_PITCH_H
#define AE_TIME_PITCH_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ae_time_pitch ae_time_pitch;

ae_time_pitch *ae_time_pitch_create(double sample_rate, int channels);
void ae_time_pitch_destroy(ae_time_pitch *engine);
void ae_time_pitch_reset(ae_time_pitch *engine);
void ae_time_pitch_set_speed(ae_time_pitch *engine, double speed);
void ae_time_pitch_set_semitones(ae_time_pitch *engine, double semitones);
void ae_time_pitch_set_formant_preservation(ae_time_pitch *engine, int enabled);
double ae_time_pitch_speed(const ae_time_pitch *engine);
double ae_time_pitch_semitones(const ae_time_pitch *engine);

int ae_time_pitch_process(
    ae_time_pitch *engine,
    const double *const *input,
    int input_frames,
    double *const *output,
    int output_capacity
);

int ae_time_pitch_flush(
    ae_time_pitch *engine,
    double *const *output,
    int output_capacity
);

#ifdef __cplusplus
}
#endif

#endif
