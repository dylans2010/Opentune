#include "ae_loudness_bs1770.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

constexpr double kLoudnessOffset = -0.691;
constexpr double kAbsoluteGate = -70.0;
constexpr double kRelativeGate = -10.0;
constexpr double kLRAbsoluteGate = -70.0;
constexpr double kLRRelativeGate = -20.0;
constexpr int kSubBlockMs = 100;
constexpr int kMomentarySubBlocks = 4;   // 400 ms
constexpr int kShortTermSubBlocks = 30;  // 3 s
constexpr int kShortTermHop = 10;        // 1 s between short-term samples

struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    double z1 = 0, z2 = 0;

    double process(double x) {
        const double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }

    void reset() { z1 = z2 = 0; }
};

Biquad makeStage1(double fs) {
    // ITU-R BS.1770 K-weighting, high shelf.
    const double f0 = 1681.974450955533;
    const double G = 3.999843853973347;
    const double Q = 0.7071752369554196;
    const double K = std::tan(M_PI * f0 / fs);
    const double Vh = std::pow(10.0, G / 20.0);
    const double Vb = std::pow(Vh, 0.4996667741545416);
    const double a0 = 1.0 + K / Q + K * K;
    Biquad stage;
    stage.b0 = (Vh + Vb * K / Q + K * K) / a0;
    stage.b1 = 2.0 * (K * K - Vh) / a0;
    stage.b2 = (Vh - Vb * K / Q + K * K) / a0;
    stage.a1 = 2.0 * (K * K - 1.0) / a0;
    stage.a2 = (1.0 - K / Q + K * K) / a0;
    return stage;
}

Biquad makeStage2(double fs) {
    // ITU-R BS.1770 K-weighting, high-pass.
    const double f0 = 38.13547087602444;
    const double Q = 0.5003270373238773;
    const double K = std::tan(M_PI * f0 / fs);
    const double a0 = 1.0 + K / Q + K * K;
    Biquad stage;
    stage.b0 = 1.0 / a0;
    stage.b1 = -2.0 / a0;
    stage.b2 = 1.0 / a0;
    stage.a1 = 2.0 * (K * K - 1.0) / a0;
    stage.a2 = (1.0 - K / Q + K * K) / a0;
    return stage;
}

double channelWeight(int channelCount, int index) {
    if (channelCount <= 2) { return 1.0; }
    if (channelCount == 6) {
        static const double weights[6] = {1.0, 1.0, 1.0, 0.0, 1.41, 1.41};
        return weights[index];
    }
    if (channelCount == 8) {
        static const double weights[8] = {1.0, 1.0, 1.0, 0.0, 1.41, 1.41, 1.41, 1.41};
        return weights[index];
    }
    if (channelCount == 10) {
        static const double weights[10] = {1.0, 1.0, 1.0, 0.0, 1.41, 1.41, 1.0, 1.0, 1.41, 1.41};
        return weights[index];
    }
    if (channelCount == 12) {
        static const double weights[12] = {1.0, 1.0, 1.0, 0.0, 1.41, 1.41, 1.41, 1.41, 1.0, 1.0, 1.41, 1.41};
        return weights[index];
    }
    return 1.0;
}

double loudnessFromMeanSquare(double meanSquare) {
    if (!(meanSquare > 0.0) || !std::isfinite(meanSquare)) { return -INFINITY; }
    return kLoudnessOffset + 10.0 * std::log10(meanSquare);
}

double meanSquareToLoudness(double sum) { return loudnessFromMeanSquare(sum); }

