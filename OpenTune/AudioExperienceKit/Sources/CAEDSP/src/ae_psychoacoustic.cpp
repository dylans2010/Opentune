#include "ae_psychoacoustic.h"
#include "ae_biquad_zdf.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

// ISO 226:2023 reference frequencies and their table values.
constexpr int kTableCount = 29;
constexpr double kFrequencies[kTableCount] = {
    20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500,
    630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500,
};
constexpr double kAlpha[kTableCount] = {
    0.532, 0.506, 0.480, 0.455, 0.432, 0.409, 0.387, 0.367, 0.349, 0.330,
    0.315, 0.301, 0.288, 0.276, 0.267, 0.259, 0.253, 0.250, 0.246, 0.244,
    0.243, 0.243, 0.243, 0.242, 0.242, 0.245, 0.254, 0.271, 0.301,
};
constexpr double kLoudnessExponent[kTableCount] = {
    -31.6, -27.2, -23.0, -19.1, -15.9, -13.0, -10.3, -8.1, -6.2, -4.5,
    -3.1, -2.0, -1.1, -0.4, 0.0, 0.3, 0.5, 0.0, -2.7, -4.1,
    -1.0, 1.7, 2.5, 1.2, -2.1, -7.1, -11.2, -10.7, -3.1,
};
constexpr double kThreshold[kTableCount] = {
    78.5, 68.7, 59.5, 51.1, 44.0, 37.5, 31.5, 26.5, 22.1, 17.9,
    14.4, 11.4, 8.6, 6.2, 4.4, 3.0, 2.2, 2.4, 3.5, 1.7,
    -1.3, -4.2, -6.0, -5.4, -1.5, 6.0, 12.6, 13.9, 12.3,
};

struct Interpolated {
    double alpha;
    double lu;
    double threshold;
};

Interpolated lookup(double frequency) {
    if (frequency <= kFrequencies[0]) { return {kAlpha[0], kLoudnessExponent[0], kThreshold[0]}; }
    if (frequency >= kFrequencies[kTableCount - 1]) {
        return {kAlpha[kTableCount - 1], kLoudnessExponent[kTableCount - 1], kThreshold[kTableCount - 1]};
    }
    int index = 0;
    while (index < kTableCount - 2 && kFrequencies[index + 1] < frequency) { ++index; }
    const double f0 = std::log2(kFrequencies[index]);
    const double f1 = std::log2(kFrequencies[index + 1]);
    const double t = (std::log2(frequency) - f0) / (f1 - f0);
    auto mix = [t](double a, double b) { return a + (b - a) * t; };
    return {
        mix(kAlpha[index], kAlpha[index + 1]),
        mix(kLoudnessExponent[index], kLoudnessExponent[index + 1]),
        mix(kThreshold[index], kThreshold[index + 1]),
    };
}

double phonToSpl(double frequency, double phon) {
    const Interpolated values = lookup(frequency);
    const double loudness = std::max(0.0, phon);
    const double a = 4.47e-3 * (std::pow(10.0, 0.025 * loudness) - 1.15);
    const double b = 0.4 * std::pow(10.0, (values.threshold + values.lu) / 10.0 - 9.0);
    const double inner = std::pow(a + b, values.alpha) - std::pow(b, values.alpha) + 0.005135;
    if (!(inner > 0.0)) { return 94.0; }
    return (10.0 / values.alpha) * std::log10(inner) + 94.0;
}

struct CrossfeedState {
    double fs = 48000;
    double amount = 0;
    int delaySamples = 0;
    std::vector<double> delayL;
    std::vector<double> delayR;
    int writeIndex = 0;
    ae_biquad_cascade *lowL = nullptr;
    ae_biquad_cascade *lowR = nullptr;
    ~CrossfeedState() {
        ae_biquad_cascade_destroy(lowL);
        ae_biquad_cascade_destroy(lowR);
    }
};

struct BassState {
    double amount = 0;
    ae_biquad_cascade *lowL = nullptr;
    ae_biquad_cascade *lowR = nullptr;
    ae_biquad_cascade *harmonicL = nullptr;
    ae_biquad_cascade *harmonicR = nullptr;
    ~BassState() {
        ae_biquad_cascade_destroy(lowL);
        ae_biquad_cascade_destroy(lowR);
        ae_biquad_cascade_destroy(harmonicL);
        ae_biquad_cascade_destroy(harmonicR);
    }
};

struct ProtectionState {
    ae_biquad_cascade *highL = nullptr;
    ae_biquad_cascade *highR = nullptr;
    ~ProtectionState() {
        ae_biquad_cascade_destroy(highL);
        ae_biquad_cascade_destroy(highR);
    }
};

} // namespace

double ae_iso226_spl_db(double frequency_hz, double phon_level) {
    if (!(frequency_hz > 0.0) || !std::isfinite(frequency_hz)) { return NAN; }
    return phonToSpl(frequency_hz, phon_level);
}

double ae_iso226_compensation_db(double frequency_hz, double phon_level) {
    if (!(frequency_hz > 0.0) || !std::isfinite(frequency_hz)) { return 0.0; }
    return phonToSpl(frequency_hz, phon_level) - phonToSpl(1000.0, phon_level);
}

