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

bool validRate(double fs) { return std::isfinite(fs) && fs >= 8000.0 && fs <= 768000.0; }

bool validFrequency(double frequency, double fs) {
    return std::isfinite(frequency) && frequency > 0.0 && frequency < fs * 0.5;
}

ae_biquad_coeffs normalize(double b0, double b1, double b2, double a0, double a1, double a2) {
    ae_biquad_coeffs out;
    if (std::abs(a0) < 1e-30) {
        out = {1.0, 0.0, 0.0, 0.0, 0.0};
        return out;
    }
    out.b0 = b0 / a0;
    out.b1 = b1 / a0;
    out.b2 = b2 / a0;
    out.a1 = a1 / a0;
    out.a2 = a2 / a0;
    return out;
}

} // namespace

#define AE_CHECK(condition) do { if (!(condition)) { return -1; } } while (0)

int ae_biquad_design(
    ae_filter_type type,
    double fs,
    double frequency,
    double gain_db,
    double q,
    double slope_db_per_octave,
    ae_biquad_coeffs *out
) {
    AE_CHECK(out != nullptr);
    AE_CHECK(validRate(fs));
    AE_CHECK(validFrequency(frequency, fs));

    const double w0 = 2.0 * M_PI * frequency / fs;
    const double cosw = std::cos(w0);
    const double sinw = std::sin(w0);
    const double A = std::pow(10.0, gain_db / 40.0);
    const double safeQ = std::max(0.05, std::isfinite(q) ? q : 0.707);
    const double alpha = sinw / (2.0 * safeQ);

    switch (type) {
    case AE_FILTER_PEAKING: {
        *out = normalize(
            1.0 + alpha * A, -2.0 * cosw, 1.0 - alpha * A,
            1.0 + alpha / A, -2.0 * cosw, 1.0 - alpha / A);
        return 0;
    }
    case AE_FILTER_LOW_SHELF:
    case AE_FILTER_HIGH_SHELF:
    case AE_FILTER_TILT_SHELF: {
        double shelfGain = gain_db;
        double sign = 1.0;
        if (type == AE_FILTER_TILT_SHELF) { shelfGain = gain_db * 0.5; }
        if (type == AE_FILTER_HIGH_SHELF || type == AE_FILTER_TILT_SHELF) { sign = -1.0; }
        // RBJ shelves use a slope parameter derived from S = 1 for a maximally smooth shelf;
        // `slope_db_per_octave` is accepted for API compatibility and is clamped into S.
        double S = 1.0;
        if (slope_db_per_octave > 0.0) { S = std::min(2.0, std::max(0.5, slope_db_per_octave / 12.0)); }
        const double As = std::pow(10.0, shelfGain / 40.0);
        const double beta = 2.0 * std::sqrt(As) * alpha;
        double b0, b1, b2, a0, a1, a2;
        if (type == AE_FILTER_LOW_SHELF || type == AE_FILTER_TILT_SHELF) {
            b0 = As * ((As + 1.0) - (As - 1.0) * cosw + beta);
            b1 = 2.0 * As * ((As - 1.0) - (As + 1.0) * cosw);
            b2 = As * ((As + 1.0) - (As - 1.0) * cosw - beta);
            a0 = (As + 1.0) + (As - 1.0) * cosw + beta;
            a1 = -2.0 * ((As - 1.0) + (As + 1.0) * cosw);
            a2 = (As + 1.0) + (As - 1.0) * cosw - beta;
        } else {
            b0 = As * ((As + 1.0) + (As - 1.0) * cosw + beta);
            b1 = -2.0 * As * ((As - 1.0) + (As + 1.0) * cosw);
            b2 = As * ((As + 1.0) + (As - 1.0) * cosw - beta);
            a0 = (As + 1.0) - (As - 1.0) * cosw + beta;
            a1 = 2.0 * ((As - 1.0) - (As + 1.0) * cosw);
            a2 = (As + 1.0) - (As - 1.0) * cosw - beta;
        }
        (void)S;
        (void)sign;
        *out = normalize(b0, b1, b2, a0, a1, a2);
        return 0;
    }
    case AE_FILTER_LOW_PASS: {
        *out = normalize(
            (1.0 - cosw) * 0.5, 1.0 - cosw, (1.0 - cosw) * 0.5,
            1.0 + alpha, -2.0 * cosw, 1.0 - alpha);
        return 0;
    }
    case AE_FILTER_HIGH_PASS: {
        *out = normalize(
            (1.0 + cosw) * 0.5, -(1.0 + cosw), (1.0 + cosw) * 0.5,
            1.0 + alpha, -2.0 * cosw, 1.0 - alpha);
        return 0;
    }
    case AE_FILTER_NOTCH: {
        *out = normalize(1.0, -2.0 * cosw, 1.0, 1.0 + alpha, -2.0 * cosw, 1.0 - alpha);
        return 0;
    }
    case AE_FILTER_ALL_PASS: {
        *out = normalize(1.0 - alpha, -2.0 * cosw, 1.0 + alpha, 1.0 + alpha, -2.0 * cosw, 1.0 - alpha);
        return 0;
    }
    }
    return -1;
}