/// 4x windowed-sinc interpolated peak. Uses a 24-tap Hann-windowed sinc per fractional phase.
double truePeakSample(const double *samples, int64_t frames) {
    if (frames <= 0) { return 0.0; }
    constexpr int halfTaps = 12;
    constexpr int phases = 4;
    double peak = 0.0;
    for (int64_t n = 0; n < frames; ++n) {
        peak = std::max(peak, std::abs(samples[n]));
        for (int phase = 1; phase < phases; ++phase) {
            const double fraction = static_cast<double>(phase) / phases;
            double value = 0.0;
            for (int tap = -halfTaps + 1; tap <= halfTaps; ++tap) {
                const int64_t index = n + tap;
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

struct MeterState {
    int channelCount = 2;
    double fs = 48000.0;
    std::vector<Biquad> stage1;
    std::vector<Biquad> stage2;
    std::vector<double> subBlockSum;   // running sum of squares for the current sub-block, per channel
    int subBlockFrames = 0;
    int subBlockTarget = 0;
    std::vector<double> subBlockRing;  // flattened: slot * channelCount + channel
    int ringSlot = 0;
    int ringCount = 0;
    std::vector<double> blockLoudness;
    std::vector<double> shortTermLoudness;
    double samplePeak = 0.0;
    double momentaryMax = -INFINITY;
    double shortTermMax = -INFINITY;
    int shortTermCounter = 0;

    void pushSubBlock() {
        const int window = kShortTermSubBlocks;
        if (ringCount < window) { ++ringCount; }
        const int start = (ringSlot - kMomentarySubBlocks + window * 2) % window;
        (void)start;
        ringSlot = (ringSlot + 1) % window;

        // Momentary = the last 4 sub-blocks.
        if (ringCount >= kMomentarySubBlocks) {
            double sum = 0.0;
            for (int offset = 0; offset < kMomentarySubBlocks; ++offset) {
                const int slot = (ringSlot - kMomentarySubBlocks + offset + window * 2) % window;
                double blockSum = 0.0;
                for (int channel = 0; channel < channelCount; ++channel) {
                    const double weight = channelWeight(channelCount, channel);
                    blockSum += weight * subBlockRing[static_cast<size_t>(slot) * channelCount + channel];
                }
                sum += blockSum / (static_cast<double>(subBlockTarget) * kMomentarySubBlocks);
            }
            const double loudness = meanSquareToLoudness(sum);
            if (std::isfinite(loudness)) {
                blockLoudness.push_back(loudness);
                momentaryMax = std::max(momentaryMax, loudness);
            }
        }

        // Short-term = the last 30 sub-blocks, sampled every second.
        ++shortTermCounter;
        if (shortTermCounter >= kShortTermHop && ringCount >= kShortTermSubBlocks) {
            shortTermCounter = 0;
            double sum = 0.0;
            for (int offset = 0; offset < kShortTermSubBlocks; ++offset) {
                const int slot = (ringSlot - kShortTermSubBlocks + offset + window * 2) % window;
                double blockSum = 0.0;
                for (int channel = 0; channel < channelCount; ++channel) {
                    const double weight = channelWeight(channelCount, channel);
                    blockSum += weight * subBlockRing[static_cast<size_t>(slot) * channelCount + channel];
                }
                sum += blockSum / (static_cast<double>(subBlockTarget) * kShortTermSubBlocks);
            }
            const double loudness = meanSquareToLoudness(sum);
            if (std::isfinite(loudness)) {
                shortTermLoudness.push_back(loudness);
                shortTermMax = std::max(shortTermMax, loudness);
            }
        }
    }

    double integratedLoudness() const {
        std::vector<double> aboveAbsolute;
        aboveAbsolute.reserve(blockLoudness.size());
        for (double value : blockLoudness) {
            if (value > kAbsoluteGate) { aboveAbsolute.push_back(value); }
        }
        if (aboveAbsolute.empty()) { return -INFINITY; }
        // The relative gate is computed on the mean square of the absolute-gated blocks.
        double powerSum = 0.0;
        for (double value : aboveAbsolute) { powerSum += std::pow(10.0, (value - kLoudnessOffset) / 10.0); }
        const double ungated = loudnessFromMeanSquare(powerSum / static_cast<double>(aboveAbsolute.size()));
        const double relativeThreshold = ungated + kRelativeGate;
        double gatedPower = 0.0;
        int gatedCount = 0;
        for (double value : aboveAbsolute) {
            if (value > relativeThreshold) {
                gatedPower += std::pow(10.0, (value - kLoudnessOffset) / 10.0);
                ++gatedCount;
            }
        }
        if (gatedCount == 0) { return ungated; }
        return loudnessFromMeanSquare(gatedPower / static_cast<double>(gatedCount));
    }

    double loudnessRange() const {
        if (shortTermLoudness.empty()) { return NAN; }
        std::vector<double> values;
        values.reserve(shortTermLoudness.size());
        double powerSum = 0.0;
        for (double value : shortTermLoudness) {
            if (value > kLRAbsoluteGate) {
                powerSum += std::pow(10.0, (value - kLoudnessOffset) / 10.0);
            }
        }
        if (powerSum <= 0.0) { return 0.0; }
        const double firstGate = loudnessFromMeanSquare(
            powerSum / static_cast<double>(shortTermLoudness.size()));
        for (double value : shortTermLoudness) {
            if (value > kLRAbsoluteGate && value > firstGate + kLRRelativeGate) {
                values.push_back(value);
            }
        }
        if (values.size() < 2) { return 0.0; }
        std::sort(values.begin(), values.end());
        const double low = values[std::min(values.size() - 1, static_cast<size_t>(0.10 * (values.size() - 1)))];
        const double high = values[std::min(values.size() - 1, static_cast<size_t>(0.95 * (values.size() - 1)))];
        return std::max(0.0, high - low);
    }
};

} // namespace

struct ae_loudness_meter {
    MeterState state;
};

ae_loudness_meter *ae_loudness_meter_create(int channel_count, double sample_rate) {
    if (channel_count < 1 || channel_count > 64 || !(sample_rate >= 8000.0 && sample_rate <= 768000.0)) {
        return nullptr;
    }
    auto *meter = new (std::nothrow) ae_loudness_meter();
    if (meter == nullptr) { return nullptr; }
    MeterState &state = meter->state;
    state.channelCount = channel_count;
    state.fs = sample_rate;
    state.stage1.assign(static_cast<size_t>(channel_count), makeStage1(sample_rate));
    state.stage2.assign(static_cast<size_t>(channel_count), makeStage2(sample_rate));
    state.subBlockSum.assign(static_cast<size_t>(channel_count), 0.0);
    state.subBlockTarget = static_cast<int>(std::lround(sample_rate * kSubBlockMs / 1000.0));
    if (state.subBlockTarget <= 0) { state.subBlockTarget = 4800; }
    state.subBlockRing.assign(static_cast<size_t>(kShortTermSubBlocks) * channel_count, 0.0);
    state.blockLoudness.reserve(1 << 20);
    state.shortTermLoudness.reserve(1 << 18);
    return meter;
}

void ae_loudness_meter_destroy(ae_loudness_meter *meter) { delete meter; }

void ae_loudness_meter_reset(ae_loudness_meter *meter) {
    if (meter == nullptr) { return; }
    MeterState &state = meter->state;
    for (auto &stage : state.stage1) { stage.reset(); }
    for (auto &stage : state.stage2) { stage.reset(); }
    std::fill(state.subBlockSum.begin(), state.subBlockSum.end(), 0.0);
    std::fill(state.subBlockRing.begin(), state.subBlockRing.end(), 0.0);
    state.subBlockFrames = 0;
    state.ringSlot = 0;
    state.ringCount = 0;
    state.shortTermCounter = 0;
    state.blockLoudness.clear();
    state.shortTermLoudness.clear();
    state.samplePeak = 0.0;
    state.momentaryMax = -INFINITY;
    state.shortTermMax = -INFINITY;
}

void ae_loudness_meter_process(ae_loudness_meter *meter, const double *const *channels, int frames) {
    if (meter == nullptr || channels == nullptr || frames <= 0) { return; }
    MeterState &state = meter->state;
    for (int frame = 0; frame < frames; ++frame) {
        double framePower = 0.0;
        for (int channel = 0; channel < state.channelCount; ++channel) {
            const double input = channels[channel] ? channels[channel][frame] : 0.0;
            state.samplePeak = std::max(state.samplePeak, std::abs(input));
            const double weighted = state.stage2[static_cast<size_t>(channel)].process(
                state.stage1[static_cast<size_t>(channel)].process(input));
            state.subBlockSum[static_cast<size_t>(channel)] += weighted * weighted;
            framePower += channelWeight(state.channelCount, channel) * weighted * weighted;
        }
        (void)framePower;
        ++state.subBlockFrames;
        if (state.subBlockFrames >= state.subBlockTarget) {
            for (int channel = 0; channel < state.channelCount; ++channel) {
                state.subBlockRing[static_cast<size_t>(state.ringSlot) * state.channelCount + channel] =
                    state.subBlockSum[static_cast<size_t>(channel)];
                state.subBlockSum[static_cast<size_t>(channel)] = 0.0;
            }
            state.subBlockFrames = 0;
            state.pushSubBlock();
        }
    }
}

int ae_loudness_meter_finalize(ae_loudness_meter *meter, ae_loudness_result *out) {
    if (meter == nullptr || out == nullptr) { return -1; }
    MeterState &state = meter->state;
    const double truePeak = [&]() {
        // The meter's own peak is a sample peak; true peak needs the buffered signal. When the
        // caller needs dBTP they should use `ae_loudness_true_peak_db`; report sample peak here.
        return state.samplePeak > 0.0 ? 20.0 * std::log10(state.samplePeak) : -INFINITY;
    }();
    out->integrated_lufs = state.integratedLoudness();
    out->loudness_range_lu = state.loudnessRange();
    out->sample_peak_dbfs = truePeak;
    out->true_peak_dbtp = NAN;
    out->momentary_max_lufs = state.momentaryMax;
    out->short_term_max_lufs = state.shortTermMax;
    out->gated_block_count = static_cast<int64_t>(state.blockLoudness.size());
    out->total_block_count = static_cast<int64_t>(state.blockLoudness.size());
    out->channel_count = state.channelCount;
    if (out->total_block_count == 0) { return -1; }
    return 0;
}

double ae_loudness_true_peak_db(const double *const *channels, int channel_count, int64_t frames) {
    if (channels == nullptr || channel_count <= 0 || frames <= 0) { return -INFINITY; }
    double peak = 0.0;
    for (int channel = 0; channel < channel_count; ++channel) {
        if (channels[channel] == nullptr) { continue; }
        peak = std::max(peak, truePeakSample(channels[channel], frames));
    }
    return peak > 0.0 ? 20.0 * std::log10(peak) : -INFINITY;
}

int ae_loudness_analyze(
    const double *const *channels,
    int channel_count,
    int64_t frames,
    double sample_rate,
    ae_loudness_result *out
) {
    if (out == nullptr || frames <= 0) { return -1; }
    ae_loudness_meter *meter = ae_loudness_meter_create(channel_count, sample_rate);
    if (meter == nullptr) { return -1; }
    const int chunk = 8192;
    int64_t offset = 0;
    std::vector<const double *> pointers(static_cast<size_t>(channel_count));
    while (offset < frames) {
        const int count = static_cast<int>(std::min<int64_t>(chunk, frames - offset));
        for (int channel = 0; channel < channel_count; ++channel) {
            pointers[static_cast<size_t>(channel)] = channels[channel] ? channels[channel] + offset : nullptr;
        }
        ae_loudness_meter_process(meter, pointers.data(), count);
        offset += count;
    }
    const int status = ae_loudness_meter_finalize(meter, out);
    ae_loudness_meter_destroy(meter);
    out->true_peak_dbtp = ae_loudness_true_peak_db(channels, channel_count, frames);
    return status;
}