int ae_iso226_design_gains(
    const double *frequencies_hz,
    int count,
    double phon_level,
    double maximum_boost_db,
    double *out_db
) {
    if (frequencies_hz == nullptr || out_db == nullptr || count <= 0) { return -1; }
    const double limit = std::max(0.0, maximum_boost_db);
    for (int index = 0; index < count; ++index) {
        const double compensation = ae_iso226_compensation_db(frequencies_hz[index], phon_level);
        out_db[index] = std::min(limit, std::max(0.0, compensation));
    }
    return count;
}

// ── Crossfeed ───────────────────────────────────────────────────────────────

struct ae_crossfeed {
    CrossfeedState state;
};

ae_crossfeed *ae_crossfeed_create(double fs, double amount, double delay_microseconds, double cutoff_hz) {
    if (!(fs >= 8000.0 && fs <= 768000.0)) { return nullptr; }
    auto *crossfeed = new (std::nothrow) ae_crossfeed();
    if (crossfeed == nullptr) { return nullptr; }
    CrossfeedState &state = crossfeed->state;
    state.fs = fs;
    state.amount = std::min(1.0, std::max(0.0, amount));
    state.delaySamples = std::max(1, static_cast<int>(std::lround(fs * delay_microseconds * 1e-6)));
    state.delayL.assign(static_cast<size_t>(state.delaySamples + 1), 0.0);
    state.delayR.assign(static_cast<size_t>(state.delaySamples + 1), 0.0);
    state.lowL = ae_biquad_cascade_create(1);
    state.lowR = ae_biquad_cascade_create(1);
    if (state.lowL == nullptr || state.lowR == nullptr) {
        delete crossfeed;
        return nullptr;
    }
    ae_biquad_coeffs coeffs;
    if (ae_biquad_design(AE_FILTER_LOW_PASS, fs, std::min(cutoff_hz, fs * 0.45), 0.0, 0.707, 0.0, &coeffs) != 0) {
        delete crossfeed;
        return nullptr;
    }
    ae_biquad_cascade_set_sections(state.lowL, &coeffs, 1);
    ae_biquad_cascade_set_sections(state.lowR, &coeffs, 1);
    return crossfeed;
}

void ae_crossfeed_destroy(ae_crossfeed *crossfeed) { delete crossfeed; }

void ae_crossfeed_reset(ae_crossfeed *crossfeed) {
    if (crossfeed == nullptr) { return; }
    CrossfeedState &state = crossfeed->state;
    std::fill(state.delayL.begin(), state.delayL.end(), 0.0);
    std::fill(state.delayR.begin(), state.delayR.end(), 0.0);
    state.writeIndex = 0;
    ae_biquad_cascade_reset(state.lowL);
    ae_biquad_cascade_reset(state.lowR);
}

void ae_crossfeed_process(
    ae_crossfeed *crossfeed,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
) {
    if (crossfeed == nullptr || left_in == nullptr || right_in == nullptr ||
        left_out == nullptr || right_out == nullptr || frames <= 0) {
        return;
    }
    CrossfeedState &state = crossfeed->state;
    if (state.amount <= 0.0) {
        if (left_out != left_in) { std::memcpy(left_out, left_in, sizeof(double) * static_cast<size_t>(frames)); }
        if (right_out != right_in) { std::memcpy(right_out, right_in, sizeof(double) * static_cast<size_t>(frames)); }
        return;
    }
    const size_t capacity = state.delayL.size();
    for (int frame = 0; frame < frames; ++frame) {
        const double l = left_in[frame];
        const double r = right_in[frame];
        state.delayL[static_cast<size_t>(state.writeIndex)] = l;
        state.delayR[static_cast<size_t>(state.writeIndex)] = r;
        const int readIndex = (state.writeIndex + 1) % static_cast<int>(capacity);
        const double delayedR = state.delayR[static_cast<size_t>(readIndex)];
        const double delayedL = state.delayL[static_cast<size_t>(readIndex)];
        state.writeIndex = readIndex;

        double bleedL = 0.0;
        double bleedR = 0.0;
        ae_biquad_cascade_process(state.lowL, &delayedR, &bleedL, 1);
        ae_biquad_cascade_process(state.lowR, &delayedL, &bleedR, 1);
        left_out[frame] = l + bleedL * state.amount * 0.5;
        right_out[frame] = r + bleedR * state.amount * 0.5;
    }
}

// ── Bass enhancer ───────────────────────────────────────────────────────────

struct ae_bass_enhancer {
    BassState state;
};

