#include "ae_dynamics.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

double dbToLinear(double db) { return std::pow(10.0, db / 20.0); }
double linearToDb(double value) { return value > 0.0 ? 20.0 * std::log10(value) : -INFINITY; }

double coefficientFor(double milliseconds, double fs) {
    if (milliseconds <= 0.0) { return 0.0; }
    return std::exp(-1.0 / (milliseconds * 0.001 * fs));
}

/// 4x oversampled peak using a short windowed-sinc interpolator.
double oversampledPeak(const double *samples, int frames) {
    constexpr int halfTaps = 10;
    constexpr int phases = 4;
    double peak = 0.0;
    for (int n = 0; n < frames; ++n) {
        peak = std::max(peak, std::abs(samples[n]));
        for (int phase = 1; phase < phases; ++phase) {
            const double fraction = static_cast<double>(phase) / phases;
            double value = 0.0;
            for (int tap = -halfTaps + 1; tap <= halfTaps; ++tap) {
                const int index = n + tap;
                if (index < 0 || index >= frames) { continue; }
                const double x = fraction - static_cast<double>(tap);
                const double sinc = std::abs(x) < 1e-12 ? 1.0 : std::sin(M_PI * x) / (M_PI * x);
                const double window = 0.5 + 0.5 * std::cos(M_PI * x / static_cast<double>(halfTaps));
                value += samples[index] * sinc * window;
            }
            peak = std::max(peak, std::abs(value));
        }
    }
    return peak;
}

} // namespace

// ── Compressor ──────────────────────────────────────────────────────────────

struct ae_compressor {
    int channels = 2;
    double fs = 48000;
    double threshold = -18;
    double ratio = 4;
    double knee = 6;
    double makeup = 0;
    double attackCoefficient = 0;
    double releaseCoefficient = 0;
    double envelope = 0;
    double gainReduction = 0;
    std::vector<double> envelopeHistory;
};

ae_compressor *ae_compressor_create(
    int channels,
    double fs,
    double threshold_db,
    double ratio,
    double attack_ms,
    double release_ms,
    double knee_db,
    double makeup_db
) {
    if (channels < 1 || channels > 64 || !(fs >= 8000.0 && fs <= 768000.0)) { return nullptr; }
    auto *compressor = new (std::nothrow) ae_compressor();
    if (compressor == nullptr) { return nullptr; }
    compressor->channels = channels;
    compressor->fs = fs;
    compressor->envelopeHistory.assign(static_cast<size_t>(channels), 0.0);
    ae_compressor_set_parameters(
        compressor, threshold_db, ratio, attack_ms, release_ms, knee_db, makeup_db);
    return compressor;
}

void ae_compressor_destroy(ae_compressor *compressor) { delete compressor; }

void ae_compressor_reset(ae_compressor *compressor) {
    if (compressor == nullptr) { return; }
    compressor->envelope = 0;
    compressor->gainReduction = 0;
    std::fill(compressor->envelopeHistory.begin(), compressor->envelopeHistory.end(), 0.0);
}

void ae_compressor_set_parameters(
    ae_compressor *compressor,
    double threshold_db,
    double ratio,
    double attack_ms,
    double release_ms,
    double knee_db,
    double makeup_db
) {
    if (compressor == nullptr) { return; }
    compressor->threshold = threshold_db;
    compressor->ratio = std::max(1.0, ratio);
    compressor->knee = std::max(0.0, knee_db);
    compressor->makeup = makeup_db;
    compressor->attackCoefficient = coefficientFor(attack_ms, compressor->fs);
    compressor->releaseCoefficient = coefficientFor(release_ms, compressor->fs);
}

void ae_compressor_process(
    ae_compressor *compressor,
    const double *const *input,
    double *const *output,
    int frames
) {
    if (compressor == nullptr || input == nullptr || output == nullptr || frames <= 0) { return; }
    const double attack = compressor->attackCoefficient;
    const double release = compressor->releaseCoefficient;
    const double threshold = compressor->threshold;
    const double knee = compressor->knee;
    const double ratio = compressor->ratio;
    const double makeupGain = dbToLinear(compressor->makeup);
    double maximumReduction = 0.0;

    for (int frame = 0; frame < frames; ++frame) {
        double peak = 0.0;
        for (int channel = 0; channel < compressor->channels; ++channel) {
            if (input[channel] != nullptr) { peak = std::max(peak, std::abs(input[channel][frame])); }
        }
        const double coefficient = peak > compressor->envelope ? attack : release;
        compressor->envelope = coefficient * compressor->envelope + (1.0 - coefficient) * peak;

        const double level = linearToDb(compressor->envelope);
        const double over = level - threshold;
        double reduction = 0.0;
        if (over > knee * 0.5) {
            reduction = over * (1.0 - 1.0 / ratio);
        } else if (over > -knee * 0.5 && knee > 0.0) {
            const double x = over + knee * 0.5;
            reduction = (1.0 - 1.0 / ratio) * x * x / (2.0 * knee);
        }
        maximumReduction = std::max(maximumReduction, reduction);
        const double gain = dbToLinear(-reduction + compressor->makeup) ;
        for (int channel = 0; channel < compressor->channels; ++channel) {
            const double sample = input[channel] != nullptr ? input[channel][frame] : 0.0;
            if (output[channel] != nullptr) { output[channel][frame] = sample * gain; }
        }
        (void)makeupGain;
    }
    compressor->gainReduction = maximumReduction;
}

double ae_compressor_gain_reduction_db(const ae_compressor *compressor) {
    return compressor == nullptr ? 0.0 : compressor->gainReduction;
}

// ── Limiter ─────────────────────────────────────────────────────────────────

