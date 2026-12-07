#include "ae_resampler.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

constexpr int kPhases = 512;

double besselI0(double x) {
    double sum = 1.0;
    double term = 1.0;
    const double half = x * 0.5;
    for (int k = 1; k < 40; ++k) {
        term *= (half / k) * (half / k);
        sum += term;
        if (term < 1e-16 * sum) { break; }
    }
    return sum;
}

double sinc(double x) {
    if (std::abs(x) < 1e-12) { return 1.0; }
    return std::sin(M_PI * x) / (M_PI * x);
}

uint64_t nextRandom(uint64_t *state) {
    uint64_t x = *state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    return x;
}

double uniform01(uint64_t *state) {
    return static_cast<double>(nextRandom(state) >> 11) / static_cast<double>(uint64_t(1) << 53);
}

struct ResamplerState {
    double inputRate = 48000;
    double outputRate = 48000;
    double ratio = 1;
    int channels = 2;
    int taps = 32;
    std::vector<double> coefficients; // phases * taps
    std::vector<std::vector<double>> buffer;
    int64_t bufferStart = 0;
    int64_t totalInput = 0;
    int64_t produced = 0;
};

struct OversamplerState {
    int factor = 2;
    int stages = 1;
    static constexpr int kTaps = 63;
    static constexpr int kChunk = 256;
    std::vector<double> coefficients; // kTaps
    std::vector<std::vector<double>> history; // per stage
    std::vector<int> historyIndex;
    std::vector<std::vector<double>> stageBuffers;
};

} // namespace

struct ae_resampler {
    ResamplerState state;
};

ae_resampler *ae_resampler_create(double input_rate, double output_rate, int channels, int taps) {
    if (!(input_rate >= 8000.0 && input_rate <= 768000.0) ||
        !(output_rate >= 8000.0 && output_rate <= 768000.0) ||
        channels < 1 || channels > 64 || taps < 8 || taps > 512) {
        return nullptr;
    }
    auto *resampler = new (std::nothrow) ae_resampler();
    if (resampler == nullptr) { return nullptr; }
    ResamplerState &state = resampler->state;
    state.inputRate = input_rate;
    state.outputRate = output_rate;
    state.ratio = input_rate / output_rate;
    state.channels = channels;
    state.taps = taps + (taps % 2);
    state.coefficients.assign(static_cast<size_t>(kPhases) * state.taps, 0.0);
    state.buffer.assign(static_cast<size_t>(channels), {});

    // Cutoff just below the lower Nyquist frequency, Kaiser beta 8.6.
    const double cutoff = 0.5 * std::min(1.0, output_rate / input_rate) * 0.98;
    const double beta = 8.6;
    const double center = (state.taps - 1) * 0.5;
    for (int phase = 0; phase < kPhases; ++phase) {
        const double fraction = static_cast<double>(phase) / kPhases;
        double sum = 0.0;
        for (int tap = 0; tap < state.taps; ++tap) {
            const double x = static_cast<double>(tap) - center - fraction;
            const double ratio = x / center;
            const double windowValue = std::abs(ratio) < 1.0
                ? besselI0(beta * std::sqrt(1.0 - ratio * ratio)) / besselI0(beta)
                : 0.0;
            const double value = 2.0 * cutoff * sinc(2.0 * cutoff * x) * windowValue;
            state.coefficients[static_cast<size_t>(phase) * state.taps + tap] = value;
            sum += value;
        }
        if (std::abs(sum) > 1e-12) {
            for (int tap = 0; tap < state.taps; ++tap) {
                state.coefficients[static_cast<size_t>(phase) * state.taps + tap] /= sum;
            }
        }
    }
    return resampler;
}

void ae_resampler_destroy(ae_resampler *resampler) { delete resampler; }

void ae_resampler_reset(ae_resampler *resampler) {
    if (resampler == nullptr) { return; }
    for (auto &channel : resampler->state.buffer) { channel.clear(); }
    resampler->state.bufferStart = 0;
    resampler->state.totalInput = 0;
    resampler->state.produced = 0;
}

int ae_resampler_latency(const ae_resampler *resampler) {
    return resampler == nullptr ? 0 : resampler->state.taps / 2;
}

