#include "ae_acoustics_fdn.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

constexpr double kSpeedOfSound = 343.0;

struct ImageSourceState {
    double width = 10;
    double depth = 12;
    double height = 4;
    int maximumOrder = 2;
};

struct FDNState {
    static constexpr int kLines = 8;
    double fs = 48000;
    int length[kLines] = {0};
    std::vector<double> delay[kLines];
    int index[kLines] = {0};
    double feedback[kLines] = {0};
    double damping[kLines] = {0};
    double lowState[kLines] = {0};
    double preDelayL[2048] = {0};
    double preDelayR[2048] = {0};
    int preDelayLength = 0;
    int preDelayIndex = 0;
    int modulationSamples = 0;
    int modulationPhase = 0;
    double modulationDepth = 0;
    double globalDecay = 1.0;
};

int primeNear(int value) {
    static const int primes[] = {
        331, 337, 347, 349, 353, 359, 367, 373, 379, 383, 389, 397,
        401, 409, 419, 421, 431, 433, 439, 443, 449, 457, 461, 463,
        467, 479, 487, 491, 499, 503, 509, 521, 523, 541, 547, 557,
        563, 569, 571, 577, 587, 593, 599, 601, 607, 613, 617, 619,
        631, 641, 643, 647, 653, 659, 661, 673, 677, 683, 691, 701,
        709, 719, 727, 733, 739, 743, 751, 757, 761, 769, 773, 787,
        797, 809, 811, 821, 823, 827, 829, 839, 853, 857, 859, 863,
        877, 881, 883, 887, 907, 911, 919, 929, 937, 941, 947, 953,
        967, 971, 977, 983, 991, 997, 1009, 1013, 1019, 1021, 1031,
        1033, 1039, 1049, 1051, 1061, 1063, 1069, 1087, 1091, 1093,
        1097, 1103, 1109, 1117, 1123, 1129, 1151, 1153, 1163, 1171,
        1181, 1187, 1193, 1201, 1213, 1217, 1223, 1229, 1231, 1237,
        1249, 1259, 1277, 1279, 1283, 1289, 1291, 1297, 1301, 1303,
        1307, 1319, 1321, 1327, 1361, 1367, 1373, 1381, 1399, 1409,
        1423, 1427, 1429, 1433, 1439, 1447, 1451, 1453, 1459, 1471,
        1481, 1483, 1487, 1489, 1493, 1499, 1511, 1523, 1531, 1543,
        1549, 1553, 1559, 1567, 1571, 1579, 1583, 1597, 1601, 1607,
        1609, 1613, 1619, 1621, 1627, 1637, 1657, 1663, 1667, 1669,
        1693, 1697, 1699, 1709, 1721, 1723, 1733, 1741, 1747, 1753,
        1759, 1777, 1783, 1787, 1789, 1801, 1811, 1823, 1831, 1847,
        1861, 1867, 1871, 1873, 1877, 1879, 1889, 1901, 1907, 1913,
        1931, 1933, 1949, 1951, 1973, 1979, 1987, 1993, 1997, 1999,
        2003, 2011, 2017, 2027, 2029, 2039, 2053, 2063, 2069, 2081,
        2083, 2087, 2089, 2099, 2111, 2113, 2129, 2131, 2137, 2141,
        2143, 2153, 2161, 2179, 2203, 2207, 2213, 2221, 2237, 2239,
        2243, 2251, 2267, 2269, 2273, 2281, 2287, 2293, 2297, 2309,
    };
    int best = primes[0];
    int bestDistance = 1 << 30;
    for (int prime : primes) {
        const int distance = std::abs(prime - value);
        if (distance < bestDistance) { bestDistance = distance; best = prime; }
    }
    return best;
}

} // namespace

struct ae_image_source {
    ImageSourceState state;
};

ae_image_source *ae_image_source_create(double width, double depth, double height, int maximum_order) {
    if (!(width > 0.5 && depth > 0.5 && height > 0.5)) { return nullptr; }
    if (maximum_order < 1 || maximum_order > 3) { return nullptr; }
    auto *model = new (std::nothrow) ae_image_source();
    if (model == nullptr) { return nullptr; }
    model->state.width = width;
    model->state.depth = depth;
    model->state.height = height;
    model->state.maximumOrder = maximum_order;
    return model;
}

void ae_image_source_destroy(ae_image_source *model) { delete model; }