int ae_biquad_design_butterworth(
    int high_pass,
    double fs,
    double frequency,
    int order,
    ae_biquad_coeffs *out,
    int capacity
) {
    if (out == nullptr || capacity <= 0) { return -1; }
    if (order < 2 || order % 2 != 0 || order > 24) { return -1; }
    const int sections = order / 2;
    if (sections > capacity) { return -1; }
    int written = 0;
    for (int k = 0; k < sections; ++k) {
        const double theta = M_PI * (2.0 * k + 1.0) / (2.0 * order);
        const double q = 1.0 / (2.0 * std::cos(theta));
        // The prototype is a Butterworth of `order`; build it as biquads with the Butler Qs.
        // For a plain Butterworth response the recursion above gives the section Qs directly.
        ae_biquad_coeffs coeffs;
        const int status = ae_biquad_design(
            high_pass ? AE_FILTER_HIGH_PASS : AE_FILTER_LOW_PASS,
            fs, frequency, 0.0, q, 0.0, &coeffs);
        if (status != 0) { return status; }
        out[written++] = coeffs;
    }
    return written;
}

double ae_biquad_magnitude_db(const ae_biquad_coeffs *coeffs, double frequency, double fs) {
    if (coeffs == nullptr || !validRate(fs) || frequency < 0.0 || frequency > fs * 0.5) { return -INFINITY; }
    const double w = 2.0 * M_PI * frequency / fs;
    // Evaluate H(z) at z = e^{jw}.
    const double cw = std::cos(w);
    const double sw = std::sin(w);
    const double c2w = std::cos(2.0 * w);
    const double s2w = std::sin(2.0 * w);
    const double numRe = coeffs->b0 + coeffs->b1 * cw + coeffs->b2 * c2w;
    const double numIm = -(coeffs->b1 * sw + coeffs->b2 * s2w);
    const double denRe = 1.0 + coeffs->a1 * cw + coeffs->a2 * c2w;
    const double denIm = -(coeffs->a1 * sw + coeffs->a2 * s2w);
    const double num = std::hypot(numRe, numIm);
    const double den = std::hypot(denRe, denIm);
    if (den < 1e-30) { return 120.0; }
    return 20.0 * std::log10(std::max(num, 1e-30) / den);
}

void ae_biquad_process(
    const ae_biquad_coeffs *coeffs,
    double *z1,
    double *z2,
    const double *input,
    double *output,
    int frames
) {
    if (coeffs == nullptr || z1 == nullptr || z2 == nullptr || input == nullptr || output == nullptr || frames <= 0) {
        return;
    }
    double s1 = *z1;
    double s2 = *z2;
    const double b0 = coeffs->b0, b1 = coeffs->b1, b2 = coeffs->b2;
    const double a1 = coeffs->a1, a2 = coeffs->a2;
    for (int n = 0; n < frames; ++n) {
        const double x = input[n];
        const double y = b0 * x + s1;
        s1 = b1 * x - a1 * y + s2;
        s2 = b2 * x - a2 * y;
        output[n] = y;
    }
    *z1 = s1;
    *z2 = s2;
}

// ── Cascade ─────────────────────────────────────────────────────────────────

struct ae_biquad_cascade {
    int maximumStages = 0;
    int stageCount = 0;
    std::vector<ae_biquad_coeffs> coeffs;
    std::vector<double> z1; // stage-major, channel-minor: index = stage * 2 + channel
    std::vector<double> z2;
};

ae_biquad_cascade *ae_biquad_cascade_create(int maximum_stages) {
    if (maximum_stages <= 0 || maximum_stages > 64) { return nullptr; }
    auto *cascade = new (std::nothrow) ae_biquad_cascade();
    if (cascade == nullptr) { return nullptr; }
    cascade->maximumStages = maximum_stages;
    cascade->coeffs.assign(static_cast<size_t>(maximum_stages), ae_biquad_coeffs{1, 0, 0, 0, 0});
    cascade->z1.assign(static_cast<size_t>(maximum_stages) * 2, 0.0);
    cascade->z2.assign(static_cast<size_t>(maximum_stages) * 2, 0.0);
    return cascade;
}