struct ae_limiter {
    int channels = 2;
    double fs = 48000;
    double ceilingLinear = 0.891;
    double ceilingDB = -1.0;
    int lookahead = 144;
    double releaseCoefficient = 0.999;
    double gain = 1.0;
    double gainReductionDB = 0;
    std::vector<std::vector<double>> delay;
    std::vector<double> control;   // desired gain history, aligned with the delay line
    int writeIndex = 0;
    std::vector<double> windowScratch;
};

ae_limiter *ae_limiter_create(
    int channels,
    double fs,
    double ceiling_dbtp,
    double lookahead_ms,
    double release_ms
) {
    if (channels < 1 || channels > 64 || !(fs >= 8000.0 && fs <= 768000.0)) { return nullptr; }
    auto *limiter = new (std::nothrow) ae_limiter();
    if (limiter == nullptr) { return nullptr; }
    limiter->channels = channels;
    limiter->fs = fs;
    limiter->ceilingDB = std::min(0.0, ceiling_dbtp);
    limiter->ceilingLinear = dbToLinear(limiter->ceilingDB);
    limiter->lookahead = std::max(1, static_cast<int>(std::lround(fs * lookahead_ms * 0.001)));
    limiter->releaseCoefficient = coefficientFor(release_ms, fs);
    limiter->delay.assign(static_cast<size_t>(channels), std::vector<double>(static_cast<size_t>(limiter->lookahead), 0.0));
    limiter->control.assign(static_cast<size_t>(limiter->lookahead), 1.0);
    limiter->windowScratch.assign(static_cast<size_t>(limiter->lookahead), 0.0);
    return limiter;
}

void ae_limiter_destroy(ae_limiter *limiter) { delete limiter; }

void ae_limiter_reset(ae_limiter *limiter) {
    if (limiter == nullptr) { return; }
    for (auto &channel : limiter->delay) { std::fill(channel.begin(), channel.end(), 0.0); }
    std::fill(limiter->control.begin(), limiter->control.end(), 1.0);
    limiter->gain = 1.0;
    limiter->writeIndex = 0;
    limiter->gainReductionDB = 0;
}

void ae_limiter_set_ceiling(ae_limiter *limiter, double ceiling_dbtp) {
    if (limiter == nullptr) { return; }
    limiter->ceilingDB = std::min(0.0, ceiling_dbtp);
    limiter->ceilingLinear = dbToLinear(limiter->ceilingDB);
}

int ae_limiter_latency_samples(const ae_limiter *limiter) {
    return limiter == nullptr ? 0 : limiter->lookahead;
}

void ae_limiter_process(
    ae_limiter *limiter,
    const double *const *input,
    double *const *output,
    int frames
) {
    if (limiter == nullptr || input == nullptr || output == nullptr || frames <= 0) { return; }
    const int channels = limiter->channels;
    const int lookahead = limiter->lookahead;
    const double ceiling = limiter->ceilingLinear;
    double maximumReductionDB = 0.0;

    for (int frame = 0; frame < frames; ++frame) {
        // Desired gain from the lookahead window starting at the current input sample.
        double peak = 0.0;
        for (int offset = 0; offset < lookahead; ++offset) {
            const int index = std::min(frame + offset, frames - 1);
            for (int channel = 0; channel < channels; ++channel) {
                if (input[channel] != nullptr) { peak = std::max(peak, std::abs(input[channel][index])); }
            }
        }
        const double desired = peak > ceiling ? ceiling / peak : 1.0;

        // Instant attack via minimum-hold, musical release upwards. The gain trajectory is stored
        // alongside the delayed samples, so the gain computed while a peak is still ahead of the
        // cursor is the one applied when that peak actually reaches the output.
        if (desired < limiter->gain) {
            limiter->gain = desired;
        } else {
            limiter->gain = limiter->releaseCoefficient * limiter->gain
                + (1.0 - limiter->releaseCoefficient) * desired;
        }
        if (limiter->gain > 1.0) { limiter->gain = 1.0; }
        const int applyIndex = limiter->writeIndex;
        const double appliedGain = limiter->control[static_cast<size_t>(applyIndex)];
        limiter->control[static_cast<size_t>(applyIndex)] = limiter->gain;
        if (appliedGain < 1.0) {
            maximumReductionDB = std::max(maximumReductionDB, -linearToDb(appliedGain));
        }

        for (int channel = 0; channel < channels; ++channel) {
            const double *source = input[channel] != nullptr ? input[channel] : nullptr;
            double *destination = output[channel] != nullptr ? output[channel] : nullptr;
            double delayed = limiter->delay[static_cast<size_t>(channel)][static_cast<size_t>(applyIndex)];
            limiter->delay[static_cast<size_t>(channel)][static_cast<size_t>(applyIndex)] =
                source != nullptr ? source[frame] : 0.0;
            if (destination != nullptr) {
                const double limited = delayed * appliedGain;
                destination[frame] = std::min(ceiling, std::max(-ceiling, limited));
            }
        }
        limiter->writeIndex = (limiter->writeIndex + 1) % lookahead;
    }
    limiter->gainReductionDB = maximumReductionDB;
}

double ae_limiter_gain_reduction_db(const ae_limiter *limiter) {
    return limiter == nullptr ? 0.0 : limiter->gainReductionDB;
}

double ae_true_peak_estimate(const double *const *channels, int channel_count, int frames) {
    if (channels == nullptr || channel_count <= 0 || frames <= 0) { return 0.0; }
    double peak = 0.0;
    for (int channel = 0; channel < channel_count; ++channel) {
        if (channels[channel] == nullptr) { continue; }
        peak = std::max(peak, oversampledPeak(channels[channel], frames));
    }
    return peak;
}
