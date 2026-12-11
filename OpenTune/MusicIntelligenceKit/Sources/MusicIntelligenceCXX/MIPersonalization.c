//
//  MIPersonalization.c
//  MusicIntelligenceKit
//
//  Pure C personalisation models. Every model here learns from one listener's
//  own events only. There is no I/O, no allocation on a real-time thread and no
//  network code. Swift reaches these through the C ABI in MICore.h.
//

#include "include/MusicIntelligenceCXX/MICore.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static const float kEps = 1e-9f;
static const float kNeutral = 0.5f;
// Metadata embeddings are unit length, so raw dot products are small. The gain
// puts the latent score on a useful scale without changing its direction.
static const float kTasteGain = 3.0f;

static float mi_clamp01(float value) {
    if (!(value == value)) { return 0.0f; }
    return value < 0.0f ? 0.0f : (value > 1.0f ? 1.0f : value);
}

static uint64_t mi_mix(uint64_t x) {
    x += 0x9E3779B97F4A7C15ULL;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9ULL;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EBULL;
    return x ^ (x >> 31);
}

static double mi_uniform(uint64_t *state) {
    uint64_t x = mi_mix(*state) >> 11;
    *state = mi_mix(*state + 0x9E3779B97F4A7C15ULL);
    return ((double)x + 0.5) * (1.0 / 9007199254740992.0);
}

#pragma mark - Kernels

float mi_kern_wilson(float successes, float trials, float z) {
    if (!(trials > 0.0f)) { return 0.0f; }
    double n = (double)trials;
    double p = (double)successes / n;
    if (p < 0.0) { p = 0.0; }
    if (p > 1.0) { p = 1.0; }
    double zz = (double)z * (double)z;
    double denominator = 1.0 + zz / n;
    double centre = p + zz / (2.0 * n);
    double margin = (double)z * sqrt((p * (1.0 - p) + zz / (4.0 * n)) / n);
    double lower = (centre - margin) / denominator;
    if (lower < 0.0) { lower = 0.0; }
    if (lower > 1.0) { lower = 1.0; }
    return (float)lower;
}

float mi_kern_js(const float *p, const float *q, int32_t n) {
    if (p == NULL || q == NULL || n <= 0) { return 0.0f; }
    double divergence = 0.0;
    for (int32_t i = 0; i < n; i++) {
        double a = p[i] > 0.0f ? (double)p[i] : 0.0;
        double b = q[i] > 0.0f ? (double)q[i] : 0.0;
        double m = 0.5 * (a + b);
        if (a > 0.0) { divergence += 0.5 * a * log2(a / m); }
        if (b > 0.0) { divergence += 0.5 * b * log2(b / m); }
    }
    if (divergence < 0.0) { divergence = 0.0; }
    return (float)divergence;
}

float mi_kern_entropy(const float *p, int32_t n) {
    if (p == NULL || n <= 0) { return 0.0f; }
    double total = 0.0;
    for (int32_t i = 0; i < n; i++) {
        if (p[i] > 0.0f) { total -= (double)p[i] * log2((double)p[i]); }
    }
    if (total < 0.0) { total = 0.0; }
    return (float)total;
}

int32_t mi_kern_sample_cdf(const float *weights, int32_t n, uint64_t *state) {
    if (weights == NULL || n <= 0 || state == NULL) { return -1; }
    double total = 0.0;
    for (int32_t i = 0; i < n; i++) {
        if (weights[i] > 0.0f) { total += (double)weights[i]; }
    }
    if (total <= 0.0) { return -1; }
    double target = mi_uniform(state) * total;
    double running = 0.0;
    for (int32_t i = 0; i < n; i++) {
        if (weights[i] <= 0.0f) { continue; }
        running += (double)weights[i];
        if (target <= running) { return i; }
    }
    return n - 1;
}

#pragma mark - Taste vector

struct mi_taste {
    int32_t dim;
    float learning_rate;
    float l2;
    float *weights;
    float bias;
    int32_t updates;
};

mi_taste *mi_taste_create(int32_t dim, float learning_rate, float l2) {
    if (dim <= 0) { return NULL; }
    mi_taste *model = (mi_taste *)calloc(1, sizeof(mi_taste));
    if (model == NULL) { return NULL; }
    model->dim = dim;
    model->learning_rate = learning_rate > 0.0f ? learning_rate : 0.05f;
    model->l2 = l2 >= 0.0f ? l2 : 0.0f;
    model->weights = (float *)calloc((size_t)dim, sizeof(float));
    if (model->weights == NULL) { free(model); return NULL; }
    return model;
}