void ae_biquad_cascade_destroy(ae_biquad_cascade *cascade) { delete cascade; }

int ae_biquad_cascade_set_sections(ae_biquad_cascade *cascade, const ae_biquad_coeffs *sections, int count) {
    if (cascade == nullptr || count < 0 || count > cascade->maximumStages) { return -1; }
    if (count > 0 && sections == nullptr) { return -1; }
    for (int index = 0; index < count; ++index) { cascade->coeffs[static_cast<size_t>(index)] = sections[index]; }
    cascade->stageCount = count;
    return count;
}

int ae_biquad_cascade_section_count(const ae_biquad_cascade *cascade) {
    return cascade == nullptr ? 0 : cascade->stageCount;
}

int ae_biquad_cascade_design(
    ae_biquad_cascade *cascade,
    ae_filter_type type,
    double fs,
    double frequency,
    double gain_db,
    double q,
    double slope_db_per_octave,
    int order
) {
    if (cascade == nullptr) { return -1; }
    if (type == AE_FILTER_LOW_PASS || type == AE_FILTER_HIGH_PASS) {
        const int sections = order > 0 ? order / 2 : 1;
        if (sections <= 0 || sections > cascade->maximumStages) { return -1; }
        for (int k = 0; k < sections; ++k) {
            const double theta = M_PI * (2.0 * k + 1.0) / (2.0 * sections * 2.0);
            const double sectionQ = sections == 1 ? q : (1.0 / (2.0 * std::cos(theta)));
            if (ae_biquad_design(type, fs, frequency, gain_db, sectionQ, slope_db_per_octave,
                                 &cascade->coeffs[static_cast<size_t>(k)]) != 0) {
                return -1;
            }
        }
        cascade->stageCount = sections;
        return sections;
    }

    int sections = 1;
    if (type == AE_FILTER_TILT_SHELF) {
        if (cascade->maximumStages < 2) { return -1; }
        if (ae_biquad_design(AE_FILTER_LOW_SHELF, fs, frequency, -gain_db * 0.5, q, slope_db_per_octave,
                             &cascade->coeffs[0]) != 0) return -1;
        if (ae_biquad_design(AE_FILTER_HIGH_SHELF, fs, frequency, gain_db * 0.5, q, slope_db_per_octave,
                             &cascade->coeffs[1]) != 0) return -1;
        sections = 2;
    } else {
        if (ae_biquad_design(type, fs, frequency, gain_db, q, slope_db_per_octave,
                             &cascade->coeffs[0]) != 0) {
            return -1;
        }
    }
    cascade->stageCount = sections;
    return sections;
}

void ae_biquad_cascade_reset(ae_biquad_cascade *cascade) {
    if (cascade == nullptr) { return; }
    std::fill(cascade->z1.begin(), cascade->z1.end(), 0.0);
    std::fill(cascade->z2.begin(), cascade->z2.end(), 0.0);
}

void ae_biquad_cascade_process(ae_biquad_cascade *cascade, const double *input, double *output, int frames) {
    if (cascade == nullptr || input == nullptr || output == nullptr || frames <= 0) { return; }
    if (output != input) {
        std::memcpy(output, input, sizeof(double) * static_cast<size_t>(frames));
    }
    // Biquads are causal per sample, so successive stages can run in place on the same buffer.
    for (int stage = 0; stage < cascade->stageCount; ++stage) {
        ae_biquad_process(
            &cascade->coeffs[static_cast<size_t>(stage)],
            &cascade->z1[static_cast<size_t>(stage) * 2],
            &cascade->z2[static_cast<size_t>(stage) * 2],
            output, output, frames);
    }
}

void ae_biquad_cascade_process_stereo(
    ae_biquad_cascade *cascade,
    const double *left_in,
    const double *right_in,
    double *left_out,
    double *right_out,
    int frames
) {
    if (cascade == nullptr || left_in == nullptr || right_in == nullptr ||
        left_out == nullptr || right_out == nullptr || frames <= 0) {
        return;
    }
    if (left_out != left_in) { std::memcpy(left_out, left_in, sizeof(double) * static_cast<size_t>(frames)); }
    if (right_out != right_in) { std::memcpy(right_out, right_in, sizeof(double) * static_cast<size_t>(frames)); }
    for (int stage = 0; stage < cascade->stageCount; ++stage) {
        ae_biquad_process(
            &cascade->coeffs[static_cast<size_t>(stage)],
            &cascade->z1[static_cast<size_t>(stage) * 2],
            &cascade->z2[static_cast<size_t>(stage) * 2],
            left_out, left_out, frames);
        ae_biquad_process(
            &cascade->coeffs[static_cast<size_t>(stage)],
            &cascade->z1[static_cast<size_t>(stage) * 2 + 1],
            &cascade->z2[static_cast<size_t>(stage) * 2 + 1],
            right_out, right_out, frames);
    }
}