int ae_image_source_generate(
    const ae_image_source *model,
    double source_x, double source_y, double source_z,
    double listener_x, double listener_y, double listener_z,
    double wall_absorption,
    ae_early_reflection *out,
    int capacity
) {
    if (model == nullptr || out == nullptr || capacity <= 0) { return -1; }
    const auto &state = model->state;
    const double absorption = std::min(0.999, std::max(0.0, wall_absorption));
    std::vector<ae_early_reflection> reflections;

    const double sizes[3] = {state.width, state.depth, state.height};
    const double source[3] = {
        std::min(std::max(source_x, 0.0), state.width),
        std::min(std::max(source_y, 0.0), state.depth),
        std::min(std::max(source_z, 0.0), state.height),
    };
    const double listener[3] = {
        std::min(std::max(listener_x, 0.0), state.width),
        std::min(std::max(listener_y, 0.0), state.depth),
        std::min(std::max(listener_z, 0.0), state.height),
    };

    const int order = state.maximumOrder;
    for (int nx = -order; nx <= order; ++nx) {
        for (int ny = -order; ny <= order; ++ny) {
            for (int nz = -order; nz <= order; ++nz) {
                if (std::abs(nx) + std::abs(ny) + std::abs(nz) > order) { continue; }
                double image[3];
                int wallHits = 0;
                const int indices[3] = {nx, ny, nz};
                for (int axis = 0; axis < 3; ++axis) {
                    const double size = sizes[axis];
                    const int n = indices[axis];
                    double coordinate = 2.0 * static_cast<double>(n) * size
                        + (n % 2 == 0 ? source[axis] : -source[axis]);
                    image[axis] = coordinate;
                    wallHits += std::abs(n);
                }
                const double dx = image[0] - listener[0];
                const double dy = image[1] - listener[1];
                const double dz = image[2] - listener[2];
                const double distance = std::sqrt(dx * dx + dy * dy + dz * dz);
                if (distance < 0.05) { continue; }
                ae_early_reflection reflection;
                reflection.delay_seconds = distance / kSpeedOfSound;
                reflection.gain = std::pow(absorption, wallHits) / std::max(0.5, distance);
                reflection.reflection_order = wallHits;
                reflection.elevation_deg = std::asin(std::max(-1.0, std::min(1.0, dz / distance))) * 180.0 / M_PI;
                reflection.azimuth_deg = std::atan2(dx, -dy) * 180.0 / M_PI;
                reflections.push_back(reflection);
            }
        }
    }
    std::sort(reflections.begin(), reflections.end(), [](const ae_early_reflection &a, const ae_early_reflection &b) {
        return a.delay_seconds < b.delay_seconds;
    });
    const int count = std::min(capacity, static_cast<int>(reflections.size()));
    for (int index = 0; index < count; ++index) { out[index] = reflections[static_cast<size_t>(index)]; }
    return count;
}

// ── FDN ─────────────────────────────────────────────────────────────────────

struct ae_fdn_reverb {
    FDNState state;
};

ae_fdn_reverb *ae_fdn_reverb_create(
    double fs,
    double rt60_low,
    double rt60_mid,
    double rt60_high,
    double room_scale,
    double modulation_depth
) {
    if (!(fs >= 8000.0 && fs <= 192000.0)) { return nullptr; }
    if (!(rt60_mid > 0.05 && rt60_mid < 30.0)) { return nullptr; }
    auto *reverb = new (std::nothrow) ae_fdn_reverb();
    if (reverb == nullptr) { return nullptr; }
    FDNState &state = reverb->state;
    state.fs = fs;
    const double scale = std::min(3.0, std::max(0.25, room_scale));
    const double base = fs / 48000.0;
    static const int baseLengths[FDNState::kLines] = {997, 1153, 1321, 1489, 1693, 1861, 2039, 2203};
    for (int line = 0; line < FDNState::kLines; ++line) {
        const int length = primeNear(static_cast<int>(std::lround(baseLengths[line] * base * scale)));
        state.length[line] = std::max(64, length);
        state.delay[line].assign(static_cast<size_t>(state.length[line]), 0.0);
        state.index[line] = 0;
        const double delaySeconds = static_cast<double>(state.length[line]) / fs;
        const double gain = std::pow(10.0, -3.0 * delaySeconds / std::max(0.05, rt60_mid));
        state.feedback[line] = std::min(0.9995, std::max(0.0, gain));
        const double highGain = std::pow(10.0, -3.0 * delaySeconds / std::max(0.05, rt60_high));
        state.damping[line] = std::min(0.95, std::max(0.0, 1.0 - highGain / std::max(1e-6, gain)));
    }
    state.globalDecay = std::pow(10.0, -3.0 / (std::max(0.1, rt60_mid) * fs));
    (void)rt60_low;
    state.preDelayLength = std::min(2048, std::max(1, static_cast<int>(fs * 0.02)));
    state.modulationDepth = std::min(1.0, std::max(0.0, modulation_depth));
    state.modulationSamples = std::max(1, static_cast<int>(fs * 0.0015));
    return reverb;
}