ae_bass_enhancer *ae_bass_enhancer_create(double fs, double amount) {
    if (!(fs >= 8000.0 && fs <= 768000.0)) { return nullptr; }
    auto *enhancer = new (std::nothrow) ae_bass_enhancer();
    if (enhancer == nullptr) { return nullptr; }
    BassState &state = enhancer->state;
    state.amount = std::min(1.0, std::max(0.0, amount));
    state.lowL = ae_biquad_cascade_create(2);
    state.lowR = ae_biquad_cascade_create(2);
    state.harmonicL = ae_biquad_cascade_create(1);
    state.harmonicR = ae_biquad_cascade_create(1);
    if (state.lowL == nullptr || state.lowR == nullptr ||
        state.harmonicL == nullptr || state.harmonicR == nullptr) {
        delete enhancer;
        return nullptr;
    }
    ae_biquad_coeffs lowSections[2];
    const int lowCount = ae_biquad_design_butterworth(0, fs, 120.0, 4, lowSections, 2);
    if (lowCount <= 0) { delete enhancer; return nullptr; }
    ae_biquad_cascade_set_sections(state.lowL, lowSections, lowCount);
    ae_biquad_cascade_set_sections(state.lowR, lowSections, lowCount);
    ae_biquad_coeffs highSection;
    if (ae_biquad_design(AE_FILTER_HIGH_PASS, fs, 80.0, 0.0, 0.707, 0.0, &highSection) != 0) {
        delete enhancer;
        return nullptr;
    }
    ae_biquad_cascade_set_sections(state.harmonicL, &highSection, 1);
    ae_biquad_cascade_set_sections(state.harmonicR, &highSection, 1);
    return enhancer;
}

void ae_bass_enhancer_destroy(ae_bass_enhancer *enhancer) { delete enhancer; }

void ae_bass_enhancer_reset(ae_bass_enhancer *enhancer) {
    if (enhancer == nullptr) { return; }
    ae_biquad_cascade_reset(enhancer->state.lowL);
    ae_biquad_cascade_reset(enhancer->state.lowR);
    ae_biquad_cascade_reset(enhancer->state.harmonicL);
    ae_biquad_cascade_reset(enhancer->state.harmonicR);
}

void ae_bass_enhancer_process(
    ae_bass_enhancer *enhancer,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
) {
    if (enhancer == nullptr || left_in == nullptr || right_in == nullptr ||
        left_out == nullptr || right_out == nullptr || frames <= 0) {
        return;
    }
    BassState &state = enhancer->state;
    if (state.amount <= 0.0) {
        if (left_out != left_in) { std::memcpy(left_out, left_in, sizeof(double) * static_cast<size_t>(frames)); }
        if (right_out != right_in) { std::memcpy(right_out, right_in, sizeof(double) * static_cast<size_t>(frames)); }
        return;
    }
    constexpr int kChunk = 512;
    double lowL[kChunk];
    double lowR[kChunk];
    double shapedL[kChunk];
    double shapedR[kChunk];
    int offset = 0;
    while (offset < frames) {
        const int count = std::min(kChunk, frames - offset);
        ae_biquad_cascade_process(state.lowL, left_in + offset, lowL, count);
        ae_biquad_cascade_process(state.lowR, right_in + offset, lowR, count);
        for (int frame = 0; frame < count; ++frame) {
            lowL[frame] = std::tanh(lowL[frame] * 7.0);
            lowR[frame] = std::tanh(lowR[frame] * 7.0);
        }
        ae_biquad_cascade_process(state.harmonicL, lowL, shapedL, count);
        ae_biquad_cascade_process(state.harmonicR, lowR, shapedR, count);
        for (int frame = 0; frame < count; ++frame) {
            left_out[offset + frame] = left_in[offset + frame] + shapedL[frame] * state.amount * 0.15;
            right_out[offset + frame] = right_in[offset + frame] + shapedR[frame] * state.amount * 0.15;
        }
        offset += count;
    }
}

// ── Speaker protection ─────────────────────────────────────────────────────

struct ae_speaker_protection {
    ProtectionState state;
};

ae_speaker_protection *ae_speaker_protection_create(double fs, double cutoff_hz) {
    if (!(fs >= 8000.0 && fs <= 768000.0)) { return nullptr; }
    auto *protection = new (std::nothrow) ae_speaker_protection();
    if (protection == nullptr) { return nullptr; }
    ProtectionState &state = protection->state;
    state.highL = ae_biquad_cascade_create(4);
    state.highR = ae_biquad_cascade_create(4);
    if (state.highL == nullptr || state.highR == nullptr) {
        delete protection;
        return nullptr;
    }
    ae_biquad_coeffs sections[4];
    const int count = ae_biquad_design_butterworth(1, fs, cutoff_hz, 8, sections, 4);
    if (count <= 0) { delete protection; return nullptr; }
    ae_biquad_cascade_set_sections(state.highL, sections, count);
    ae_biquad_cascade_set_sections(state.highR, sections, count);
    return protection;
}

void ae_speaker_protection_destroy(ae_speaker_protection *protection) { delete protection; }

void ae_speaker_protection_reset(ae_speaker_protection *protection) {
    if (protection == nullptr) { return; }
    ae_biquad_cascade_reset(protection->state.highL);
    ae_biquad_cascade_reset(protection->state.highR);
}

void ae_speaker_protection_process(
    ae_speaker_protection *protection,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
) {
    if (protection == nullptr) { return; }
    ae_biquad_cascade_process(protection->state.highL, left_in, left_out, frames);
    ae_biquad_cascade_process(protection->state.highR, right_in, right_out, frames);
}