void mi_taste_destroy(mi_taste *model) {
    if (model == NULL) { return; }
    free(model->weights);
    free(model);
}

void mi_taste_observe(mi_taste *model, const float *item, float reward, float weight) {
    if (model == NULL || item == NULL) { return; }
    float w = mi_clamp01(weight);
    if (w <= kEps) { return; }
    float z = model->bias;
    for (int32_t i = 0; i < model->dim; i++) { z += model->weights[i] * item[i]; }
    z *= kTasteGain;
    float probability = 1.0f / (1.0f + expf(-z));
    float gradient = (probability - mi_clamp01(reward)) * w * model->learning_rate;
    for (int32_t i = 0; i < model->dim; i++) {
        model->weights[i] -= gradient * item[i] + model->l2 * model->weights[i];
    }
    model->bias -= gradient;
    model->updates++;
}

float mi_taste_score(const mi_taste *model, const float *item) {
    if (model == NULL || item == NULL) { return kNeutral; }
    float z = model->bias;
    for (int32_t i = 0; i < model->dim; i++) { z += model->weights[i] * item[i]; }
    z *= kTasteGain;
    return 1.0f / (1.0f + expf(-z));
}

void mi_taste_export(const mi_taste *model, float *vector, float *bias, int32_t count) {
    if (model == NULL || count <= 0) { return; }
    int32_t n = count < model->dim ? count : model->dim;
    if (vector != NULL) { memcpy(vector, model->weights, sizeof(float) * (size_t)n); }
    if (bias != NULL) { *bias = model->bias; }
}

int32_t mi_taste_import(mi_taste *model, const float *vector, float bias, int32_t count) {
    if (model == NULL || vector == NULL || count <= 0) { return -1; }
    int32_t n = count < model->dim ? count : model->dim;
    for (int32_t i = 0; i < n; i++) { model->weights[i] = vector[i]; }
    for (int32_t i = n; i < model->dim; i++) { model->weights[i] = 0.0f; }
    model->bias = bias;
    return n;
}

void mi_taste_reset(mi_taste *model) {
    if (model == NULL) { return; }
    memset(model->weights, 0, sizeof(float) * (size_t)model->dim);
    model->bias = 0.0f;
    model->updates = 0;
}

int32_t mi_taste_updates(const mi_taste *model) {
    return model == NULL ? 0 : model->updates;
}

void mi_taste_set_updates(mi_taste *model, int32_t value) {
    if (model == NULL) { return; }
    model->updates = value < 0 ? 0 : value;
}

#pragma mark - Contextual bandit

struct mi_bandit {
    int32_t arms;
    int32_t dim;
    float alpha;
    float *weights;
    float *precision;
};

mi_bandit *mi_bandit_create(int32_t arms, int32_t dim, float alpha) {
    if (arms <= 0 || dim <= 0) { return NULL; }
    mi_bandit *model = (mi_bandit *)calloc(1, sizeof(mi_bandit));
    if (model == NULL) { return NULL; }
    model->arms = arms;
    model->dim = dim;
    model->alpha = alpha > 0.0f ? alpha : 0.5f;
    size_t total = (size_t)arms * (size_t)dim;
    model->weights = (float *)calloc(total, sizeof(float));
    model->precision = (float *)malloc(total * sizeof(float));
    if (model->weights == NULL || model->precision == NULL) {
        free(model->weights);
        free(model->precision);
        free(model);
        return NULL;
    }
    for (size_t i = 0; i < total; i++) { model->precision[i] = 1.0f; }
    return model;
}

void mi_bandit_destroy(mi_bandit *model) {
    if (model == NULL) { return; }
    free(model->weights);
    free(model->precision);
    free(model);
}

float mi_bandit_score(const mi_bandit *model, int32_t arm, const float *features) {
    if (model == NULL || features == NULL || arm < 0 || arm >= model->arms) { return 0.0f; }
    const float *w = model->weights + (size_t)arm * (size_t)model->dim;
    const float *p = model->precision + (size_t)arm * (size_t)model->dim;
    float mean = 0.0f;
    float variance = 0.0f;
    for (int32_t i = 0; i < model->dim; i++) {
        mean += w[i] * features[i];
        variance += features[i] * features[i] / fmaxf(p[i], 1e-3f);
    }
    return mean + model->alpha * sqrtf(fmaxf(variance, 0.0f));
}

