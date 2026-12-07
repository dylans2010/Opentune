#include "ae_time_pitch.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

constexpr int kFrameSize = 1024;
constexpr int kHop = 256;
constexpr int kTolerance = 256;

struct TimePitchState {
    double fs = 48000;
    int channels = 2;
    double speed = 1.0;
    double semitones = 0.0;
    int formantPreservation = 0;
    std::vector<std::vector<double>> input;
    std::vector<std::vector<double>> renderedOutput;
    bool dirty = true;
};

double hann(int index, int length) {
    if (length <= 1) { return 1.0; }
    return 0.5 - 0.5 * std::cos(2.0 * M_PI * static_cast<double>(index) / static_cast<double>(length - 1));
}

std::vector<double> stretchChannel(const std::vector<double> &input, double stretch) {
    if (input.empty()) { return {}; }
    const int length = static_cast<int>(input.size());
    const int outputCapacity = static_cast<int>(std::ceil(static_cast<double>(length) / stretch)) + kFrameSize * 2;
    std::vector<double> output(static_cast<size_t>(outputCapacity), 0.0);
    std::vector<double> windowSum(static_cast<size_t>(outputCapacity), 0.0);
    std::vector<double> previousTail(static_cast<size_t>(kHop), 0.0);

    int synthesisPosition = 0;
    double analysisPosition = 0.0;
    while (synthesisPosition + kFrameSize <= outputCapacity &&
           analysisPosition + kFrameSize + kTolerance < static_cast<double>(length)) {
        const int nominal = static_cast<int>(std::lround(analysisPosition));
        const int lastStart = length - kFrameSize;
        int best = std::min(std::max(nominal, 0), lastStart);
        double bestScore = -1e30;
        for (int offset = -kTolerance; offset <= kTolerance; offset += 4) {
            const int candidate = std::min(std::max(nominal + offset, 0), lastStart);
            double correlation = 0.0;
            double energy = 1e-12;
            for (int k = 0; k < kHop; ++k) {
                const double value = input[static_cast<size_t>(candidate + k)];
                correlation += value * previousTail[static_cast<size_t>(k)];
                energy += value * value;
            }
            const double score = correlation / std::sqrt(energy);
            if (score > bestScore) { bestScore = score; best = candidate; }
        }
        for (int k = 0; k < kFrameSize; ++k) {
            const double window = hann(k, kFrameSize);
            output[static_cast<size_t>(synthesisPosition + k)] +=
                input[static_cast<size_t>(best + k)] * window;
            windowSum[static_cast<size_t>(synthesisPosition + k)] += window;
        }
        for (int k = 0; k < kHop; ++k) {
            const int index = std::min(length - 1, best + kHop + k);
            previousTail[static_cast<size_t>(k)] = input[static_cast<size_t>(index)];
        }
        synthesisPosition += kHop;
        analysisPosition += static_cast<double>(kHop) * stretch;
    }

    // Trim and normalize to a constant overlap-add gain.
    int usable = outputCapacity;
    while (usable > 0 && windowSum[static_cast<size_t>(usable - 1)] <= 1e-9) { --usable; }
    std::vector<double> result(static_cast<size_t>(usable), 0.0);
    for (int index = 0; index < usable; ++index) {
        const double window = windowSum[static_cast<size_t>(index)];
        result[static_cast<size_t>(index)] = window > 1e-9
            ? output[static_cast<size_t>(index)] / window : 0.0;
    }
    return result;
}

std::vector<double> resampleCubic(const std::vector<double> &input, double ratio) {
    if (input.empty() || ratio <= 0.0) { return input; }
    const int length = static_cast<int>(input.size());
    const int outputLength = std::max(1, static_cast<int>(std::floor(static_cast<double>(length) / ratio)));
    std::vector<double> output(static_cast<size_t>(outputLength), 0.0);
    auto at = [&](int index) -> double {
        if (index < 0) { index = 0; }
        if (index >= length) { index = length - 1; }
        return input[static_cast<size_t>(index)];
    };
    for (int index = 0; index < outputLength; ++index) {
        const double position = static_cast<double>(index) * ratio;
        const int base = static_cast<int>(std::floor(position));
        const double t = position - static_cast<double>(base);
        const double p0 = at(base - 1);
        const double p1 = at(base);
        const double p2 = at(base + 1);
        const double p3 = at(base + 2);
        const double a = -0.5 * p0 + 1.5 * p1 - 1.5 * p2 + 0.5 * p3;
        const double b = p0 - 2.5 * p1 + 2.0 * p2 - 0.5 * p3;
        const double c = -0.5 * p0 + 0.5 * p2;
        output[static_cast<size_t>(index)] = ((a * t + b) * t + c) * t + p1;
    }
    return output;
}

} // namespace

