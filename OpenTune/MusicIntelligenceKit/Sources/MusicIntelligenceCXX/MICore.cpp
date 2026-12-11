//
//  MICore.cpp
//  MusicIntelligenceKit
//
//  C++17 implementations of the preference model, approximate nearest-neighbour
//  index and selection algorithms. Everything is bounded, deterministic for a
//  given seed, and free of I/O so the caller keeps full control of privacy.
//

#include "include/MusicIntelligenceCXX/MICore.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <numeric>
#include <unordered_set>
#include <vector>

namespace {

constexpr float kNeutral = 0.5f;
constexpr float kEpsilon = 1e-9f;

inline float clamp01(float value) {
    if (!(value == value)) { return 0.0f; }
    return value < 0.0f ? 0.0f : (value > 1.0f ? 1.0f : value);
}

inline int popcount64(uint64_t value) { return __builtin_popcountll(value); }

uint64_t splitmix(uint64_t *state) {
    uint64_t z = (*state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

} // namespace

// MARK: - Preference model

struct mi_preference {
    int32_t count = 0;
    double half_life = 0.0;
    double last_decay = 0.0;
    std::vector<float> values;
    std::vector<float> confidence;
};

mi_preference *mi_pref_create(int32_t count, double half_life_seconds) {
    if (count <= 0) { return nullptr; }
    auto *model = new (std::nothrow) mi_preference();
    if (model == nullptr) { return nullptr; }
    model->count = count;
    model->half_life = half_life_seconds > 0.0 ? half_life_seconds : 0.0;
    model->values.assign((size_t)count, kNeutral);
    model->confidence.assign((size_t)count, 0.0f);
    model->last_decay = 0.0;
    return model;
}

void mi_pref_destroy(mi_preference *preference) { delete preference; }

void mi_pref_decay(mi_preference *preference, double now) {
    if (preference == nullptr) { return; }
    if (preference->last_decay <= 0.0) { preference->last_decay = now; return; }
    if (!(now > preference->last_decay)) { return; }
    double age = now - preference->last_decay;
    preference->last_decay = now;
    if (preference->half_life <= 0.0) { return; }
    float factor = mi_kern_decay(age, preference->half_life);
    if (factor >= 0.9999f) { return; }
    for (int32_t i = 0; i < preference->count; i++) {
        preference->values[(size_t)i] = kNeutral + (preference->values[(size_t)i] - kNeutral) * factor;
        preference->confidence[(size_t)i] *= factor;
    }
}

void mi_pref_observe(mi_preference *preference, int32_t index, float reward, float weight) {
    if (preference == nullptr || index < 0 || index >= preference->count) { return; }
    float w = clamp01(weight) * 0.35f;          // one interaction never dominates
    if (w <= kEpsilon) { return; }
    float r = clamp01(reward);
    size_t slot = (size_t)index;
    float retained = preference->confidence[slot];
    // A neutral prior keeps a single interaction near 0.5; the prior mass fades
    // as confidence grows, so repeated evidence can reach certainty.
    float prior_mass = 0.8f * (1.0f - retained);
    float denominator = retained + prior_mass + w;
    preference->values[slot] = (preference->values[slot] * retained + kNeutral * prior_mass + r * w) / denominator;
    preference->confidence[slot] = clamp01(retained + w * (1.0f - retained) * 0.5f + 0.02f);
}

float mi_pref_value(const mi_preference *preference, int32_t index) {
    if (preference == nullptr || index < 0 || index >= preference->count) { return kNeutral; }
    return preference->values[(size_t)index];
}

float mi_pref_confidence(const mi_preference *preference, int32_t index) {
    if (preference == nullptr || index < 0 || index >= preference->count) { return 0.0f; }
    return preference->confidence[(size_t)index];
}

void mi_pref_export(const mi_preference *preference, float *values,
                    float *confidences, int32_t count) {
    if (preference == nullptr || count <= 0) { return; }
    int32_t n = count < preference->count ? count : preference->count;
    if (values != nullptr) {
        std::memcpy(values, preference->values.data(), sizeof(float) * (size_t)n);
    }
    if (confidences != nullptr) {
        std::memcpy(confidences, preference->confidence.data(), sizeof(float) * (size_t)n);
    }
}

int32_t mi_pref_import(mi_preference *preference, const float *values,
                       const float *confidences, int32_t count) {
    if (preference == nullptr || values == nullptr || count < 0) { return -1; }
    int32_t n = count < preference->count ? count : preference->count;
    for (int32_t i = 0; i < n; i++) {
        preference->values[(size_t)i] = clamp01(values[i]);
        preference->confidence[(size_t)i] = confidences == nullptr
            ? 0.0f
            : clamp01(confidences[i]);
    }
    for (int32_t i = n; i < preference->count; i++) {
        preference->values[(size_t)i] = kNeutral;
        preference->confidence[(size_t)i] = 0.0f;
    }
    return n;
}

void mi_pref_reset(mi_preference *preference, int32_t index) {
    if (preference == nullptr || index < 0 || index >= preference->count) { return; }
    preference->values[(size_t)index] = kNeutral;
    preference->confidence[(size_t)index] = 0.0f;
}

// MARK: - Approximate nearest neighbour

struct mi_ann_index {
    int32_t dim = 0;
    int32_t bits = 0;
    int32_t probes = 1;
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    std::vector<float> planes;                     // bits * dim
    std::vector<float> vectors;                    // slots * dim
    std::vector<int32_t> external;                 // slots
    std::vector<uint32_t> codes;                   // slots
    std::vector<int32_t> filter;
    std::unordered_set<int32_t> filter_set;
    bool has_filter = false;
};

mi_ann_index *mi_ann_create(int32_t dim, int32_t bits, int32_t probes) {
    if (dim <= 0) { return nullptr; }
    auto *index = new (std::nothrow) mi_ann_index();
    if (index == nullptr) { return nullptr; }
    index->dim = dim;
    index->bits = bits <= 0 ? 8 : std::min(bits, 16);  // 65k buckets keeps a search bounded
    index->probes = probes <= 0 ? 1 : std::min(probes, 1 << index->bits);
    index->planes.resize((size_t)index->bits * (size_t)dim);
    // Deterministic hyperplanes so a rebuilt index ranks the same way.
    for (size_t i = 0; i < index->planes.size(); i++) {
        uint64_t r = splitmix(&index->rng);
        index->planes[i] = ((float)(r & 0xFFFF) / 32768.0f) - 1.0f;
    }
    return index;
}

void mi_ann_destroy(mi_ann_index *index) { delete index; }

void mi_ann_reserve(mi_ann_index *index, int32_t capacity) {
    if (index == nullptr || capacity <= 0) { return; }
    index->vectors.reserve((size_t)capacity * (size_t)index->dim);
    index->external.reserve((size_t)capacity);
    index->codes.reserve((size_t)capacity);
}

int32_t mi_ann_count(const mi_ann_index *index) {
    return index == nullptr ? 0 : (int32_t)index->external.size();
}

static uint32_t mi_ann_code(const mi_ann_index *index, const float *vector) {
    uint32_t code = 0;
    for (int32_t b = 0; b < index->bits; b++) {
        const float *plane = index->planes.data() + (size_t)b * (size_t)index->dim;
        float dot = 0.0f;
        for (int32_t d = 0; d < index->dim; d++) { dot += plane[d] * vector[d]; }
        if (dot >= 0.0f) { code |= (uint32_t)1 << b; }
    }
    return code;
}

int32_t mi_ann_add(mi_ann_index *index, const float *vector, int32_t external_id) {
    if (index == nullptr || vector == nullptr) { return -1; }
    float norm = 0.0f;
    for (int32_t d = 0; d < index->dim; d++) { norm += vector[d] * vector[d]; }
    if (!(norm > kEpsilon)) { return -1; }
    int32_t slot = (int32_t)(index->external.size());
    index->vectors.insert(index->vectors.end(), vector, vector + index->dim);
    index->external.push_back(external_id);
    index->codes.push_back(mi_ann_code(index, vector));
    return slot;
}

void mi_ann_set_filter(mi_ann_index *index, const int32_t *external_ids, int32_t count) {
    if (index == nullptr) { return; }
    index->filter.clear();
    index->filter_set.clear();
    if (external_ids == nullptr || count < 0) {
        index->has_filter = false;
        return;
    }
    index->has_filter = true;
    index->filter.assign(external_ids, external_ids + count);
    index->filter_set.insert(index->filter.begin(), index->filter.end());
}

void mi_ann_search(const mi_ann_index *index, const float *query, int32_t k,
                   int32_t *out_ids, float *out_scores, int32_t *out_count) {
    if (out_count != nullptr) { *out_count = 0; }
    if (index == nullptr || query == nullptr || k <= 0 || out_ids == nullptr) { return; }
    int32_t total = (int32_t)index->external.size();
    if (total == 0) { return; }

    uint32_t query_code = mi_ann_code(index, query);
    int32_t bucket_count = 1 << index->bits;
    std::vector<std::pair<int, uint32_t>> order;
    order.reserve((size_t)bucket_count);
    for (int32_t b = 0; b < bucket_count; b++) {
        order.emplace_back(b, (uint32_t)popcount64((uint64_t)(b ^ (int32_t)query_code)));
    }
    int32_t probe_count = std::min(index->probes, bucket_count);
    std::partial_sort(order.begin(), order.begin() + probe_count, order.end(),
                      [](const auto &l, const auto &r) { return l.second < r.second; });

    std::vector<float> scored;
    std::vector<int32_t> scored_slot;
    scored.reserve((size_t)total);
    scored_slot.reserve((size_t)total);
    for (int32_t p = 0; p < probe_count; p++) {
        uint32_t bucket = (uint32_t)order[(size_t)p].first;
        for (int32_t slot = 0; slot < total; slot++) {
            if (index->codes[(size_t)slot] != bucket) { continue; }
            int32_t external = index->external[(size_t)slot];
            if (index->has_filter && index->filter_set.find(external) == index->filter_set.end()) { continue; }
            const float *row = index->vectors.data() + (size_t)slot * (size_t)index->dim;
            scored.push_back(mi_kern_cosine(query, row, index->dim));
            scored_slot.push_back(slot);
        }
    }
    // Small probe counts can miss neighbours; fall back to a full scan when the
    // probed set is too thin to fill the request.
    if ((int32_t)scored.size() < k && probe_count < bucket_count) {
        scored.clear();
        scored_slot.clear();
        for (int32_t slot = 0; slot < total; slot++) {
            int32_t external = index->external[(size_t)slot];
            if (index->has_filter && index->filter_set.find(external) == index->filter_set.end()) { continue; }
            const float *row = index->vectors.data() + (size_t)slot * (size_t)index->dim;
            scored.push_back(mi_kern_cosine(query, row, index->dim));
            scored_slot.push_back(slot);
        }
    }

    int32_t limit = std::min(k, (int32_t)scored.size());
    std::vector<int32_t> orderIdx(scored.size());
    std::iota(orderIdx.begin(), orderIdx.end(), 0);
    std::partial_sort(orderIdx.begin(), orderIdx.begin() + limit, orderIdx.end(),
                      [&scored](int32_t l, int32_t r) {
                          if (scored[(size_t)l] == scored[(size_t)r]) { return l < r; }
                          return scored[(size_t)l] > scored[(size_t)r];
                      });
    for (int32_t i = 0; i < limit; i++) {
        int32_t slot = scored_slot[(size_t)orderIdx[(size_t)i]];
        out_ids[i] = index->external[(size_t)slot];
        if (out_scores != nullptr) { out_scores[i] = scored[(size_t)orderIdx[(size_t)i]]; }
    }
    if (out_count != nullptr) { *out_count = limit; }
}

// MARK: - Selection

void mi_mmr_select(const float *scores, const float *vectors, int32_t count,
                   int32_t dim, float lambda, int32_t k,
                   int32_t *out_indices, int32_t *out_count) {
    if (out_count != nullptr) { *out_count = 0; }
    if (scores == nullptr || count <= 0 || k <= 0 || out_indices == nullptr) { return; }
    float relevance_weight = clamp01(lambda);
    std::vector<char> used((size_t)count, 0);
    std::vector<float> similarity((size_t)count, 0.0f);
    int32_t produced = 0;
    float max_score = 0.0f;
    for (int32_t i = 0; i < count; i++) { max_score = std::max(max_score, std::fabs(scores[i])); }
    if (max_score < kEpsilon) { max_score = 1.0f; }

    for (int32_t step = 0; step < k && produced < count; step++) {
        int32_t best = -1;
        float best_value = -std::numeric_limits<float>::infinity();
        for (int32_t i = 0; i < count; i++) {
            if (used[(size_t)i]) { continue; }
            float value = relevance_weight * (scores[i] / max_score)
                - (1.0f - relevance_weight) * similarity[(size_t)i];
            if (value > best_value) { best_value = value; best = i; }
        }
        if (best < 0) { break; }
        used[(size_t)best] = 1;
        out_indices[produced++] = best;
        if (vectors != nullptr && dim > 0) {
            const float *chosen = vectors + (size_t)best * (size_t)dim;
            for (int32_t i = 0; i < count; i++) {
                if (used[(size_t)i]) { continue; }
                float sim = mi_kern_cosine(chosen, vectors + (size_t)i * (size_t)dim, dim);
                if (sim > similarity[(size_t)i]) { similarity[(size_t)i] = sim; }
            }
        }
    }
    if (out_count != nullptr) { *out_count = produced; }
}

void mi_markov_step(const float *matrix, int32_t n, const float *distribution,
                    float *out, float smoothing) {
    if (matrix == nullptr || out == nullptr || n <= 0) { return; }
    float epsilon = std::max(0.0f, std::min(1.0f, smoothing));
    float uniform = 1.0f / (float)n;
    for (int32_t j = 0; j < n; j++) {
        float acc = 0.0f;
        if (distribution != nullptr) {
            for (int32_t i = 0; i < n; i++) {
                acc += distribution[(size_t)i] * matrix[(size_t)i * (size_t)n + (size_t)j];
            }
        }
        out[(size_t)j] = (1.0f - epsilon) * acc + epsilon * uniform;
    }
}

void mi_graph_rank(const int32_t *src, const int32_t *dst, const float *weights,
                   int32_t edge_count, int32_t node_count, float restart,
                   int32_t iterations, float *out) {
    if (out == nullptr || node_count <= 0) { return; }
    float r = std::max(0.01f, std::min(0.9f, restart));
    std::vector<float> rank((size_t)node_count, 1.0f / (float)node_count);
    std::vector<float> next((size_t)node_count, 0.0f);
    std::vector<float> out_weight((size_t)node_count, 0.0f);
    if (src != nullptr && dst != nullptr && edge_count > 0) {
        for (int32_t e = 0; e < edge_count; e++) {
            int32_t s = src[e];
            if (s < 0 || s >= node_count) { continue; }
            out_weight[(size_t)s] += weights != nullptr ? std::max(0.0f, weights[e]) : 1.0f;
        }
    }
    int32_t rounds = iterations <= 0 ? 12 : std::min(iterations, 200);
    for (int32_t step = 0; step < rounds; step++) {
        float teleport = r / (float)node_count;
        for (int32_t i = 0; i < node_count; i++) { next[(size_t)i] = teleport; }
        if (src != nullptr && dst != nullptr) {
            for (int32_t e = 0; e < edge_count; e++) {
                int32_t s = src[e], d = dst[e];
                if (s < 0 || s >= node_count || d < 0 || d >= node_count) { continue; }
                float total = out_weight[(size_t)s];
                if (total <= kEpsilon) { continue; }
                float w = weights != nullptr ? std::max(0.0f, weights[e]) : 1.0f;
                next[(size_t)d] += (1.0f - r) * rank[(size_t)s] * (w / total);
            }
        }
        rank.swap(next);
    }
    std::memcpy(out, rank.data(), sizeof(float) * (size_t)node_count);
}

void mi_hash_embed(const uint32_t *hashes, const float *weights, int32_t count,
                   int32_t dim, float *out) {
    if (out == nullptr || dim <= 0) { return; }
    std::memset(out, 0, sizeof(float) * (size_t)dim);
    if (hashes == nullptr || count <= 0) { return; }
    for (int32_t i = 0; i < count; i++) {
        uint32_t hash = hashes[i];
        int32_t index = (int32_t)(hash % (uint32_t)dim);
        float sign = (hash & 0x80000000u) != 0 ? -1.0f : 1.0f;
        float weight = weights != nullptr ? weights[i] : 1.0f;
        out[(size_t)index] += sign * weight;
    }
    float norm = 0.0f;
    for (int32_t d = 0; d < dim; d++) { norm += out[(size_t)d] * out[(size_t)d]; }
    if (norm > kEpsilon) {
        float inverse = 1.0f / std::sqrt(norm);
        for (int32_t d = 0; d < dim; d++) { out[(size_t)d] *= inverse; }
    }
}

int32_t mi_thompson_select(const float *alphas, const float *betas,
                           const int32_t *eligible, int32_t eligible_count,
                           uint64_t *rng) {
    if (alphas == nullptr || betas == nullptr || rng == nullptr || eligible_count <= 0) { return -1; }
    int32_t best = -1;
    double best_value = -1.0;
    for (int32_t i = 0; i < eligible_count; i++) {
        int32_t arm = eligible != nullptr ? eligible[i] : i;
        if (arm < 0) { continue; }
        double sample = mi_kern_beta_sample(alphas[arm], betas[arm], rng);
        if (sample > best_value) { best_value = sample; best = i; }
    }
    return best;
}

void mi_logistic_step(float *weights, const float *features, int32_t n,
                      float label, float learning_rate, float l2) {
    if (weights == nullptr || features == nullptr || n <= 0) { return; }
    float z = 0.0f;
    for (int32_t i = 0; i < n; i++) { z += weights[i] * features[i]; }
    float probability = 1.0f / (1.0f + std::exp(-z));
    float gradient = probability - clamp01(label);
    for (int32_t i = 0; i < n; i++) {
        weights[i] -= learning_rate * (gradient * features[i] + l2 * weights[i]);
    }
}

float mi_logistic_predict(const float *weights, const float *features, int32_t n) {
    if (weights == nullptr || features == nullptr || n <= 0) { return 0.5f; }
    float z = 0.0f;
    for (int32_t i = 0; i < n; i++) { z += weights[i] * features[i]; }
    return 1.0f / (1.0f + std::exp(-z));
}

float mi_normalize_inplace(float *vector, int32_t n) {
    if (vector == nullptr || n <= 0) { return 0.0f; }
    float norm = 0.0f;
    for (int32_t i = 0; i < n; i++) { norm += vector[i] * vector[i]; }
    norm = std::sqrt(norm);
    if (norm > kEpsilon) {
        float inverse = 1.0f / norm;
        for (int32_t i = 0; i < n; i++) { vector[i] *= inverse; }
    }
    return norm;
}
