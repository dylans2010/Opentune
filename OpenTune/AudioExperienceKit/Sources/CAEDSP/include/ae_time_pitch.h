#ifndef AE_TIME_PITCH_H
#define AE_TIME_PITCH_H

#ifdef __cplusplus
extern "C" {
#endif

/// Time-domain pitch/time engine based on WSOLA followed by a resampling pitch shift.
///
/// The implementation buffers input and renders on `flush`; callers that need continuous output
/// should feed roughly one second at a time and drain the returned frames.
typedef struct ae_time_pitch ae_time_pitch;

ae_time_pitch *ae_time_pitch_create(double sample_rate, int channels);
void ae_time_pitch_destroy(ae_time_pitch *engine);
void ae_time_pitch_reset(ae_time_pitch *engine);
/// 0.5 ... 2.0 playback speed. 1.0 leaves duration unchanged.
void ae_time_pitch_set_speed(ae_time_pitch *engine, double speed);
/// -12 ... +12 semitones. Formants follow the shift; the preservation flag is reserved for the
/// spectral-envelope path and does not change the WSOLA core today.
void ae_time_pitch_set_semitones(ae_time_pitch *engine, double semitones);
void ae_time_pitch_set_formant_preservation(ae_time_pitch *engine, int enabled);
double ae_time_pitch_speed(const ae_time_pitch *engine);
double ae_time_pitch_semitones(const ae_time_pitch *engine);

/// Appends input to the internal buffer. Returns the number of input frames accepted.
int ae_time_pitch_process(
    ae_time_pitch *engine,
    const double *const *input,
    int input_frames,
    double *const *output,
    int output_capacity
);

/// Renders everything buffered so far and writes up to `output_capacity` frames per channel.
/// Returns the number of frames written.
int ae_time_pitch_flush(
    ae_time_pitch *engine,
    double *const *output,
    int output_capacity
);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_TIME_PITCH_H
