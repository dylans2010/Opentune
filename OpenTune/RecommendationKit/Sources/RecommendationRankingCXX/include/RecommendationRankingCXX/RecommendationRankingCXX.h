// RecommendationRankingCXX.h — C++17 ranking, similarity, clustering and
// pairwise-training kernels for RecommendationKit.
//
// Exposed through a plain C ABI so no C++ type, template or exception
// crosses the Swift boundary. Pure computation only: no I/O, no globals
// holding user data, no dependency on OpenTuneCore.
//
// Feature order (RK_FEATURE_COUNT doubles per candidate, same order in
// every function):
//   0 artist affinity        9 duration fit
//   1 genre affinity        10 seed artist match
//   2 album affinity        11 seed genre match
//   3 track affinity        12 contextual relevance
//   4 recency score         13 temporal relevance
//   5 play score            14 similarity to seed
//   6 skip rate             15 sequence likelihood
//   7 liked (0/1)           16 negative evidence
//   8 downloaded (0/1)      17 novelty
//
// Determinism: no randomness, no clock, no I/O. Ties always break to the
// lower input index.

#ifndef RECOMMENDATION_RANKING_CXX_H
#define RECOMMENDATION_RANKING_CXX_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RK_FEATURE_COUNT 18

// Documented bounds, enforced at the ABI boundary so an unbounded caller
// cannot turn a ranking / retrieval / clustering call into unbounded work.
#define RK_RANK_MAX_CANDIDATES 16384
#define RK_RANK_MAX_DIMS 65536
#define RK_RANK_MAX_ITERATIONS 1000

typedef enum {
    RK_RANK_OK = 0,
    RK_RANK_ERR_NULL = 1,
    RK_RANK_ERR_EMPTY = 2,
    RK_RANK_ERR_CAPACITY = 3,
    RK_RANK_ERR_INVALID = 4,
    RK_RANK_ERR_TOO_LARGE = 5 // Input exceeded a RK_RANK_MAX_* bound.
} RKRankStatus;

// Objective identifiers shared with the Swift `RecommendationObjective`.
typedef enum {
    RK_OBJECTIVE_FOR_YOU = 0,
    RK_OBJECTIVE_DISCOVERY = 1,
    RK_OBJECTIVE_REDISCOVERY = 2,
    RK_OBJECTIVE_QUICK_PICKS = 3,
    RK_OBJECTIVE_DJ = 4,
    RK_OBJECTIVE_SHUFFLE = 5,
    RK_OBJECTIVE_SIMILAR = 6,
    RK_OBJECTIVE_OFFLINE = 7,
    RK_OBJECTIVE_MOOD = 8,
    RK_OBJECTIVE_SEARCH = 9
} RKObjective;

// Writes RK_FEATURE_COUNT weights and a bias for `objective`.
void rk_default_weights(int32_t objective, double *weights_out, double *bias_out);

// Ranks `count` candidates best first.
//   feature_matrix  — row-major, count * RK_FEATURE_COUNT.
//   artist_keys     — count opaque artist grouping keys (diversity only).
//   confidence      — count values in [0, 1]; a confirmation scales the
//                     score toward zero when low (NULL = full confidence).
//   weights         — RK_FEATURE_COUNT weights (NULL = defaults).
//   diversity_weight — >= 0; 0 disables diversity.
// Writes base scores (input order) into scores_out when non-null, and
// `count` indices into ranked_out (ranked_capacity must be >= count).
//
// Without diversity this is a single O(count log count) sort. With
// diversity the penalty depends on the artists already ranked, so it is a
// sequential O(count^2) greedy pass over a hash map (never a linear scan
// per candidate). `count` is capped to RK_RANK_MAX_CANDIDATES.
RKRankStatus rk_rank_candidates(
    const double *feature_matrix,
    const uint64_t *artist_keys,
    const double *confidence,
    size_t count,
    const double *weights,
    double bias,
    double diversity_weight,
    double *scores_out,
    int32_t *ranked_out,
    size_t ranked_capacity);

// One pairwise logistic-regression step: `positive` should outrank
// `negative`. Updates `weights` (RK_FEATURE_COUNT) and `bias` in place
// with learning rate `learning_rate` and L2 strength `l2`. Returns the
// loss, or NAN on invalid input.
//
// The shared bias cancels out of the pairwise margin, so pairwise
// training carries no bias gradient: the bias only decays by its L2 term
// instead of ratcheting toward a clamp. On invalid input or a
// non-finite update, neither `weights` nor `bias` is modified.
double rk_train_step(
    double *weights,
    double *bias,
    const double *positive,
    const double *negative,
    double learning_rate,
    double l2);

// Exact cosine top-k retrieval over `count` row-major vectors of
// `dims` doubles. The similarities are true cosines in [-1, 1] (each
// vector, including the query, is divided by its own norm); a zero-norm
// vector contributes a similarity of 0, and a zero-norm query returns
// 0 for every row. Writes up to min(k, count) indices and scores, best
// first. Returns the number of entries written, or a negative
// RKRankStatus. `count` is capped to RK_RANK_MAX_CANDIDATES and `dims`
// to RK_RANK_MAX_DIMS.
int32_t rk_topk_cosine(
    const double *query,
    const double *matrix,
    size_t count,
    size_t dims,
    size_t k,
    int32_t *indices_out,
    double *scores_out);

// Deterministic farthest-first k-means: Lloyd iterations with no
// randomness (the first centroid is row 0, subsequent seeds maximise the
// distance to the nearest centroid). Writes count assignments and
// k * dims centroid coordinates. Returns RK_RANK_OK or an error code.
// `iterations` is capped to RK_RANK_MAX_ITERATIONS; `count` to
// RK_RANK_MAX_CANDIDATES and `dims` to RK_RANK_MAX_DIMS.
RKRankStatus rk_kmeans(
    const double *points,
    size_t count,
    size_t dims,
    size_t k,
    size_t iterations,
    uint64_t *assignments_out,
    double *centroids_out);

#ifdef __cplusplus
}
#endif

#endif // RECOMMENDATION_RANKING_CXX_H