void mi_bandit_update(mi_bandit *model, int32_t arm, const float *features, float reward) {
    if (model == NULL || features == NULL || arm < 0 || arm >= model->arms) { return; }
    float *w = model->weights + (size_t)arm * (size_t)model->dim;
    float *p = model->precision + (size_t)arm * (size_t)model->dim;
    float prediction = 0.0f;
    for (int32_t i = 0; i < model->dim; i++) { prediction += w[i] * features[i]; }
    float error = mi_clamp01(reward) - prediction;
    for (int32_t i = 0; i < model->dim; i++) {
        p[i] += features[i] * features[i];
        w[i] += error * features[i] / fmaxf(p[i], 1e-3f);
    }
}

void mi_bandit_export(const mi_bandit *model, float *weights, float *precision) {
    if (model == NULL) { return; }
    size_t total = (size_t)model->arms * (size_t)model->dim;
    if (weights != NULL) { memcpy(weights, model->weights, total * sizeof(float)); }
    if (precision != NULL) { memcpy(precision, model->precision, total * sizeof(float)); }
}

int32_t mi_bandit_import(mi_bandit *model, const float *weights, const float *precision) {
    if (model == NULL || weights == NULL) { return -1; }
    size_t total = (size_t)model->arms * (size_t)model->dim;
    memcpy(model->weights, weights, total * sizeof(float));
    if (precision != NULL) {
        memcpy(model->precision, precision, total * sizeof(float));
    } else {
        for (size_t i = 0; i < total; i++) { model->precision[i] = 1.0f; }
    }
    return (int32_t)total;
}

void mi_bandit_reset(mi_bandit *model) {
    if (model == NULL) { return; }
    size_t total = (size_t)model->arms * (size_t)model->dim;
    memset(model->weights, 0, total * sizeof(float));
    for (size_t i = 0; i < total; i++) { model->precision[i] = 1.0f; }
}

#pragma mark - Sequence model

typedef struct {
    uint64_t key;
    float weight;
    double at;
    int used;
} mi_seq_entry;

struct mi_seq {
    int32_t capacity;
    int32_t count;
    double half_life;
    mi_seq_entry *entries;
};

static uint64_t mi_seq_key(int32_t from, int32_t to) {
    return ((uint64_t)(uint32_t)from << 32) | (uint64_t)(uint32_t)to;
}

static float mi_seq_decay(const mi_seq *model, double age) {
    if (!(age > 0.0)) { return 1.0f; }
    return (float)exp2(-age / model->half_life);
}

static int32_t mi_seq_slot(const mi_seq *model, uint64_t key) {
    uint32_t mask = (uint32_t)(model->capacity - 1);
    uint32_t start = (uint32_t)(mi_mix(key) & mask);
    for (int32_t probe = 0; probe < model->capacity; probe++) {
        uint32_t index = (start + (uint32_t)probe) & mask;
        if (!model->entries[index].used || model->entries[index].key == key) {
            return (int32_t)index;
        }
    }
    return -1;
}

static void mi_seq_rehash(mi_seq *model) {
    mi_seq_entry *fresh = (mi_seq_entry *)calloc((size_t)model->capacity, sizeof(mi_seq_entry));
    if (fresh == NULL) { return; }
    mi_seq_entry *old = model->entries;
    int32_t capacity = model->capacity;
    model->entries = fresh;
    model->count = 0;
    for (int32_t i = 0; i < capacity; i++) {
        if (!old[i].used) { continue; }
        int32_t slot = mi_seq_slot(model, old[i].key);
        if (slot < 0) { continue; }
        model->entries[slot] = old[i];
        model->count++;
    }
    free(old);
}

static int mi_seq_age_compare(const void *left, const void *right) {
    double a = ((const mi_seq_entry *)left)->at;
    double b = ((const mi_seq_entry *)right)->at;
    return a < b ? -1 : (a > b ? 1 : 0);
}

