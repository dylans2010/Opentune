#include "RecommendationNative/RecommendationNative.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define RK_WINDOW 512
#define RK_BINS 64
#define RK_MAX_WINDOWS 16
#define RK_TEMPO_MAX_FRAMES 8192

static int rk_finite(double value) {
    return isfinite(value) != 0;
}

double rk_dot_product(const double *a, const double *b, size_t count) {
    if (a == NULL || b == NULL || count == 0) return 0.0;
    double sum = 0.0;
    for (size_t i = 0; i < count; i++) sum += a[i] * b[i];
    return sum;
}

double rk_cosine_similarity(const double *a, const double *b, size_t count) {
    if (a == NULL || b == NULL || count == 0) return 0.0;
    double dot = 0.0;
    double norm_a = 0.0;
    double norm_b = 0.0;
    for (size_t i = 0; i < count; i++) {
        if (!rk_finite(a[i]) || !rk_finite(b[i])) return 0.0;
        dot += a[i] * b[i];
        norm_a += a[i] * a[i];
        norm_b += b[i] * b[i];
    }
    if (norm_a <= 0.0 || norm_b <= 0.0) return 0.0;
    double value = dot / (sqrt(norm_a) * sqrt(norm_b));
    if (value > 1.0) value = 1.0;
    if (value < -1.0) value = -1.0;
    return value;
}

int32_t rk_l2_normalize(double *values, size_t count) {
    if (values == NULL) return RK_ERR_NULL;
    if (count == 0) return RK_ERR_EMPTY;
    double sum = 0.0;
    for (size_t i = 0; i < count; i++) {
        if (!rk_finite(values[i])) return RK_ERR_INVALID;
        sum += values[i] * values[i];
    }
    if (sum <= 0.0) return RK_OK;
    double inverse = 1.0 / sqrt(sum);
    for (size_t i = 0; i < count; i++) values[i] *= inverse;
    return RK_OK;
}

int32_t rk_softmax(const double *scores, size_t count, double temperature, double *out) {
    if (scores == NULL || out == NULL) return RK_ERR_NULL;
    if (count == 0) return RK_ERR_EMPTY;
    if (!rk_finite(temperature) || temperature <= 0.0) return RK_ERR_INVALID;
    double max = scores[0];
    for (size_t i = 0; i < count; i++) {
        if (!rk_finite(scores[i])) return RK_ERR_INVALID;
        if (scores[i] > max) max = scores[i];
    }
    double sum = 0.0;
    for (size_t i = 0; i < count; i++) {
        double value = exp((scores[i] - max) / temperature);
        out[i] = value;
        sum += value;
    }
    if (!(sum > 0.0) || !rk_finite(sum)) return RK_ERR_INVALID;
    for (size_t i = 0; i < count; i++) out[i] /= sum;
    return RK_OK;
}

// Hann-windowed DFT magnitude for RK_BINS bins of one RK_WINDOW frame.
static void rk_spectrum(const float *frame, double *magnitude) {
    const double two_pi = 2.0 * 3.14159265358979323846;
    for (int k = 0; k < RK_BINS; k++) {
        double real = 0.0;
        double imaginary = 0.0;
        for (int n = 0; n < RK_WINDOW; n++) {
            double hann = 0.5 - 0.5 * cos(two_pi * n / (RK_WINDOW - 1));
            double sample = (double)frame[n] * hann;
            double phase = -two_pi * (double)k * (double)n / (double)RK_WINDOW;
            real += sample * cos(phase);
            imaginary += sample * sin(phase);
        }
        magnitude[k] = sqrt(real * real + imaginary * imaginary);
    }
}