double ae_resampler_output_rate(const ae_resampler *resampler) {
    return resampler == nullptr ? 0.0 : resampler->state.outputRate;
}

int64_t ae_resampler_total_output(const ae_resampler *resampler) {
    return resampler == nullptr ? 0 : resampler->state.produced;
}

int ae_resampler_process(
    ae_resampler *resampler,
    const double *const *input,
    int input_frames,
    double *const *output,
    int output_capacity
) {
    if (resampler == nullptr || output == nullptr || output_capacity <= 0) { return 0; }
    ResamplerState &state = resampler->state;

    if (input_frames > 0) {
        for (int channel = 0; channel < state.channels; ++channel) {
            auto &buffer = state.buffer[static_cast<size_t>(channel)];
            buffer.reserve(buffer.size() + static_cast<size_t>(input_frames));
            for (int frame = 0; frame < input_frames; ++frame) {
                buffer.push_back(input != nullptr && input[channel] != nullptr
                    ? input[channel][frame] : 0.0);
            }
        }
        state.totalInput += input_frames;
    }
    if (state.totalInput <= 0) { return 0; }

    int written = 0;
    while (written < output_capacity) {
        const double position = static_cast<double>(state.produced) * state.ratio;
        const int64_t base = static_cast<int64_t>(std::floor(position));
        if (base < 0 || base >= state.totalInput) { break; }
        const double fraction = position - static_cast<double>(base);
        int phase = static_cast<int>(std::lround(fraction * kPhases));
        if (phase >= kPhases) { phase = kPhases - 1; }
        if (phase < 0) { phase = 0; }

        const int64_t first = base - state.taps + 1;
        for (int channel = 0; channel < state.channels; ++channel) {
            if (output[channel] == nullptr) { continue; }
            const auto &buffer = state.buffer[static_cast<size_t>(channel)];
            double sum = 0.0;
            for (int tap = 0; tap < state.taps; ++tap) {
                const int64_t index = first + tap;
                if (index < state.bufferStart) { continue; }
                const size_t offset = static_cast<size_t>(index - state.bufferStart);
                if (offset >= buffer.size()) { continue; }
                sum += state.coefficients[static_cast<size_t>(phase) * state.taps + tap] * buffer[offset];
            }
            output[channel][written] = sum;
        }
        ++state.produced;
        ++written;
    }

    // Trim history that can never be read again.
    const int64_t nextBase = static_cast<int64_t>(std::floor(static_cast<double>(state.produced) * state.ratio));
    const int64_t keepFrom = std::max<int64_t>(0, nextBase - state.taps + 1);
    if (keepFrom > state.bufferStart) {
        const size_t drop = static_cast<size_t>(keepFrom - state.bufferStart);
        for (int channel = 0; channel < state.channels; ++channel) {
            auto &buffer = state.buffer[static_cast<size_t>(channel)];
            if (drop >= buffer.size()) { buffer.clear(); }
            else { buffer.erase(buffer.begin(), buffer.begin() + static_cast<std::ptrdiff_t>(drop)); }
        }
        state.bufferStart = keepFrom;
    }
    return written;
}

// ── Oversampler ────────────────────────────────────────────────────────────

struct ae_oversampler {
    OversamplerState state;
};

ae_oversampler *ae_oversampler_create(int factor) {
    if (factor != 2 && factor != 4 && factor != 8) { return nullptr; }
    auto *oversampler = new (std::nothrow) ae_oversampler();
    if (oversampler == nullptr) { return nullptr; }
    OversamplerState &state = oversampler->state;
    state.factor = factor;
    state.stages = factor == 8 ? 3 : (factor == 4 ? 2 : 1);
    const int taps = OversamplerState::kTaps;
    state.coefficients.assign(static_cast<size_t>(taps), 0.0);
    const double center = (taps - 1) * 0.5;
    double sum = 0.0;
    for (int tap = 0; tap < taps; ++tap) {
        const double x = static_cast<double>(tap) - center;
        const double value = 0.5 * sinc(0.5 * x)
            * (besselI0(6.0 * std::sqrt(std::max(0.0, 1.0 - std::pow(x / center, 2.0)))) / besselI0(6.0));
        state.coefficients[static_cast<size_t>(tap)] = value;
        sum += value;
    }
    for (int tap = 0; tap < taps; ++tap) {
        state.coefficients[static_cast<size_t>(tap)] *= 2.0 / sum;
    }
    state.history.assign(static_cast<size_t>(state.stages), std::vector<double>(static_cast<size_t>(taps), 0.0));
    state.historyIndex.assign(static_cast<size_t>(state.stages), 0);
    for (int stage = 0; stage < state.stages; ++stage) {
        const size_t size = static_cast<size_t>(OversamplerState::kChunk) << (stage + 1);
        state.stageBuffers.emplace_back(size, 0.0);
    }
    return oversampler;
}