static void mi_seq_compact(mi_seq *model, double now) {
    int32_t used = 0;
    for (int32_t i = 0; i < model->capacity; i++) {
        mi_seq_entry *entry = &model->entries[i];
        if (!entry->used) { continue; }
        entry->weight *= mi_seq_decay(model, now - entry->at);
        entry->at = now;
        if (entry->weight < 0.01f) { entry->used = 0; continue; }
        used++;
    }
    int32_t target = (model->capacity * 3) / 5;
    if (used > target) {
        mi_seq_entry *live = (mi_seq_entry *)malloc((size_t)used * sizeof(mi_seq_entry));
        if (live != NULL) {
            int32_t cursor = 0;
            for (int32_t i = 0; i < model->capacity; i++) {
                if (model->entries[i].used) { live[cursor++] = model->entries[i]; }
            }
            qsort(live, (size_t)used, sizeof(mi_seq_entry), mi_seq_age_compare);
            int32_t drop = used - target;
            for (int32_t i = 0; i < used; i++) {
                if (i < drop) { continue; }
                int32_t slot = mi_seq_slot(model, live[i].key);
                if (slot >= 0) { model->entries[slot] = live[i]; }
            }
            free(live);
        }
    }
    mi_seq_rehash(model);
}

mi_seq *mi_seq_create(int32_t capacity, double half_life_seconds) {
    if (capacity < 64) { capacity = 64; }
    int32_t size = 64;
    while (size < capacity) { size <<= 1; }
    mi_seq *model = (mi_seq *)calloc(1, sizeof(mi_seq));
    if (model == NULL) { return NULL; }
    model->capacity = size;
    model->half_life = half_life_seconds > 0.0 ? half_life_seconds : 6.0 * 3600.0;
    model->entries = (mi_seq_entry *)calloc((size_t)size, sizeof(mi_seq_entry));
    if (model->entries == NULL) { free(model); return NULL; }
    return model;
}

void mi_seq_destroy(mi_seq *model) {
    if (model == NULL) { return; }
    free(model->entries);
    free(model);
}

void mi_seq_observe(mi_seq *model, int32_t from, int32_t to, double at, float weight) {
    if (model == NULL || from == to || weight <= 0.0f) { return; }
    if (model->count * 4 >= model->capacity * 3) { mi_seq_compact(model, at); }

    int32_t slot = mi_seq_slot(model, mi_seq_key(from, to));
    if (slot < 0) { return; }
    mi_seq_entry *entry = &model->entries[slot];
    if (!entry->used) {
        entry->used = 1;
        entry->key = mi_seq_key(from, to);
        entry->at = at;
        entry->weight = 0.0f;
        model->count++;
    } else {
        entry->weight *= mi_seq_decay(model, at - entry->at);
        entry->at = at;
    }
    entry->weight += weight;

    int32_t total_slot = mi_seq_slot(model, mi_seq_key(from, -1));
    if (total_slot < 0) { return; }
    mi_seq_entry *total = &model->entries[total_slot];
    if (!total->used) {
        total->used = 1;
        total->key = mi_seq_key(from, -1);
        total->at = at;
        total->weight = 0.0f;
        model->count++;
    } else {
        total->weight *= mi_seq_decay(model, at - total->at);
        total->at = at;
    }
    total->weight += weight;
}

float mi_seq_score(const mi_seq *model, int32_t from, int32_t to, double now) {
    if (model == NULL || from == to) { return 0.0f; }
    int32_t slot = mi_seq_slot(model, mi_seq_key(from, to));
    if (slot < 0 || !model->entries[slot].used) { return 0.0f; }
    const mi_seq_entry *entry = &model->entries[slot];
    float weight = entry->weight * mi_seq_decay(model, now - entry->at);
    int32_t total_slot = mi_seq_slot(model, mi_seq_key(from, -1));
    if (total_slot < 0 || !model->entries[total_slot].used) { return 0.0f; }
    const mi_seq_entry *total = &model->entries[total_slot];
    float sum = total->weight * mi_seq_decay(model, now - total->at);
    if (sum <= kEps) { return 0.0f; }
    return weight / sum;
}