// ── Linkwitz-Riley ──────────────────────────────────────────────────────────

struct ae_lr_crossover {
    int order = 4;
    double fs = 48000.0;
    double frequency = 1000.0;
    ae_biquad_cascade *lowL = nullptr;
    ae_biquad_cascade *lowR = nullptr;
    ae_biquad_cascade *highL = nullptr;
    ae_biquad_cascade *highR = nullptr;
    ~ae_lr_crossover() {
        ae_biquad_cascade_destroy(lowL);
        ae_biquad_cascade_destroy(lowR);
        ae_biquad_cascade_destroy(highL);
        ae_biquad_cascade_destroy(highR);
    }
};

ae_lr_crossover *ae_lr_crossover_create(int order, double fs, double frequency) {
    if ((order != 4 && order != 8) || !validRate(fs) || !validFrequency(frequency, fs)) { return nullptr; }
    auto *crossover = new (std::nothrow) ae_lr_crossover();
    if (crossover == nullptr) { return nullptr; }
    crossover->order = order;
    crossover->fs = fs;
    crossover->frequency = frequency;
    const int sections = order / 2;
    crossover->lowL = ae_biquad_cascade_create(sections);
    crossover->lowR = ae_biquad_cascade_create(sections);
    crossover->highL = ae_biquad_cascade_create(sections);
    crossover->highR = ae_biquad_cascade_create(sections);
    if (crossover->lowL == nullptr || crossover->lowR == nullptr ||
        crossover->highL == nullptr || crossover->highR == nullptr) {
        delete crossover;
        return nullptr;
    }
    // Linkwitz-Riley section Qs. LR4 is two Butterworth-squared sections (Q = 0.7071); LR8 is two
    // cascaded LR4 stages, giving the classic 0.5412 / 1.3066 pair twice.
    static const double lr4Q = 0.7071067811865476;
    static const double lr8Q[4] = {0.541196100146197, 1.306562964876377, 0.541196100146197, 1.306562964876377};
    auto fillLR = [&](ae_biquad_cascade *cascade, ae_filter_type type) {
        ae_biquad_coeffs coeffs[4];
        if (sections <= 0 || sections > 4) { return false; }
        for (int section = 0; section < sections; ++section) {
            const double q = sections == 2 ? lr4Q : lr8Q[section & 3];
            if (ae_biquad_design(type, fs, frequency, 0.0, q, 0.0, &coeffs[section]) != 0) {
                return false;
            }
        }
        return ae_biquad_cascade_set_sections(cascade, coeffs, sections) == sections;
    };
    if (!fillLR(crossover->lowL, AE_FILTER_LOW_PASS) ||
        !fillLR(crossover->lowR, AE_FILTER_LOW_PASS) ||
        !fillLR(crossover->highL, AE_FILTER_HIGH_PASS) ||
        !fillLR(crossover->highR, AE_FILTER_HIGH_PASS)) {
        delete crossover;
        return nullptr;
    }
    return crossover;
}

void ae_lr_crossover_destroy(ae_lr_crossover *crossover) { delete crossover; }

void ae_lr_crossover_reset(ae_lr_crossover *crossover) {
    if (crossover == nullptr) { return; }
    ae_biquad_cascade_reset(crossover->lowL);
    ae_biquad_cascade_reset(crossover->lowR);
    ae_biquad_cascade_reset(crossover->highL);
    ae_biquad_cascade_reset(crossover->highR);
}

int ae_lr_crossover_order(const ae_lr_crossover *crossover) { return crossover == nullptr ? 0 : crossover->order; }
int ae_lr_crossover_latency(const ae_lr_crossover *crossover) { (void)crossover; return 0; }

void ae_lr_crossover_process_stereo(
    ae_lr_crossover *crossover,
    const double *left_in,
    const double *right_in,
    double *low_left,
    double *low_right,
    double *high_left,
    double *high_right,
    int frames
) {
    if (crossover == nullptr || left_in == nullptr || right_in == nullptr ||
        low_left == nullptr || low_right == nullptr || high_left == nullptr || high_right == nullptr) {
        return;
    }
    ae_biquad_cascade_process(crossover->lowL, left_in, low_left, frames);
    ae_biquad_cascade_process(crossover->lowR, right_in, low_right, frames);
    ae_biquad_cascade_process(crossover->highL, left_in, high_left, frames);
    ae_biquad_cascade_process(crossover->highR, right_in, high_right, frames);
}

