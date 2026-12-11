#ifndef RECOMMENDATION_RANKING_CXX_H
#define RECOMMENDATION_RANKING_CXX_H

#include "RKPersonalizer.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RK_FEATURE_COUNT 18

#define RK_RANK_MAX_CANDIDATES 16384
#define RK_RANK_MAX_DIMS 65536
#define RK_RANK_MAX_ITERATIONS 1000

typedef enum {
    RK_RANK_OK = 0,
    RK_RANK_ERR_NULL = 1,
    RK_RANK_ERR_EMPTY = 2,
    RK_RANK_ERR_CAPACITY = 3,
    RK_RANK_ERR_INVALID = 4,
    RK_RANK_ERR_TOO_LARGE = 5
} RKRankStatus;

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

void rk_default_weights(int32_t objective, double *weights_out, double *bias_out);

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

double rk_train_step(
    double *weights,
    double *bias,
    const double *positive,
    const double *negative,
    double learning_rate,
    double l2);

int32_t rk_topk_cosine(
    const double *query,
    const double *matrix,
    size_t count,
    size_t dims,
    size_t k,
    int32_t *indices_out,
    double *scores_out);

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

#endif