int32_t mi_seq_top(const mi_seq *model, int32_t from, double now, int32_t k,
                   int32_t *out_ids, float *out_scores) {
    if (model == NULL || k <= 0 || out_ids == NULL) { return 0; }
    int32_t total_slot = mi_seq_slot(model, mi_seq_key(from, -1));
    float sum = 0.0f;
    if (total_slot >= 0 && model->entries[total_slot].used) {
        const mi_seq_entry *total = &model->entries[total_slot];
        sum = total->weight * mi_seq_decay(model, now - total->at);
    }
    if (sum <= kEps) { return 0; }

    int32_t produced = 0;
    for (int32_t i = 0; i < model->capacity; i++) {
        const mi_seq_entry *entry = &model->entries[i];
        if (!entry->used) { continue; }
        if ((uint32_t)(entry->key >> 32) != (uint32_t)from) { continue; }
        uint32_t target = (uint32_t)(entry->key & 0xFFFFFFFFu);
        if (target == 0xFFFFFFFFu) { continue; }
        float score = (entry->weight * mi_seq_decay(model, now - entry->at)) / sum;
        if (score <= 0.0f) { continue; }
        if (produced < k) {
            out_ids[produced] = (int32_t)target;
            if (out_scores != NULL) { out_scores[produced] = score; }
            produced++;
        } else if (out_scores != NULL) {
            int32_t smallest = 0;
            for (int32_t j = 1; j < k; j++) {
                if (out_scores[j] < out_scores[smallest]) { smallest = j; }
            }
            if (score > out_scores[smallest]) {
                out_ids[smallest] = (int32_t)target;
                out_scores[smallest] = score;
            }
        }
    }
    if (out_scores != NULL) {
        for (int32_t i = 1; i < produced; i++) {
            int32_t id = out_ids[i];
            float value = out_scores[i];
            int32_t j = i - 1;
            while (j >= 0 && out_scores[j] < value) {
                out_ids[j + 1] = out_ids[j];
                out_scores[j + 1] = out_scores[j];
                j--;
            }
            out_ids[j + 1] = id;
            out_scores[j + 1] = value;
        }
    }
    return produced;
}

int32_t mi_seq_export(const mi_seq *model, int32_t *from, int32_t *to,
                      float *weight, double *at, int32_t capacity) {
    if (model == NULL || capacity <= 0) { return 0; }
    int32_t produced = 0;
    for (int32_t i = 0; i < model->capacity && produced < capacity; i++) {
        const mi_seq_entry *entry = &model->entries[i];
        if (!entry->used) { continue; }
        uint32_t target = (uint32_t)(entry->key & 0xFFFFFFFFu);
        if (target == 0xFFFFFFFFu) { continue; }
        if (from != NULL) { from[produced] = (int32_t)(uint32_t)(entry->key >> 32); }
        if (to != NULL) { to[produced] = (int32_t)target; }
        if (weight != NULL) { weight[produced] = entry->weight; }
        if (at != NULL) { at[produced] = entry->at; }
        produced++;
    }
    return produced;
}

int32_t mi_seq_import(mi_seq *model, const int32_t *from, const int32_t *to,
                      const float *weight, const double *at, int32_t count) {
    if (model == NULL || from == NULL || to == NULL || count <= 0) { return 0; }
    int32_t imported = 0;
    for (int32_t i = 0; i < count; i++) {
        float w = weight != NULL ? weight[i] : 1.0f;
        double when = at != NULL ? at[i] : 0.0;
        if (w <= 0.0f) { continue; }
        mi_seq_observe(model, from[i], to[i], when, w);
        imported++;
    }
    return imported;
}

int32_t mi_seq_count(const mi_seq *model) {
    return model == NULL ? 0 : model->count;
}

void mi_seq_reset(mi_seq *model) {
    if (model == NULL) { return; }
    memset(model->entries, 0, sizeof(mi_seq_entry) * (size_t)model->capacity);
    model->count = 0;
}

#pragma mark - Facet profile

typedef struct {
    uint32_t facet;
    float successes;
    float trials;
    double at;
    int used;
} mi_profile_entry;

struct mi_profile {
    int32_t capacity;
    int32_t count;
    double half_life;
    mi_profile_entry *entries;
};

static float mi_profile_decay(const mi_profile *model, double age) {
    if (!(age > 0.0)) { return 1.0f; }
    return (float)exp2(-age / model->half_life);
}

static int32_t mi_profile_slot(const mi_profile *model, uint32_t facet) {
    uint32_t mask = (uint32_t)(model->capacity - 1);
    uint32_t start = (uint32_t)(mi_mix((uint64_t)facet) & mask);
    for (int32_t probe = 0; probe < model->capacity; probe++) {
        uint32_t index = (start + (uint32_t)probe) & mask;
        if (!model->entries[index].used || model->entries[index].facet == facet) {
            return (int32_t)index;
        }
    }
    return -1;
}