struct ae_time_pitch {
    TimePitchState state;
};

ae_time_pitch *ae_time_pitch_create(double fs, int channels) {
    if (!(fs >= 8000.0 && fs <= 192000.0) || channels < 1 || channels > 16) { return nullptr; }
    auto *engine = new (std::nothrow) ae_time_pitch();
    if (engine == nullptr) { return nullptr; }
    engine->state.fs = fs;
    engine->state.channels = channels;
    engine->state.input.assign(static_cast<size_t>(channels), {});
    return engine;
}

void ae_time_pitch_destroy(ae_time_pitch *engine) { delete engine; }

void ae_time_pitch_reset(ae_time_pitch *engine) {
    if (engine == nullptr) { return; }
    for (auto &channel : engine->state.input) { channel.clear(); }
    engine->state.renderedOutput.clear();
    engine->state.dirty = true;
}

void ae_time_pitch_set_speed(ae_time_pitch *engine, double speed) {
    if (engine == nullptr) { return; }
    engine->state.speed = std::min(2.0, std::max(0.5, speed));
    engine->state.dirty = true;
}

void ae_time_pitch_set_semitones(ae_time_pitch *engine, double semitones) {
    if (engine == nullptr) { return; }
    engine->state.semitones = std::min(12.0, std::max(-12.0, semitones));
    engine->state.dirty = true;
}

void ae_time_pitch_set_formant_preservation(ae_time_pitch *engine, int enabled) {
    if (engine == nullptr) { return; }
    engine->state.formantPreservation = enabled != 0 ? 1 : 0;
    engine->state.dirty = true;
}

double ae_time_pitch_speed(const ae_time_pitch *engine) {
    return engine == nullptr ? 1.0 : engine->state.speed;
}

double ae_time_pitch_semitones(const ae_time_pitch *engine) {
    return engine == nullptr ? 0.0 : engine->state.semitones;
}

int ae_time_pitch_process(
    ae_time_pitch *engine,
    const double *const *input,
    int input_frames,
    double *const *output,
    int output_capacity
) {
    (void)output;
    (void)output_capacity;
    if (engine == nullptr || input == nullptr || input_frames <= 0) { return 0; }
    TimePitchState &state = engine->state;
    for (int channel = 0; channel < state.channels; ++channel) {
        auto &buffer = state.input[static_cast<size_t>(channel)];
        buffer.reserve(buffer.size() + static_cast<size_t>(input_frames));
        for (int frame = 0; frame < input_frames; ++frame) {
            buffer.push_back(input[channel] != nullptr ? input[channel][frame] : 0.0);
        }
    }
    state.dirty = true;
    return input_frames;
}

int ae_time_pitch_flush(ae_time_pitch *engine, double *const *output, int output_capacity) {
    if (engine == nullptr || output == nullptr || output_capacity <= 0) { return 0; }
    TimePitchState &state = engine->state;
    if (state.dirty) {
        for (auto &channel : state.renderedOutput) { channel.clear(); }
        state.renderedOutput.assign(static_cast<size_t>(state.channels), std::vector<double>{});
        const double pitchRatio = std::pow(2.0, state.semitones / 12.0);
        // A longer intermediate signal (stretch < 1) followed by faster resampling raises pitch
        // while keeping the requested duration.
        const double stretch = state.speed / pitchRatio;
        for (int channel = 0; channel < state.channels; ++channel) {
            const auto stretched = stretchChannel(state.input[static_cast<size_t>(channel)], stretch);
            state.renderedOutput[static_cast<size_t>(channel)] = resampleCubic(stretched, pitchRatio);
        }
        state.dirty = false;
    }
    const size_t available = state.renderedOutput.empty() ? 0 : state.renderedOutput[0].size();
    const int count = static_cast<int>(std::min<size_t>(available, static_cast<size_t>(output_capacity)));
    for (int channel = 0; channel < state.channels; ++channel) {
        if (output[channel] == nullptr) { continue; }
        const auto &source = state.renderedOutput[static_cast<size_t>(channel)];
        const size_t copyCount = std::min<size_t>(source.size(), static_cast<size_t>(count));
        for (size_t index = 0; index < copyCount; ++index) {
            output[channel][index] = source[index];
        }
    }
    // Flush is a drain: each call must consume what it returned, otherwise a caller that loops
    // until it gets zero receives the same first block forever.
    for (auto &channel : state.renderedOutput) {
        if (count > 0 && static_cast<size_t>(count) <= channel.size()) {
            channel.erase(channel.begin(), channel.begin() + count);
        }
    }
    return count;
}