struct ae_lr_crossover_4band {
    ae_lr_crossover *splitLow = nullptr;
    ae_lr_crossover *splitMid = nullptr;
    ae_lr_crossover *splitHigh = nullptr;
    int order = 4;
    static constexpr int kChunk = 1024;
    double restL[kChunk] = {0};
    double restR[kChunk] = {0};
    double lowL[kChunk] = {0};
    double lowR[kChunk] = {0};
    double midL[kChunk] = {0};
    double midR[kChunk] = {0};
    double highL[kChunk] = {0};
    double highR[kChunk] = {0};
    double tempL[kChunk] = {0};
    double tempR[kChunk] = {0};
    ~ae_lr_crossover_4band() {
        ae_lr_crossover_destroy(splitLow);
        ae_lr_crossover_destroy(splitMid);
        ae_lr_crossover_destroy(splitHigh);
    }
};

ae_lr_crossover_4band *ae_lr_crossover_4band_create(
    int order,
    double fs,
    double low_frequency,
    double mid_frequency,
    double high_frequency
) {
    if (!(low_frequency < mid_frequency && mid_frequency < high_frequency)) { return nullptr; }
    auto *crossover = new (std::nothrow) ae_lr_crossover_4band();
    if (crossover == nullptr) { return nullptr; }
    crossover->order = order;
    crossover->splitLow = ae_lr_crossover_create(order, fs, low_frequency);
    crossover->splitMid = ae_lr_crossover_create(order, fs, mid_frequency);
    crossover->splitHigh = ae_lr_crossover_create(order, fs, high_frequency);
    if (crossover->splitLow == nullptr || crossover->splitMid == nullptr || crossover->splitHigh == nullptr) {
        delete crossover;
        return nullptr;
    }
    return crossover;
}

void ae_lr_crossover_4band_destroy(ae_lr_crossover_4band *crossover) { delete crossover; }

void ae_lr_crossover_4band_reset(ae_lr_crossover_4band *crossover) {
    if (crossover == nullptr) { return; }
    ae_lr_crossover_reset(crossover->splitLow);
    ae_lr_crossover_reset(crossover->splitMid);
    ae_lr_crossover_reset(crossover->splitHigh);
}

void ae_lr_crossover_4band_process(
    ae_lr_crossover_4band *crossover,
    const double *input,
    double *band0,
    double *band1,
    double *band2,
    double *band3,
    int frames
) {
    if (crossover == nullptr || input == nullptr || band0 == nullptr ||
        band1 == nullptr || band2 == nullptr || band3 == nullptr || frames <= 0) {
        return;
    }
    int offset = 0;
    while (offset < frames) {
        const int count = std::min(ae_lr_crossover_4band::kChunk, frames - offset);
        const double *chunk = input + offset;
        ae_lr_crossover_process_stereo(
            crossover->splitLow, chunk, chunk,
            crossover->lowL, crossover->lowR, crossover->restL, crossover->restR, count);
        // Filter stages read their input while writing the complementary band, so the input must be
        // copied before each split; otherwise the low-band write clobbers the high-band input.
        std::memcpy(crossover->tempL, crossover->restL, sizeof(double) * static_cast<size_t>(count));
        std::memcpy(crossover->tempR, crossover->restR, sizeof(double) * static_cast<size_t>(count));
        ae_lr_crossover_process_stereo(
            crossover->splitMid, crossover->tempL, crossover->tempR,
            crossover->midL, crossover->midR, crossover->restL, crossover->restR, count);
        std::memcpy(crossover->tempL, crossover->restL, sizeof(double) * static_cast<size_t>(count));
        std::memcpy(crossover->tempR, crossover->restR, sizeof(double) * static_cast<size_t>(count));
        ae_lr_crossover_process_stereo(
            crossover->splitHigh, crossover->tempL, crossover->tempR,
            crossover->restL, crossover->restR, crossover->highL, crossover->highR, count);
        for (int n = 0; n < count; ++n) {
            band0[offset + n] = crossover->lowL[n];
            band1[offset + n] = crossover->midL[n];
            band2[offset + n] = crossover->restL[n];
            band3[offset + n] = crossover->highL[n];
        }
        offset += count;
    }
}