void ae_fdn_reverb_destroy(ae_fdn_reverb *reverb) { delete reverb; }

void ae_fdn_reverb_reset(ae_fdn_reverb *reverb) {
    if (reverb == nullptr) { return; }
    FDNState &state = reverb->state;
    for (int line = 0; line < FDNState::kLines; ++line) {
        std::fill(state.delay[line].begin(), state.delay[line].end(), 0.0);
        state.index[line] = 0;
        state.lowState[line] = 0;
    }
    std::fill(state.preDelayL, state.preDelayL + 2048, 0.0);
    std::fill(state.preDelayR, state.preDelayR + 2048, 0.0);
    state.preDelayIndex = 0;
    state.modulationPhase = 0;
}

namespace {
// Normalized 8x8 Hadamard matrix (orthogonal, unitary).
double hadamardSign(int row, int column) {
    int value = row & column;
    int parity = 0;
    while (value != 0) { parity ^= (value & 1); value >>= 1; }
    return parity == 0 ? 0.35355339059327373 : -0.35355339059327373;
}
}

void ae_fdn_reverb_process(
    ae_fdn_reverb *reverb,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
) {
    if (reverb == nullptr || left_in == nullptr || right_in == nullptr ||
        left_out == nullptr || right_out == nullptr || frames <= 0) {
        return;
    }
    FDNState &state = reverb->state;
    for (int frame = 0; frame < frames; ++frame) {
        const double inputL = left_in[frame];
        const double inputR = right_in[frame];

        // Pre-delay.
        const int preRead = (state.preDelayIndex + 1) % state.preDelayLength;
        const double delayedL = state.preDelayL[preRead];
        const double delayedR = state.preDelayR[preRead];
        state.preDelayL[state.preDelayIndex] = inputL;
        state.preDelayR[state.preDelayIndex] = inputR;
        state.preDelayIndex = preRead % state.preDelayLength;

        double taps[FDNState::kLines];
        for (int line = 0; line < FDNState::kLines; ++line) {
            int readIndex = state.index[line];
            if (state.modulationDepth > 0.0) {
                const int modulation = static_cast<int>(std::sin(
                    static_cast<double>(state.modulationPhase + line * 97) * 2.0 * M_PI
                    / static_cast<double>(state.modulationSamples)) * state.modulationDepth * 4.0);
                readIndex = (readIndex + modulation + state.length[line] * 2) % state.length[line];
            }
            const double value = state.delay[line][static_cast<size_t>(readIndex)];
            // High-frequency damping via a one-pole lowpass; damping 0 is a passthrough.
            state.lowState[line] += (1.0 - state.damping[line]) * (value - state.lowState[line]);
            taps[line] = state.lowState[line] * state.feedback[line];
        }
        state.modulationPhase = (state.modulationPhase + 1) % state.modulationSamples;

        const double injection = 0.5 * (delayedL + delayedR);
        double feedback[FDNState::kLines];
        for (int row = 0; row < FDNState::kLines; ++row) {
            double sum = 0.0;
            for (int column = 0; column < FDNState::kLines; ++column) {
                sum += hadamardSign(row, column) * taps[column];
            }
            feedback[row] = sum * state.globalDecay + injection * (row % 2 == 0 ? 0.5 : -0.5);
        }
        for (int line = 0; line < FDNState::kLines; ++line) {
            state.delay[line][static_cast<size_t>(state.index[line])] = feedback[line];
            state.index[line] = (state.index[line] + 1) % state.length[line];
        }

        double wetL = 0.0;
        double wetR = 0.0;
        for (int line = 0; line < FDNState::kLines; ++line) {
            const double value = state.delay[line][static_cast<size_t>(state.index[line])];
            if (line % 2 == 0) { wetL += value; } else { wetR += value; }
        }
        left_out[frame] = wetL * 0.5;
        right_out[frame] = wetR * 0.5;
    }
}