RKStatus rk_analyse_audio(const float *samples, size_t frame_count, double sample_rate, RKAudioFeatures *out) {
    if (samples == NULL || out == NULL) return RK_ERR_NULL;
    if (frame_count == 0) return RK_ERR_EMPTY;
    if (!rk_finite(sample_rate) || sample_rate <= 0.0) return RK_ERR_INVALID;

    memset(out, 0, sizeof(*out));

    double sum_squares = 0.0;
    double peak = 0.0;
    size_t crossings = 0;
    int previous_sign = samples[0] >= 0.0f ? 1 : -1;
    for (size_t i = 0; i < frame_count; i++) {
        double sample = (double)samples[i];
        if (!rk_finite(sample) || sample < -4.0 || sample > 4.0) return RK_ERR_INVALID;
        sum_squares += sample * sample;
        if (fabs(sample) > peak) peak = fabs(sample);
        int sign = sample >= 0.0 ? 1 : -1;
        if (sign != previous_sign) crossings += 1;
        previous_sign = sign;
    }
    out->rms = sqrt(sum_squares / (double)frame_count);
    out->zero_crossing_rate = frame_count > 1 ? (double)crossings / (double)(frame_count - 1) : 0.0;
    out->dynamic_range = out->rms > 0.0 && peak > 0.0 ? 20.0 * log10(peak / out->rms) : 0.0;
    out->analyzed_frames = (int32_t)(frame_count > (size_t)INT32_MAX ? INT32_MAX : frame_count);

    size_t available_windows = frame_count / RK_WINDOW;
    if (available_windows == 0) {
        out->tempo_bpm = 0.0;
        return RK_OK;
    }
    size_t windows = available_windows < RK_MAX_WINDOWS ? available_windows : RK_MAX_WINDOWS;
    size_t hop = (frame_count - RK_WINDOW) / (windows > 1 ? windows - 1 : 1);

    double previous[RK_BINS];
    memset(previous, 0, sizeof(previous));
    double centroid_weighted = 0.0;
    double centroid_total = 0.0;
    double rolloff_total = 0.0;
    double flux_total = 0.0;
    double bin_hz = sample_rate / (double)RK_WINDOW;

    for (size_t w = 0; w < windows; w++) {
        const float *frame = samples + w * hop;
        double magnitude[RK_BINS];
        rk_spectrum(frame, magnitude);
        double frame_total = 0.0;
        for (int k = 0; k < RK_BINS; k++) {
            frame_total += magnitude[k];
            centroid_weighted += magnitude[k] * ((double)k * bin_hz);
        }
        centroid_total += frame_total;

        double cumulative = 0.0;
        double threshold = frame_total * 0.85;
        for (int k = 0; k < RK_BINS; k++) {
            cumulative += magnitude[k];
            if (cumulative >= threshold) {
                rolloff_total += (double)k * bin_hz;
                break;
            }
        }
        if (w > 0) {
            for (int k = 0; k < RK_BINS; k++) {
                double delta = magnitude[k] - previous[k];
                if (delta > 0.0) flux_total += delta;
            }
        }
        memcpy(previous, magnitude, sizeof(magnitude));
    }

    if (centroid_total > 0.0) out->spectral_centroid_hz = centroid_weighted / centroid_total;
    out->spectral_rolloff_hz = rolloff_total / (double)windows;
    out->spectral_flux = windows > 1 ? flux_total / (double)(windows - 1) : 0.0;

    double bpm = 0.0;
    if (rk_estimate_tempo(samples, frame_count, sample_rate, &bpm) == RK_OK) out->tempo_bpm = bpm;
    return RK_OK;
}

RKStatus rk_estimate_tempo(const float *samples, size_t frame_count, double sample_rate, double *bpm_out) {
    if (samples == NULL || bpm_out == NULL) return RK_ERR_NULL;
    *bpm_out = 0.0;
    if (frame_count < 4096) return RK_ERR_EMPTY;
    if (!rk_finite(sample_rate) || sample_rate <= 0.0) return RK_ERR_INVALID;

    size_t analysed = frame_count < (size_t)RK_TEMPO_MAX_FRAMES ? frame_count : (size_t)RK_TEMPO_MAX_FRAMES;
    const size_t hop = 1024;
    size_t hop_count = analysed / hop;
    if (hop_count < 8) return RK_ERR_EMPTY;

    double previous_energy = 0.0;
    double envelope[8];
    size_t envelope_count = 0;
    double *onset = (double *)malloc(hop_count * sizeof(double));
    if (onset == NULL) return RK_ERR_INVALID;

    for (size_t i = 0; i < hop_count; i++) {
        double energy = 0.0;
        for (size_t j = 0; j < hop; j++) {
            double sample = (double)samples[i * hop + j];
            if (!rk_finite(sample)) {
                free(onset);
                return RK_ERR_INVALID;
            }
            energy += sample * sample;
        }
        energy = sqrt(energy / (double)hop);
        double value = energy - previous_energy;
        onset[i] = value > 0.0 ? value : 0.0;
        previous_energy = energy;
    }

    double hop_seconds = (double)hop / sample_rate;
    size_t min_lag = (size_t)ceil(0.30 / hop_seconds);
    size_t max_lag = (size_t)floor(1.50 / hop_seconds);
    if (max_lag >= hop_count) max_lag = hop_count - 1;
    if (min_lag < 1) min_lag = 1;
    if (max_lag > min_lag) {
        double best = -1.0;
        size_t best_lag = 0;
        for (size_t lag = min_lag; lag <= max_lag; lag++) {
            double correlation = 0.0;
            for (size_t i = 0; i + lag < hop_count; i++) correlation += onset[i] * onset[i + lag];
            correlation /= (double)(hop_count - lag);
            if (correlation > best) {
                best = correlation;
                best_lag = lag;
            }
        }
        if (best > 0.0 && best_lag > 0) {
            double seconds = (double)best_lag * hop_seconds;
            if (seconds > 0.0) {
                double bpm = 60.0 / seconds;
                while (bpm > 200.0) bpm /= 2.0;
                while (bpm < 50.0) bpm *= 2.0;
                if (bpm >= 50.0 && bpm <= 200.0) *bpm_out = bpm;
            }
        }
    }
    (void)envelope_count;
    (void)envelope;
    free(onset);
    return RK_OK;
}
