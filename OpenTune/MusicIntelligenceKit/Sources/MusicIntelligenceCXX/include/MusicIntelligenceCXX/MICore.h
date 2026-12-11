//
//  MICore.h
//  MusicIntelligenceKit
//
//  Stable C ABI over the C and C++ intelligence kernels. Swift imports this
//  header directly; nothing here allocates on a real-time thread, performs I/O,
//  or touches the network.
//

#ifndef MI_CORE_H
#define MI_CORE_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - Numeric kernels (C, see MIKernels.c)

/// Exponential decay multiplier. age < 0 is treated as 0. half_life <= 0 returns 0.
float mi_kern_decay(double age_seconds, double half_life_seconds);

/// Exponentially weighted moving average with an explicit prior weight.
/// `current` is the stored estimate, `sample` the new observation in [0, 1].
float mi_kern_ewma(float current, float sample, float weight, float decay);

/// Mean of a Beta(alpha, beta) posterior. Returns 0.5 for non-positive shapes.
float mi_kern_beta_mean(float alpha, float beta);

/// Okapi BM25 term score.
float mi_kern_bm25(float idf, float tf, float doc_len, float avg_doc_len, float k1, float b);

/// Cosine similarity of two dense vectors. Returns 0 for zero-norm inputs.
float mi_kern_cosine(const float *a, const float *b, int32_t n);

/// Cosine similarity of one query against `rows` vectors of `dim` floats.
void mi_kern_cosine_batch(const float *query, const float *matrix, int32_t rows,
                          int32_t dim, float *out);

/// Draw from Beta(alpha, beta) using the given xorshift state (Marsaglia/Tsang).
double mi_kern_beta_sample(float alpha, float beta, uint64_t *state);

/// Softmax in place with a temperature. Temperature <= 0 falls back to 1.
float mi_kern_softmax_inplace(float *values, int32_t n, float temperature);

/// Standardised mean difference between two samples; 0 when either is empty.
float mi_kern_drift(const float *recent, int32_t recent_count,
                    const float *baseline, int32_t baseline_count);

#pragma mark - Preference model (C++)

typedef struct mi_preference mi_preference;

/// Creates a preference table of `count` independent dimensions. Each entry is a
/// Beta-smoothed estimate that decays with `half_life_seconds`.
mi_preference *mi_pref_create(int32_t count, double half_life_seconds);
void mi_pref_destroy(mi_preference *preference);

/// Applies time decay up to `now` (Unix seconds). Cheap and idempotent.
void mi_pref_decay(mi_preference *preference, double now);
/// Observes a reward in [0, 1] with a weight in [0, 1]. Updates mean+confidence.
void mi_pref_observe(mi_preference *preference, int32_t index, float reward, float weight);
float mi_pref_value(const mi_preference *preference, int32_t index);
float mi_pref_confidence(const mi_preference *preference, int32_t index);
/// Copies up to `count` entries. Never writes more than `count` floats.
void mi_pref_export(const mi_preference *preference, float *values,
                    float *confidences, int32_t count);
int32_t mi_pref_import(mi_preference *preference, const float *values,
                       const float *confidences, int32_t count);
/// Returns one dimension to the neutral prior without touching the others.
void mi_pref_reset(mi_preference *preference, int32_t index);

#pragma mark - Approximate nearest neighbour (C++)

typedef struct mi_ann_index mi_ann_index;

/// Random-hyperplane index with exact reranking of the probed bucket.
/// `bits` controls the number of hyperplanes (up to 32), `probes` the number of
/// buckets visited per query (capped at 2^bits).
mi_ann_index *mi_ann_create(int32_t dim, int32_t bits, int32_t probes);
void mi_ann_destroy(mi_ann_index *index);
void mi_ann_reserve(mi_ann_index *index, int32_t capacity);
/// Returns the internal slot for the vector, or -1 when the vector is invalid.
int32_t mi_ann_add(mi_ann_index *index, const float *vector, int32_t external_id);
/// Searches; writes at most `k` ids and scores. `out_count` receives the count.
void mi_ann_search(const mi_ann_index *index, const float *query, int32_t k,
                   int32_t *out_ids, float *out_scores, int32_t *out_count);
/// Restricts results to the given external ids. Pass count = -1 to clear.
void mi_ann_set_filter(mi_ann_index *index, const int32_t *external_ids, int32_t count);
int32_t mi_ann_count(const mi_ann_index *index);

#pragma mark - Selection and ranking (C++)

/// Maximal marginal relevance. `vectors` is count * dim row-major.
void mi_mmr_select(const float *scores, const float *vectors, int32_t count,
                   int32_t dim, float lambda, int32_t k,
                   int32_t *out_indices, int32_t *out_count);

/// One Markov step over a dense n*n row-stochastic matrix.
void mi_markov_step(const float *matrix, int32_t n, const float *distribution,
                    float *out, float smoothing);

/// Random walk with restart over a weighted directed graph.
void mi_graph_rank(const int32_t *src, const int32_t *dst, const float *weights,
                   int32_t edge_count, int32_t node_count, float restart,
                   int32_t iterations, float *out);

/// Feature-hash embedding. `hashes` are pre-hashed tokens, `weights` may be NULL.
void mi_hash_embed(const uint32_t *hashes, const float *weights, int32_t count,
                   int32_t dim, float *out);

/// Thompson sampling over eligible arms. Returns the chosen index into
/// `eligible`, or -1 when nothing is eligible.
int32_t mi_thompson_select(const float *alphas, const float *betas,
                           const int32_t *eligible, int32_t eligible_count,
                           uint64_t *rng);

/// Online logistic regression: one SGD step and the matching prediction.
void mi_logistic_step(float *weights, const float *features, int32_t n,
                      float label, float learning_rate, float l2);
float mi_logistic_predict(const float *weights, const float *features, int32_t n);

/// Bounded in-place normalisation to unit length. Returns the original norm.
float mi_normalize_inplace(float *vector, int32_t n);

#ifdef __cplusplus
}
#endif

#endif /* MI_CORE_H */
