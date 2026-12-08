#ifndef AE_PSYCHOACOUSTIC_H
#define AE_PSYCHOACOUSTIC_H

#ifdef __cplusplus
extern "C" {
#endif

double ae_iso226_spl_db(double frequency_hz, double phon_level);

double ae_iso226_compensation_db(double frequency_hz, double phon_level);

int ae_iso226_design_gains(
    const double *frequencies_hz,
    int count,
    double phon_level,
    double maximum_boost_db,
    double *out_db
);

typedef struct ae_crossfeed ae_crossfeed;

ae_crossfeed *ae_crossfeed_create(double sample_rate, double amount, double delay_microseconds, double cutoff_hz);
void ae_crossfeed_destroy(ae_crossfeed *crossfeed);
void ae_crossfeed_reset(ae_crossfeed *crossfeed);
void ae_crossfeed_process(
    ae_crossfeed *crossfeed,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
);

typedef struct ae_bass_enhancer ae_bass_enhancer;

ae_bass_enhancer *ae_bass_enhancer_create(double sample_rate, double amount);
void ae_bass_enhancer_destroy(ae_bass_enhancer *enhancer);
void ae_bass_enhancer_reset(ae_bass_enhancer *enhancer);
void ae_bass_enhancer_process(
    ae_bass_enhancer *enhancer,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
);

typedef struct ae_speaker_protection ae_speaker_protection;

ae_speaker_protection *ae_speaker_protection_create(double sample_rate, double cutoff_hz);
void ae_speaker_protection_destroy(ae_speaker_protection *protection);
void ae_speaker_protection_reset(ae_speaker_protection *protection);
void ae_speaker_protection_process(
    ae_speaker_protection *protection,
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
