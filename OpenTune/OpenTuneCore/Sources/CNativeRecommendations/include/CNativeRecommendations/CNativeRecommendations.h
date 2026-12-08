#ifndef CNATIVE_RECOMMENDATIONS_H
#define CNATIVE_RECOMMENDATIONS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CNATIVE_MAX_CANDIDATES 4096

typedef struct {
    double artist_affinity;
    double genre_affinity;
    double recency_score;
    double play_score;
    double skip_penalty;
    int32_t liked;
    int32_t downloaded;
    double duration_seconds;
    int32_t seed_artist_match;
    int32_t seed_genre_match;
    int64_t artist_id;
} CNativeCandidateFeatures;

typedef struct {
    double artist_affinity;
    double genre_affinity;
    double duration_seconds;
    int32_t liked;
} CNativeSeedFeatures;

typedef struct {
    double artist_affinity;
    double genre_affinity;
    double recency;
    double play;
    double seed_artist_match;
    double seed_genre_match;
    double liked_boost;
    double downloaded_boost;
    double skip_penalty;
    double duration_mismatch;
    double consecutive_artist;
    double repeat_artist;
} CNativeWeights;

CNativeWeights cnative_default_weights(void);

typedef enum {
    CNATIVE_OK = 0,
    CNATIVE_ERR_NULL_POINTER = 1,
    CNATIVE_ERR_EMPTY = 2,
    CNATIVE_ERR_TOO_MANY = 3,
    CNATIVE_ERR_INVALID_INPUT = 4,
    CNATIVE_ERR_OUTPUT_TOO_SMALL = 5,
    CNATIVE_ERR_ALLOCATION = 6
} CNativeRecommendationsStatus;

CNativeRecommendationsStatus cnative_rank_candidates(
    const CNativeCandidateFeatures *features,
    size_t count,
    const CNativeSeedFeatures *seed,
    const CNativeWeights *weights_or_null,
    double *scores_out,
    int32_t *ranked_indices_out,
    size_t ranked_capacity);

#ifdef __cplusplus
}
#endif

#endif
