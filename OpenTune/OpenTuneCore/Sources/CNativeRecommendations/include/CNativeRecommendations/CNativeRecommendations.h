// CNativeRecommendations.h — native C scoring core for OpenTune recommendations.
//
// LOCAL ONLY: this code is pure computation. It performs no file I/O, no
// networking, and holds no globals containing user data. All inputs arrive
// as plain numbers from the Swift wrapper (`NativeTasteEngine`), which builds
// them locally from `LibraryStore` / `MusicMemoryStore.snapshot()`; nothing
// in this file ever sees a song title, an id, or any listening history, and
// nothing computed here ever leaves the device.
//
// What it does: given per-candidate features and seed features, it returns
// the candidate indices in ranked order. The score is a weighted affinity
// score with recency decay (applied by the caller), a skip penalty, liked /
// downloaded boosts, a seed-similarity bonus, a duration-fit term, and a
// diversity penalty so one artist cannot dominate consecutive picks.
// Ranking is deterministic for identical inputs: no randomness, no clock,
// no I/O — ties break towards the lower input index.
//
// Input contract (violations return an error code, never garbage):
// - `features` / `seed` / `ranked_indices_out` must be non-null.
// - `count` must be 1...CNATIVE_MAX_CANDIDATES.
// - `ranked_capacity` must be >= `count`.
// - Every double must be finite and inside its documented range; every flag
//   must be 0 or 1; durations must be >= 0 (0 means "unknown").
// - `weights_or_null` may be NULL (defaults apply) or point at weights whose
//   fields are all finite and >= 0.

#ifndef CNATIVE_RECOMMENDATIONS_H
#define CNATIVE_RECOMMENDATIONS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Maximum number of candidates ranked in one call. Radio / search results
// are tens of songs; 4096 is a generous safety bound, not a target.
#define CNATIVE_MAX_CANDIDATES 4096

// Per-candidate features. Every field is a plain number derived locally by
// the Swift wrapper; no strings, ids, or history cross this boundary.
typedef struct {
    double artist_affinity;    // [-1, 1]: learned affinity for this artist.
    double genre_affinity;     // [-1, 1]: learned affinity for this genre.
    double recency_score;      // [0, 1]: 1 = played/completed very recently
                               // (caller applies exponential decay), 0 = no
                               // recent signal (typical for fresh catalog
                               // tracks that were never played).
    double play_score;         // [0, 1]: log-scaled play count, 0 = unplayed.
    double skip_penalty;       // [0, 1]: skip rate (skips / (plays + skips)).
    int32_t liked;             // 0 or 1: the candidate is liked.
    int32_t downloaded;        // 0 or 1: the candidate is downloaded.
    double duration_seconds;   // >= 0: track length, 0 = unknown.
    int32_t seed_artist_match; // 0 or 1: same primary artist as the seed.
    int32_t seed_genre_match;  // 0 or 1: same genre as the seed (both known).
    int64_t artist_id;         // Opaque grouping key: equal values mean the
                               // same artist. Used only for the diversity
                               // penalty; the value itself is meaningless.
} CNativeCandidateFeatures;

// Features of the seed song the recommendations continue from.
typedef struct {
    double artist_affinity;   // [-1, 1]: affinity for the seed's artist.
    double genre_affinity;    // [-1, 1]: affinity for the seed's genre.
    double duration_seconds;  // >= 0: seed length, 0 = unknown.
    int32_t liked;            // 0 or 1: the seed itself is liked.
} CNativeSeedFeatures;

// Scoring weights. All weights are >= 0; penalty weights are subtracted by
// the scorer. See cnative_default_weights() for the tuned values and why.
typedef struct {
    double artist_affinity;     // Weight of learned artist affinity.
    double genre_affinity;      // Weight of learned genre affinity.
    double recency;             // Weight of the recency score.
    double play;                // Weight of the log-scaled play score.
    double seed_artist_match;   // Bonus for continuing the seed's artist.
    double seed_genre_match;    // Bonus for continuing the seed's genre.
    double liked_boost;         // Flat bonus for a liked candidate.
    double downloaded_boost;    // Flat bonus for a downloaded candidate.
    double skip_penalty;        // Penalty per unit of skip rate.
    double duration_mismatch;   // Max penalty for length vs. the seed.
    double consecutive_artist;  // Penalty when the previous pick shares
                                // the candidate's artist.
    double repeat_artist;       // Penalty per earlier pick by the same
                                // artist (accumulates across the list).
} CNativeWeights;

// The default weights, tuned so that:
// - Artist affinity dominates (taste is mostly artist-driven; the 2:1
//   artist:genre ratio mirrors MusicMemorySnapshot.preference, which
//   weights artist 0.22 against genre 0.10).
// - A liked track (+0.25) beats an unplayed neutral track, but a heavily
//   skipped track (-0.60 * skip rate) cannot win on affinity alone: the
//   skip penalty is larger than any single positive term except the
//   combined artist + genre affinity of a true favourite.
// - Recency and play count are small tie-breakers, not drivers: a fresh
//   catalog track (both 0) can still win on affinity.
// - Duration fit is a nudge (max -0.10), never a veto.
// - Diversity keeps a favourite artist from occupying consecutive slots
//   (-0.20 for following itself, -0.06 per earlier pick by that artist)
//   while still letting it recur spaced through the list.
CNativeWeights cnative_default_weights(void);

typedef enum {
    CNATIVE_OK = 0,
    CNATIVE_ERR_NULL_POINTER = 1,    // A required pointer argument is NULL.
    CNATIVE_ERR_EMPTY = 2,           // count == 0.
    CNATIVE_ERR_TOO_MANY = 3,        // count > CNATIVE_MAX_CANDIDATES.
    CNATIVE_ERR_INVALID_INPUT = 4,   // NaN / infinite / out-of-range value.
    CNATIVE_ERR_OUTPUT_TOO_SMALL = 5, // ranked_capacity < count.
    CNATIVE_ERR_ALLOCATION = 6       // Internal scratch allocation failed.
} CNativeRecommendationsStatus;

// Ranks `count` candidates and writes their indices, best first, into
// `ranked_indices_out` (exactly `count` entries; `ranked_capacity` must be
// >= `count`). When `scores_out` is non-null it receives `count` base scores
// (one per candidate, in input order, before the diversity penalty — the
// diversity penalty depends on pick order, so it is not part of the score).
//
// On any error the outputs are left untouched and the status reports the
// cause. The function allocates only small scratch buffers, frees them
// before returning, and touches no other state.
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

#endif // CNATIVE_RECOMMENDATIONS_H
