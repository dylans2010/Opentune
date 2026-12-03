// CNativeRecommendations.c — native C scoring core for OpenTune recommendations.
//
// LOCAL ONLY: pure computation. No file I/O, no networking, no globals
// holding user data. All state lives in caller buffers or in scratch
// allocated and freed inside `cnative_rank_candidates`. Nothing here ever
// sees a song title, an id, or listening history, and nothing computed here
// ever leaves the device.
//
// Algorithm: each candidate gets a base score (weighted affinity + recency
// + play count + seed similarity + liked/downloaded boosts - skip penalty
// - duration mismatch). The ranked order is then built greedily: repeatedly
// pick the highest remaining score, subtracting a diversity penalty for
// candidates sharing the last picked artist (-consecutive_artist) and for
// each earlier pick by the same artist (-repeat_artist each). Greedy
// selection is O(n^2) with n <= 4096; real inputs are tens of songs.
// Deterministic: no randomness, no clock, no I/O; ties break to the lower
// input index because selection scans in order with a strict `>` test.

#include "CNativeRecommendations/CNativeRecommendations.h"

#include <math.h>
#include <stdlib.h>

CNativeWeights cnative_default_weights(void) {
    CNativeWeights weights;
    weights.artist_affinity = 0.50;
    weights.genre_affinity = 0.25;
    weights.recency = 0.15;
    weights.play = 0.10;
    weights.seed_artist_match = 0.20;
    weights.seed_genre_match = 0.08;
    weights.liked_boost = 0.25;
    weights.downloaded_boost = 0.10;
    weights.skip_penalty = 0.60;
    weights.duration_mismatch = 0.10;
    weights.consecutive_artist = 0.20;
    weights.repeat_artist = 0.06;
    return weights;
}

static int cnative_in_range(double value, double low, double high) {
    return isfinite(value) && value >= low && value <= high;
}

static int cnative_flag_valid(int32_t value) {
    return value == 0 || value == 1;
}

static int cnative_weights_valid(const CNativeWeights *weights) {
    const double fields[] = {
        weights->artist_affinity,
        weights->genre_affinity,
        weights->recency,
        weights->play,
        weights->seed_artist_match,
        weights->seed_genre_match,
        weights->liked_boost,
        weights->downloaded_boost,
        weights->skip_penalty,
        weights->duration_mismatch,
        weights->consecutive_artist,
        weights->repeat_artist,
    };
    for (size_t i = 0; i < sizeof(fields) / sizeof(fields[0]); i++) {
        if (!isfinite(fields[i]) || fields[i] < 0.0) {
            return 0;
        }
    }
    return 1;
}

static int cnative_candidate_valid(const CNativeCandidateFeatures *candidate) {
    if (!cnative_in_range(candidate->artist_affinity, -1.0, 1.0)) return 0;
    if (!cnative_in_range(candidate->genre_affinity, -1.0, 1.0)) return 0;
    if (!cnative_in_range(candidate->recency_score, 0.0, 1.0)) return 0;
    if (!cnative_in_range(candidate->play_score, 0.0, 1.0)) return 0;
    if (!cnative_in_range(candidate->skip_penalty, 0.0, 1.0)) return 0;
    if (!cnative_flag_valid(candidate->liked)) return 0;
    if (!cnative_flag_valid(candidate->downloaded)) return 0;
    if (!cnative_in_range(candidate->duration_seconds, 0.0, 1.0e9)) return 0;
    if (!cnative_flag_valid(candidate->seed_artist_match)) return 0;
    if (!cnative_flag_valid(candidate->seed_genre_match)) return 0;
    return 1;
}

static int cnative_seed_valid(const CNativeSeedFeatures *seed) {
    if (!cnative_in_range(seed->artist_affinity, -1.0, 1.0)) return 0;
    if (!cnative_in_range(seed->genre_affinity, -1.0, 1.0)) return 0;
    if (!cnative_in_range(seed->duration_seconds, 0.0, 1.0e9)) return 0;
    if (!cnative_flag_valid(seed->liked)) return 0;
    return 1;
}

// The seed-match bonus scales with how much the seed's artist/genre is
// actually liked (0.5 when unknown, up to 1.0 when affinity is 1), and by
// 1.5 when the seed itself is liked: continuing a loved seed's artist
// matters more than continuing an unknown one.
static double cnative_seed_factor(double seed_affinity, int32_t seed_liked) {
    double positive = seed_affinity > 0.0 ? seed_affinity : 0.0;
    double factor = 0.5 + 0.5 * positive;
    return seed_liked ? factor * 1.5 : factor;
}

