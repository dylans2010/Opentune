//
//  MIKernels.c
//  MusicIntelligenceKit
//
//  Scalar C kernels. Kept allocation-free and branch-light so they are safe to
//  call from any queue, including inside an incremental learning step.
//

#include "include/MusicIntelligenceCXX/MICore.h"

#include <math.h>
#include <string.h>
#include <stdlib.h>

static const float kEpsilon = 1e-9f;
static const float kNeutral = 0.5f;

float mi_kern_decay(double age_seconds, double half_life_seconds) {
    if (!(half_life_seconds > 0.0)) { return 0.0f; }
    if (!(age_seconds > 0.0)) { return 1.0f; }
    return (float)exp2(-age_seconds / half_life_seconds);
}

float mi_kern_ewma(float current, float sample, float weight, float decay) {
    float prior = fmaxf(0.0f, fminf(1.0f, decay));
    float w = fmaxf(0.0f, fminf(1.0f, weight));
    if (prior + w <= kEpsilon) { return sample; }
    return (current * prior + sample * w) / (prior + w);
}

float mi_kern_beta_mean(float alpha, float beta) {
    float a = fmaxf(alpha, kEpsilon);
    float b = fmaxf(beta, kEpsilon);
    return a / (a + b);
}

float mi_kern_bm25(float idf, float tf, float doc_len, float avg_doc_len, float k1, float b) {
    if (tf <= 0.0f) { return 0.0f; }
    float average = avg_doc_len > kEpsilon ? avg_doc_len : 1.0f;
    float length_norm = 1.0f - b + b * (doc_len / average);
    float denominator = tf + k1 * length_norm;
    if (denominator <= kEpsilon) { return 0.0f; }
    return idf * (tf * (k1 + 1.0f)) / denominator;
}

float mi_kern_cosine(const float *a, const float *b, int32_t n) {
    if (a == NULL || b == NULL || n <= 0) { return 0.0f; }
    float dot = 0.0f, na = 0.0f, nb = 0.0f;
    for (int32_t i = 0; i < n; i++) {
        dot += a[i] * b[i];
        na += a[i] * a[i];
        nb += b[i] * b[i];
    }
    if (na <= kEpsilon || nb <= kEpsilon) { return 0.0f; }
    return dot / sqrtf(na * nb);
}

void mi_kern_cosine_batch(const float *query, const float *matrix, int32_t rows,
                          int32_t dim, float *out) {
    if (query == NULL || matrix == NULL || out == NULL || rows <= 0 || dim <= 0) { return; }
    float nq = 0.0f;
    for (int32_t d = 0; d < dim; d++) { nq += query[d] * query[d]; }
    for (int32_t r = 0; r < rows; r++) {
        const float *row = matrix + (size_t)r * (size_t)dim;
        float dot = 0.0f, nr = 0.0f;
        for (int32_t d = 0; d < dim; d++) {
            dot += query[d] * row[d];
            nr += row[d] * row[d];
        }
        out[r] = (nq <= kEpsilon || nr <= kEpsilon) ? 0.0f : dot / sqrtf(nq * nr);
    }
}

static uint64_t mi_splitmix(uint64_t *state) {
    uint64_t z = (*state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

static double mi_uniform(uint64_t *state) {
    uint64_t x = mi_splitmix(state) >> 11;
    return ((double)x + 0.5) * (1.0 / 9007199254740992.0);
}

static double mi_gamma_sample(double shape, uint64_t *state) {
    if (shape < 1.0) {
        double u = mi_uniform(state);
        return mi_gamma_sample(shape + 1.0, state) * pow(u, 1.0 / fmax(shape, 1e-9));
    }
    double d = shape - 1.0 / 3.0;
    double c = 1.0 / sqrt(9.0 * d);
    for (int attempt = 0; attempt < 64; attempt++) {
        double x, v;
        do {
            double u1 = mi_uniform(state);
            double u2 = mi_uniform(state);
            x = sqrt(-2.0 * log(fmax(u1, 1e-300))) * cos(6.283185307179586 * u2);
            v = 1.0 + c * x;
        } while (v <= 0.0);
        v = v * v * v;
        double u = mi_uniform(state);
        if (log(u) < 0.5 * x * x + d - d * v + d * log(v)) { return d * v; }
    }
    return shape;
}

double mi_kern_beta_sample(float alpha, float beta, uint64_t *state) {
    double a = fmax((double)alpha, 1e-6);
    double b = fmax((double)beta, 1e-6);
    double x = mi_gamma_sample(a, state);
    double y = mi_gamma_sample(b, state);
    if (x + y <= 1e-12) { return 0.5; }
    return x / (x + y);
}

float mi_kern_softmax_inplace(float *values, int32_t n, float temperature) {
    if (values == NULL || n <= 0) { return 0.0f; }
    float t = temperature > kEpsilon ? temperature : 1.0f;
    float maximum = values[0];
    for (int32_t i = 1; i < n; i++) { if (values[i] > maximum) maximum = values[i]; }
    float total = 0.0f;
    for (int32_t i = 0; i < n; i++) {
        float e = expf((values[i] - maximum) / t);
        values[i] = e;
        total += e;
    }
    if (total <= kEpsilon) {
        float uniform = 1.0f / (float)n;
        for (int32_t i = 0; i < n; i++) { values[i] = uniform; }
        return total;
    }
    for (int32_t i = 0; i < n; i++) { values[i] /= total; }
    return total;
}

float mi_kern_drift(const float *recent, int32_t recent_count,
                    const float *baseline, int32_t baseline_count) {
    if (recent == NULL || baseline == NULL || recent_count <= 0 || baseline_count <= 0) { return 0.0f; }
    double mean_recent = 0.0, mean_baseline = 0.0;
    for (int32_t i = 0; i < recent_count; i++) { mean_recent += recent[i]; }
    for (int32_t i = 0; i < baseline_count; i++) { mean_baseline += baseline[i]; }
    mean_recent /= recent_count;
    mean_baseline /= baseline_count;
    double variance = 0.0;
    for (int32_t i = 0; i < baseline_count; i++) {
        double delta = baseline[i] - mean_baseline;
        variance += delta * delta;
    }
    variance /= baseline_count;
    double sd = sqrt(variance);
    if (sd < 1e-6) { sd = 1e-6; }
    return (float)fmin(12.0, fabs(mean_recent - mean_baseline) / sd);
}
