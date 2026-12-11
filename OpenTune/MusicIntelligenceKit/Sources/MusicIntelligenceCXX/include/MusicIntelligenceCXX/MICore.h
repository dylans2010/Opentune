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

#pragma mark - Personalisation models (C, see MIPersonalization.c)

/// Wilson score lower bound for a Bernoulli mean. Used to keep thin evidence
/// from outranking deep evidence.
float mi_kern_wilson(float successes, float trials, float z);

/// Jensen-Shannon divergence between two normalised distributions, in bits.
float mi_kern_js(const float *p, const float *q, int32_t n);

/// Shannon entropy of a normalised distribution, in bits.
float mi_kern_entropy(const float *p, int32_t n);

/// Samples an index from unnormalised weights. Returns -1 when nothing is
/// positive. Advances the supplied xorshift state.
int32_t mi_kern_sample_cdf(const float *weights, int32_t n, uint64_t *state);

/// Per-listener latent taste vector, learned with online logistic regression.
/// The vector is the listener's own; item vectors come from local metadata.
typedef struct mi_taste mi_taste;
mi_taste *mi_taste_create(int32_t dim, float learning_rate, float l2);
void mi_taste_destroy(mi_taste *model);
void mi_taste_observe(mi_taste *model, const float *item, float reward, float weight);
float mi_taste_score(const mi_taste *model, const float *item);
void mi_taste_export(const mi_taste *model, float *vector, float *bias, int32_t count);
int32_t mi_taste_import(mi_taste *model, const float *vector, float bias, int32_t count);
void mi_taste_reset(mi_taste *model);
int32_t mi_taste_updates(const mi_taste *model);
void mi_taste_set_updates(mi_taste *model, int32_t value);

/// Diagonal-ridge contextual bandit. One weight vector and one precision
/// vector per arm; the score is an optimistic upper bound.
typedef struct mi_bandit mi_bandit;
mi_bandit *mi_bandit_create(int32_t arms, int32_t dim, float alpha);
void mi_bandit_destroy(mi_bandit *model);
float mi_bandit_score(const mi_bandit *model, int32_t arm, const float *features);
void mi_bandit_update(mi_bandit *model, int32_t arm, const float *features, float reward);
void mi_bandit_export(const mi_bandit *model, float *weights, float *precision);
int32_t mi_bandit_import(mi_bandit *model, const float *weights, const float *precision);
void mi_bandit_reset(mi_bandit *model);

/// Time-decayed sequence model over track hand-overs. Sparse and bounded.
typedef struct mi_seq mi_seq;
mi_seq *mi_seq_create(int32_t capacity, double half_life_seconds);
void mi_seq_destroy(mi_seq *model);
void mi_seq_observe(mi_seq *model, int32_t from, int32_t to, double at, float weight);
float mi_seq_score(const mi_seq *model, int32_t from, int32_t to, double now);
int32_t mi_seq_top(const mi_seq *model, int32_t from, double now, int32_t k,
                   int32_t *out_ids, float *out_scores);
int32_t mi_seq_export(const mi_seq *model, int32_t *from, int32_t *to,
                      float *weight, double *at, int32_t capacity);
int32_t mi_seq_import(mi_seq *model, const int32_t *from, const int32_t *to,
                      const float *weight, const double *at, int32_t count);
int32_t mi_seq_count(const mi_seq *model);
void mi_seq_reset(mi_seq *model);

/// Facet profile with Wilson confidence. Facets are caller-hashed strings such
/// as `artist:radiohead`, `genre:shoegaze`, `era:1990`, `energy:3`.
typedef struct mi_profile mi_profile;
mi_profile *mi_profile_create(int32_t capacity, double half_life_seconds);
void mi_profile_destroy(mi_profile *model);
void mi_profile_observe(mi_profile *model, uint32_t facet, float reward,
                        float weight, double at);
float mi_profile_value(const mi_profile *model, uint32_t facet, double now);
float mi_profile_confidence(const mi_profile *model, uint32_t facet, double now);
float mi_profile_score(const mi_profile *model, const uint32_t *facets,
                       const float *weights, int32_t count, double now);
int32_t mi_profile_export(const mi_profile *model, uint32_t *facets,
                          float *values, float *confidences, int32_t capacity);
int32_t mi_profile_import(mi_profile *model, const uint32_t *facets,
                          const float *values, const float *confidences,
                          int32_t count);
int32_t mi_profile_count(const mi_profile *model);
void mi_profile_reset(mi_profile *model);

/// Binned score calibration. Maps a model score to the reward the listener
/// actually gave at that score, with shrinkage toward the raw score.
typedef struct mi_cal mi_cal;
mi_cal *mi_cal_create(int32_t bins);
void mi_cal_destroy(mi_cal *model);
void mi_cal_observe(mi_cal *model, float predicted, float observed, float weight);
float mi_cal_apply(const mi_cal *model, float predicted);
int32_t mi_cal_export(const mi_cal *model, float *predicted, float *observed);
int32_t mi_cal_import(mi_cal *model, const float *predicted, const float *observed);
void mi_cal_reset(mi_cal *model);

/// Reciprocal rank fusion of several ranked id lists. `offsets` has
/// `list_count + 1` entries into the concatenated `ids` array.
void mi_rrf_fuse(const int32_t *ids, const int32_t *offsets, int32_t list_count,
                 int32_t k, int32_t max_out, int32_t *out_ids,
                 float *out_scores, int32_t *out_count);

#ifdef __cplusplus
}
#endif

#endif /* MI_CORE_H */