static void mi_profile_rehash(mi_profile *model) {
    mi_profile_entry *fresh = (mi_profile_entry *)calloc((size_t)model->capacity, sizeof(mi_profile_entry));
    if (fresh == NULL) { return; }
    mi_profile_entry *old = model->entries;
    int32_t capacity = model->capacity;
    model->entries = fresh;
    model->count = 0;
    for (int32_t i = 0; i < capacity; i++) {
        if (!old[i].used) { continue; }
        int32_t slot = mi_profile_slot(model, old[i].facet);
        if (slot < 0) { continue; }
        model->entries[slot] = old[i];
        model->count++;
    }
    free(old);
}

static void mi_profile_compact(mi_profile *model, double now) {
    int32_t used = 0;
    for (int32_t i = 0; i < model->capacity; i++) {
        mi_profile_entry *entry = &model->entries[i];
        if (!entry->used) { continue; }
        float factor = mi_profile_decay(model, now - entry->at);
        entry->successes *= factor;
        entry->trials *= factor;
        entry->at = now;
        if (entry->trials < 0.05f) { entry->used = 0; continue; }
        used++;
    }
    if (used > (model->capacity * 3) / 4) {
        // Keep the facets with the most evidence.
        while (used > (model->capacity * 3) / 5) {
            int32_t weakest = -1;
            float lowest = 1e30f;
            for (int32_t i = 0; i < model->capacity; i++) {
                if (!model->entries[i].used) { continue; }
                if (model->entries[i].trials < lowest) {
                    lowest = model->entries[i].trials;
                    weakest = i;
                }
            }
            if (weakest < 0) { break; }
            model->entries[weakest].used = 0;
            used--;
        }
    }
    mi_profile_rehash(model);
}

mi_profile *mi_profile_create(int32_t capacity, double half_life_seconds) {
    if (capacity < 64) { capacity = 64; }
    int32_t size = 64;
    while (size < capacity) { size <<= 1; }
    mi_profile *model = (mi_profile *)calloc(1, sizeof(mi_profile));
    if (model == NULL) { return NULL; }
    model->capacity = size;
    model->half_life = half_life_seconds > 0.0 ? half_life_seconds : 90.0 * 86400.0;
    model->entries = (mi_profile_entry *)calloc((size_t)size, sizeof(mi_profile_entry));
    if (model->entries == NULL) { free(model); return NULL; }
    return model;
}

void mi_profile_destroy(mi_profile *model) {
    if (model == NULL) { return; }
    free(model->entries);
    free(model);
}

void mi_profile_observe(mi_profile *model, uint32_t facet, float reward,
                        float weight, double at) {
    if (model == NULL || weight <= 0.0f) { return; }
    if (model->count * 4 >= model->capacity * 3) { mi_profile_compact(model, at); }
    int32_t slot = mi_profile_slot(model, facet);
    if (slot < 0) { return; }
    mi_profile_entry *entry = &model->entries[slot];
    if (!entry->used) {
        entry->used = 1;
        entry->facet = facet;
        entry->successes = 0.0f;
        entry->trials = 0.0f;
        entry->at = at;
        model->count++;
    } else {
        float factor = mi_profile_decay(model, at - entry->at);
        entry->successes *= factor;
        entry->trials *= factor;
        entry->at = at;
    }
    entry->successes += mi_clamp01(reward) * weight;
    entry->trials += weight;
}

float mi_profile_value(const mi_profile *model, uint32_t facet, double now) {
    if (model == NULL) { return kNeutral; }
    int32_t slot = mi_profile_slot(model, facet);
    if (slot < 0 || !model->entries[slot].used) { return kNeutral; }
    const mi_profile_entry *entry = &model->entries[slot];
    float factor = mi_profile_decay(model, now - entry->at);
    float successes = entry->successes * factor;
    float trials = entry->trials * factor;
    return (successes + 0.5f) / (trials + 1.0f);
}

float mi_profile_confidence(const mi_profile *model, uint32_t facet, double now) {
    if (model == NULL) { return 0.0f; }
    int32_t slot = mi_profile_slot(model, facet);
    if (slot < 0 || !model->entries[slot].used) { return 0.0f; }
    const mi_profile_entry *entry = &model->entries[slot];
    float factor = mi_profile_decay(model, now - entry->at);
    float successes = entry->successes * factor;
    float trials = entry->trials * factor;
    if (trials <= 0.0f) { return 0.0f; }
    float lower = mi_kern_wilson(successes, trials, 1.96f);
    float saturation = trials / (trials + 4.0f);
    return mi_clamp01(lower * saturation);
}