static double cnative_base_score(
    const CNativeCandidateFeatures *candidate,
    const CNativeSeedFeatures *seed,
    const CNativeWeights *weights
) {
    double score = 0.0;
    score += weights->artist_affinity * candidate->artist_affinity;
    score += weights->genre_affinity * candidate->genre_affinity;
    score += weights->recency * candidate->recency_score;
    score += weights->play * candidate->play_score;
    score += weights->seed_artist_match * (double)candidate->seed_artist_match
        * cnative_seed_factor(seed->artist_affinity, seed->liked);
    score += weights->seed_genre_match * (double)candidate->seed_genre_match
        * cnative_seed_factor(seed->genre_affinity, seed->liked);
    if (candidate->liked) {
        score += weights->liked_boost;
    }
    if (candidate->downloaded) {
        score += weights->downloaded_boost;
    }
    score -= weights->skip_penalty * candidate->skip_penalty;
    if (candidate->duration_seconds > 0.0 && seed->duration_seconds > 0.0) {
        // Length fit is relative to the seed: a track within 4 minutes of
        // the seed's length pays nothing; further away it pays up to the
        // full duration_mismatch weight. Unknown lengths pay nothing.
        double difference = fabs(candidate->duration_seconds - seed->duration_seconds);
        double ratio = difference / 240.0;
        if (ratio > 1.0) {
            ratio = 1.0;
        }
        score -= weights->duration_mismatch * ratio;
    }
    return score;
}

CNativeRecommendationsStatus cnative_rank_candidates(
    const CNativeCandidateFeatures *features,
    size_t count,
    const CNativeSeedFeatures *seed,
    const CNativeWeights *weights_or_null,
    double *scores_out,
    int32_t *ranked_indices_out,
    size_t ranked_capacity
) {
    if (features == NULL || seed == NULL) {
        return CNATIVE_ERR_NULL_POINTER;
    }
    if (count == 0) {
        return CNATIVE_ERR_EMPTY;
    }
    if (count > CNATIVE_MAX_CANDIDATES) {
        return CNATIVE_ERR_TOO_MANY;
    }
    if (ranked_indices_out == NULL) {
        return CNATIVE_ERR_NULL_POINTER;
    }
    if (ranked_capacity < count) {
        return CNATIVE_ERR_OUTPUT_TOO_SMALL;
    }
    CNativeWeights defaults = cnative_default_weights();
    const CNativeWeights *weights = weights_or_null != NULL ? weights_or_null : &defaults;
    if (!cnative_weights_valid(weights)) {
        return CNATIVE_ERR_INVALID_INPUT;
    }
    if (!cnative_seed_valid(seed)) {
        return CNATIVE_ERR_INVALID_INPUT;
    }
    for (size_t i = 0; i < count; i++) {
        if (!cnative_candidate_valid(&features[i])) {
            return CNATIVE_ERR_INVALID_INPUT;
        }
    }

    double *base_scores = (double *)calloc(count, sizeof(double));
    unsigned char *picked = (unsigned char *)calloc(count, sizeof(unsigned char));
    int64_t *seen_artists = (int64_t *)calloc(count, sizeof(int64_t));
    size_t *seen_counts = (size_t *)calloc(count, sizeof(size_t));
    if (base_scores == NULL || picked == NULL || seen_artists == NULL || seen_counts == NULL) {
        free(base_scores);
        free(picked);
        free(seen_artists);
        free(seen_counts);
        return CNATIVE_ERR_ALLOCATION;
    }

    for (size_t i = 0; i < count; i++) {
        base_scores[i] = cnative_base_score(&features[i], seed, weights);
        if (scores_out != NULL) {
            scores_out[i] = base_scores[i];
        }
    }

    size_t seen_artist_count = 0;
    int64_t last_artist = 0;
    int have_last_artist = 0;

    for (size_t round = 0; round < count; round++) {
        size_t best = count;
        double best_adjusted = 0.0;
        for (size_t i = 0; i < count; i++) {
            if (picked[i]) {
                continue;
            }
            double adjusted = base_scores[i];
            if (have_last_artist && features[i].artist_id == last_artist) {
                adjusted -= weights->consecutive_artist;
            }
            for (size_t a = 0; a < seen_artist_count; a++) {
                if (seen_artists[a] == features[i].artist_id) {
                    adjusted -= weights->repeat_artist * (double)seen_counts[a];
                    break;
                }
            }
            // Strict `>`: on an exact tie the earlier input index wins,
            // which keeps the ranking deterministic.
            if (best == count || adjusted > best_adjusted) {
                best = i;
                best_adjusted = adjusted;
            }
        }
        picked[best] = 1;
        ranked_indices_out[round] = (int32_t)best;

        int64_t artist = features[best].artist_id;
        last_artist = artist;
        have_last_artist = 1;
        size_t slot = seen_artist_count;
        for (size_t a = 0; a < seen_artist_count; a++) {
            if (seen_artists[a] == artist) {
                slot = a;
                break;
            }
        }
        if (slot == seen_artist_count) {
            seen_artists[slot] = artist;
            seen_counts[slot] = 0;
            seen_artist_count++;
        }
        seen_counts[slot]++;
    }

    free(base_scores);
    free(picked);
    free(seen_artists);
    free(seen_counts);
    return CNATIVE_OK;
}
