// RecommendationNative.h — C11 numerical and audio-analysis kernels for
// RecommendationKit.
//
// Pure computation only: no file I/O, no networking, no globals holding
// user data, no dependency on OpenTuneCore. Every input is a plain buffer
// of numbers produced locally by the Swift layer; the kernels never see a
// song title, an identifier or a listening history.
//
// Every function validates its inputs and returns an error code (or 0.0
// similarity) for invalid buffers — never garbage, never a crash. All
// operations are deterministic: no randomness, no clock, no I/O.

#ifndef RECOMMENDATION_NATIVE_H
#define RECOMMENDATION_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    RK_OK = 0,
    RK_ERR_NULL = 1,        // A required buffer pointer was NULL.
    RK_ERR_EMPTY = 2,       // A required buffer had count == 0.
    RK_ERR_INVALID = 3,      // NaN, infinite or out-of-range input.
    RK_ERR_TOO_LARGE = 4,    // Input exceeded the documented bound.
    RK_ERR_INSUFFICIENT = 5, // Input was too short for the requested analysis.
    RK_ERR_NO_ESTIMATE = 6,  // The analysis ran but produced no reliable value.
    RK_ERR_ALLOC = 7         // A working allocation failed.
} RKStatus;

// Extracted acoustic characteristics. Fields that cannot be measured for
// a given buffer keep their neutral value (0) and `analyzed_frames`
// reports how many samples were actually analysed (never fabricated).
//
// Spectral fields come from `RK_MAX_WINDOWS` Hann-windowed frames and a
// 128-bin DFT (0 ... sample_rate/4 when the input is a full 512-sample
// frame at that rate). `spectral_flux` is the mean positive frame-to-
// frame change of the *normalised* magnitude spectrum, so it is bounded
// to 0 ... 1; it no longer scales with absolute signal level.
typedef struct {
    double rms;                  // Root mean square amplitude (0 when empty).
    double zero_crossing_rate;   // 0 ... 1.
    double spectral_centroid_hz; // 0 when no spectrum was computable.
    double spectral_rolloff_hz;  // 85% energy rolloff.
    double spectral_flux;        // 0 ... 1, mean normalised positive change.
    double tempo_bpm;            // 0 when the tempo is not estimable.
    double crest_factor_db;     // Peak-to-RMS ratio in dB (0 when empty).
    int32_t analyzed_frames;     // Number of samples actually analysed.
} RKAudioFeatures;

// Dot product of two equal-length vectors. Returns 0 for NULL/empty.
double rk_dot_product(const double *a, const double *b, size_t count);

// Cosine similarity in [-1, 1]. Returns 0 when either vector has zero
// norm (an undefined similarity is never reported as 1).
double rk_cosine_similarity(const double *a, const double *b, size_t count);

// Converts `values` into a unit vector in place. A zero vector stays
// zero (RK_OK). Rejects non-finite values with RK_ERR_INVALID; an
// overflowed squared magnitude is caught before the scale is applied.
int32_t rk_l2_normalize(double *values, size_t count);

// Numerically stable softmax with a positive temperature. `out` may not
// alias `scores`. Probabilities sum to 1. Rejects more than
// RK_SOFTMAX_MAX_COUNT inputs with RK_ERR_TOO_LARGE.
int32_t rk_softmax(const double *scores, size_t count, double temperature, double *out);

// Analyses mono float PCM in [-1, 1]. Uses up to RK_MAX_WINDOWS windows
// of RK_WINDOW samples (Hann-windowed DFT, 128 bins) for the spectral
// features. `sample_rate` must be finite and > 0.
//
// Returns RK_ERR_INSUFFICIENT when the buffer is shorter than one
// RK_WINDOW frame: the fields that are still measurable (RMS, zero
// crossings, crest factor, analysed frame count) are filled in and the
// spectral/tempo fields keep their neutral 0, so a partial analysis is
// never reported as RK_OK.
RKStatus rk_analyse_audio(const float *samples, size_t frame_count, double sample_rate, RKAudioFeatures *out);

// Estimates tempo in BPM from the onset envelope of up to
// RK_TEMPO_MAX_ANALYSIS_SECONDS of audio (autocorrelation over lags of
// 0.3 ... 1.5 s). The onset hop is derived from the buffer length, so
// the lag search always spans the full 0.3 ... 1.5 s range at every
// supported sample rate.
//
// Writes 0.0 and returns RK_ERR_INSUFFICIENT for a buffer shorter than
// RK_WINDOW frames, or RK_ERR_NO_ESTIMATE when no lag produced a
// positive onset correlation (for example a silent track), instead of
// returning RK_OK with an unusable 0.
RKStatus rk_estimate_tempo(const float *samples, size_t frame_count, double sample_rate, double *bpm_out);

#ifdef __cplusplus
}
#endif

#endif // RECOMMENDATION_NATIVE_H