float mi_profile_score(const mi_profile *model, const uint32_t *facets,
                       const float *weights, int32_t count, double now) {
    if (model == NULL || facets == NULL || count <= 0) { return kNeutral; }
    float total = 0.0f;
    float weight_sum = 0.0f;
    for (int32_t i = 0; i < count; i++) {
        float weight = weights != NULL ? fmaxf(weights[i], 0.0f) : 1.0f;
        if (weight <= 0.0f) { continue; }
        float value = mi_profile_value(model, facets[i], now);
        float confidence = mi_profile_confidence(model, facets[i], now);
        total += (value - kNeutral) * 2.0f * confidence * weight;
        weight_sum += weight;
    }
    if (weight_sum <= kEps) { return kNeutral; }
    float combined = total / weight_sum;
    if (combined < -1.0f) { combined = -1.0f; }
    if (combined > 1.0f) { combined = 1.0f; }
    return kNeutral + combined * 0.5f;
}

int32_t mi_profile_export(const mi_profile *model, uint32_t *facets,
                          float *values, float *confidences, int32_t capacity) {
    if (model == NULL || capacity <= 0) { return 0; }
    int32_t produced = 0;
    for (int32_t i = 0; i < model->capacity && produced < capacity; i++) {
        const mi_profile_entry *entry = &model->entries[i];
        if (!entry->used) { continue; }
        if (facets != NULL) { facets[produced] = entry->facet; }
        if (values != NULL) { values[produced] = entry->successes; }
        if (confidences != NULL) { confidences[produced] = entry->trials; }
        produced++;
    }
    return produced;
}

int32_t mi_profile_import(mi_profile *model, const uint32_t *facets,
                          const float *values, const float *confidences,
                          int32_t count) {
    if (model == NULL || facets == NULL || count <= 0) { return 0; }
    int32_t imported = 0;
    for (int32_t i = 0; i < count; i++) {
        float successes = values != NULL ? values[i] : 0.0f;
        float trials = confidences != NULL ? confidences[i] : 0.0f;
        if (trials <= 0.0f) { continue; }
        int32_t slot = mi_profile_slot(model, facets[i]);
        if (slot < 0) { continue; }
        mi_profile_entry *entry = &model->entries[slot];
        if (!entry->used) {
            entry->used = 1;
            entry->facet = facets[i];
            model->count++;
        }
        entry->successes = successes;
        entry->trials = trials;
        entry->at = 0.0;
        imported++;
    }
    return imported;
}

int32_t mi_profile_count(const mi_profile *model) {
    return model == NULL ? 0 : model->count;
}

void mi_profile_reset(mi_profile *model) {
    if (model == NULL) { return; }
    memset(model->entries, 0, sizeof(mi_profile_entry) * (size_t)model->capacity);
    model->count = 0;
}

#pragma mark - Calibration

struct mi_cal {
    int32_t bins;
    float *sum_predicted;
    float *sum_observed;
    float *count;
};

mi_cal *mi_cal_create(int32_t bins) {
    if (bins <= 0) { bins = 10; }
    if (bins > 64) { bins = 64; }
    mi_cal *model = (mi_cal *)calloc(1, sizeof(mi_cal));
    if (model == NULL) { return NULL; }
    model->bins = bins;
    model->sum_predicted = (float *)calloc((size_t)bins, sizeof(float));
    model->sum_observed = (float *)calloc((size_t)bins, sizeof(float));
    model->count = (float *)calloc((size_t)bins, sizeof(float));
    if (model->sum_predicted == NULL || model->sum_observed == NULL || model->count == NULL) {
        free(model->sum_predicted);
        free(model->sum_observed);
        free(model->count);
        free(model);
        return NULL;
    }
    return model;
}

void mi_cal_destroy(mi_cal *model) {
    if (model == NULL) { return; }
    free(model->sum_predicted);
    free(model->sum_observed);
    free(model->count);
    free(model);
}

static int32_t mi_cal_bin(const mi_cal *model, float predicted) {
    int32_t bin = (int32_t)(mi_clamp01(predicted) * (float)model->bins);
    if (bin < 0) { bin = 0; }
    if (bin >= model->bins) { bin = model->bins - 1; }
    return bin;
}

static void mi_cal_smooth(mi_cal *model) {
    float running = 0.0f;
    int has_running = 0;
    for (int32_t i = 0; i < model->bins; i++) {
        if (model->count[i] <= 0.0f) { continue; }
        float mean = model->sum_observed[i] / model->count[i];
        if (has_running && mean < running) { mean = running; }
        running = mean;
        has_running = 1;
        model->sum_observed[i] = mean * model->count[i];
    }
}