void ae_oversampler_destroy(ae_oversampler *oversampler) { delete oversampler; }

void ae_oversampler_reset(ae_oversampler *oversampler) {
    if (oversampler == nullptr) { return; }
    for (auto &history : oversampler->state.history) { std::fill(history.begin(), history.end(), 0.0); }
    std::fill(oversampler->state.historyIndex.begin(), oversampler->state.historyIndex.end(), 0);
}

int ae_oversampler_factor(const ae_oversampler *oversampler) {
    return oversampler == nullptr ? 0 : oversampler->state.factor;
}

void ae_oversampler_process(ae_oversampler *oversampler, const double *input, double *output, int frames) {
    if (oversampler == nullptr || input == nullptr || output == nullptr || frames <= 0) { return; }
    OversamplerState &state = oversampler->state;
    const int taps = OversamplerState::kTaps;
    const int chunk = OversamplerState::kChunk;
    int offset = 0;
    while (offset < frames) {
        const int count = std::min(chunk, frames - offset);
        const double *source = input + offset;
        int currentFrames = count;
        for (int stage = 0; stage < state.stages; ++stage) {
            std::vector<double> &buffer = state.stageBuffers[static_cast<size_t>(stage)];
            std::vector<double> &history = state.history[static_cast<size_t>(stage)];
            int &historyIndex = state.historyIndex[static_cast<size_t>(stage)];
            const int outputFrames = currentFrames * 2;
            for (int n = 0; n < currentFrames; ++n) {
                history[static_cast<size_t>(historyIndex)] = source[n];
                historyIndex = (historyIndex + 1) % taps;
                for (int phase = 0; phase < 2; ++phase) {
                    double accumulator = 0.0;
                    for (int q = 0; q < taps / 2; ++q) {
                        const int coefficientIndex = phase + 2 * q;
                        if (coefficientIndex >= taps) { break; }
                        const int historySlot = (historyIndex - 1 - q + taps * 2) % taps;
                        accumulator += history[static_cast<size_t>(historySlot)]
                            * state.coefficients[static_cast<size_t>(coefficientIndex)];
                    }
                    buffer[static_cast<size_t>(n * 2 + phase)] = accumulator;
                }
            }
            source = buffer.data();
            currentFrames = outputFrames;
        }
        const int expected = count * state.factor;
        std::memcpy(output + offset * state.factor, source, sizeof(double) * static_cast<size_t>(expected));
        offset += count;
    }
}

// ── Dither ─────────────────────────────────────────────────────────────────

void ae_dither_tpdf(double *samples, int frames, int bits, uint64_t *rng_state) {
    if (samples == nullptr || rng_state == nullptr || frames <= 0) { return; }
    const double lsb = std::pow(2.0, -static_cast<double>(bits - 1));
    for (int n = 0; n < frames; ++n) {
        const double noise = (uniform01(rng_state) - uniform01(rng_state)) * lsb;
        samples[n] += noise;
    }
}

void ae_dither_noise_shaped(double *samples, int frames, int bits, uint64_t *rng_state) {
    if (samples == nullptr || rng_state == nullptr || frames <= 0) { return; }
    const double lsb = std::pow(2.0, -static_cast<double>(bits - 1));
    double error = 0.0;
    double previousError = 0.0;
    for (int n = 0; n < frames; ++n) {
        const double noisy = samples[n] + (uniform01(rng_state) - uniform01(rng_state)) * lsb * 0.5;
        const double shaped = noisy - 0.5 * error + 0.25 * previousError;
        const double quantized = std::round(shaped / lsb) * lsb;
        previousError = error;
        error = quantized - shaped;
        samples[n] = quantized;
    }
}