void mi_cal_observe(mi_cal *model, float predicted, float observed, float weight) {
    if (model == NULL || weight <= 0.0f) { return; }
    int32_t bin = mi_cal_bin(model, predicted);
    model->sum_predicted[bin] += mi_clamp01(predicted) * weight;
    model->sum_observed[bin] += mi_clamp01(observed) * weight;
    model->count[bin] += weight;
    mi_cal_smooth(model);
}

float mi_cal_apply(const mi_cal *model, float predicted) {
    if (model == NULL) { return predicted; }
    int32_t bin = mi_cal_bin(model, predicted);
    float count = model->count[bin];
    if (count < 1.0f) { return predicted; }
    float mean = model->sum_observed[bin] / count;
    float blend = count / (count + 4.0f);
    return mi_clamp01(predicted * (1.0f - blend) + mean * blend);
}

int32_t mi_cal_export(const mi_cal *model, float *predicted, float *observed) {
    if (model == NULL) { return 0; }
    for (int32_t i = 0; i < model->bins; i++) {
        if (predicted != NULL) {
            predicted[i] = model->count[i] > 0.0f ? model->sum_predicted[i] / model->count[i] : 0.0f;
        }
        if (observed != NULL) {
            observed[i] = model->count[i] > 0.0f ? model->sum_observed[i] / model->count[i] : 0.0f;
        }
    }
    return model->bins;
}

int32_t mi_cal_import(mi_cal *model, const float *predicted, const float *observed) {
    if (model == NULL) { return 0; }
    for (int32_t i = 0; i < model->bins; i++) {
        float p = predicted != NULL ? predicted[i] : 0.0f;
        float o = observed != NULL ? observed[i] : 0.0f;
        if (p <= 0.0f && o <= 0.0f) {
            model->sum_predicted[i] = 0.0f;
            model->sum_observed[i] = 0.0f;
            model->count[i] = 0.0f;
            continue;
        }
        // A stored bin stands for a small, fixed amount of evidence.
        model->sum_predicted[i] = p * 6.0f;
        model->sum_observed[i] = o * 6.0f;
        model->count[i] = 6.0f;
    }
    mi_cal_smooth(model);
    return model->bins;
}

void mi_cal_reset(mi_cal *model) {
    if (model == NULL) { return; }
    memset(model->sum_predicted, 0, sizeof(float) * (size_t)model->bins);
    memset(model->sum_observed, 0, sizeof(float) * (size_t)model->bins);
    memset(model->count, 0, sizeof(float) * (size_t)model->bins);
}

#pragma mark - Rank fusion

void mi_rrf_fuse(const int32_t *ids, const int32_t *offsets, int32_t list_count,
                 int32_t k, int32_t max_out, int32_t *out_ids,
                 float *out_scores, int32_t *out_count) {
    if (out_count != NULL) { *out_count = 0; }
    if (ids == NULL || offsets == NULL || list_count <= 0 || max_out <= 0 || out_ids == NULL) { return; }
    float damping = (float)(k > 0 ? k : 60);
    int32_t produced = 0;
    for (int32_t list = 0; list < list_count; list++) {
        int32_t start = offsets[list];
        int32_t end = offsets[list + 1];
        if (start < 0 || end < start) { continue; }
        for (int32_t position = start; position < end; position++) {
            int32_t id = ids[position];
            float contribution = 1.0f / (damping + (float)(position - start + 1));
            int32_t found = -1;
            for (int32_t i = 0; i < produced; i++) {
                if (out_ids[i] == id) { found = i; break; }
            }
            if (found >= 0) {
                if (out_scores != NULL) { out_scores[found] += contribution; }
            } else if (produced < max_out) {
                out_ids[produced] = id;
                if (out_scores != NULL) { out_scores[produced] = contribution; }
                produced++;
            }
        }
    }
    if (out_scores != NULL) {
        for (int32_t i = 1; i < produced; i++) {
            int32_t id = out_ids[i];
            float value = out_scores[i];
            int32_t j = i - 1;
            while (j >= 0 && out_scores[j] < value) {
                out_ids[j + 1] = out_ids[j];
                out_scores[j + 1] = out_scores[j];
                j--;
            }
            out_ids[j + 1] = id;
            out_scores[j + 1] = value;
        }
    }
    if (out_count != NULL) { *out_count = produced; }
}
