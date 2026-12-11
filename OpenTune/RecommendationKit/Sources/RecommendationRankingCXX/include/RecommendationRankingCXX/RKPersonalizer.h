#ifndef RK_PERSONALIZER_H
#define RK_PERSONALIZER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A per-user deep personalization state that lives entirely in C++. It keeps the user's
/// taste embedding (EMA of everything they engaged with), decaying affinity tables for
/// artists/genres/albums/tracks, a song-song co-membership graph (playlists, co-played
/// pairs) and a term-interest table fed by searches and taps. All learning and scoring
/// happen natively; the Swift layer only feeds observations and asks for scores.
typedef struct RKPersonalizer RKPersonalizer;

typedef enum {
    RK_AFFINITY_ARTIST = 0,
    RK_AFFINITY_GENRE = 1,
    RK_AFFINITY_ALBUM = 2,
    RK_AFFINITY_TRACK = 3,
    RK_AFFINITY_TERM = 4
} RKAffinityKind;

RKPersonalizer *rk_personalizer_create(size_t taste_dims);
void rk_personalizer_destroy(RKPersonalizer *personalizer);
void rk_personalizer_reset(RKPersonalizer *personalizer);

/// `weight` in roughly [-1, 1]: completions and likes positive, skips negative.
/// `now` is seconds since 1970; affinity reads decay against it.
void rk_personalizer_observe(
    RKPersonalizer *personalizer,
    uint64_t item_key,
    uint64_t artist_key,
    uint64_t genre_key,
    uint64_t album_key,
    const double *embedding,
    double weight,
    double now);

/// Co-membership edge between two items (same playlist, played back to back).
void rk_personalizer_link(RKPersonalizer *personalizer, uint64_t a, uint64_t b, double weight);

/// Interest in a hashed term or entity coming from searches, taps and browsing.
void rk_personalizer_observe_interest(
    RKPersonalizer *personalizer,
    int32_t kind,
    uint64_t key,
    double weight,
    double now);

/// Decayed affinity for one (kind, key). 0 when unknown.
double rk_personalizer_affinity(const RKPersonalizer *personalizer, int32_t kind, uint64_t key, double now);

/// Strength of a co-membership edge. 0 when the pair was never seen together.
double rk_personalizer_link_strength(const RKPersonalizer *personalizer, uint64_t a, uint64_t b);

/// Full personal score in [0, 1] for a candidate: taste-embedding cosine, artist/genre/album
/// and track affinities, co-membership with the seed, and term interest. `embedding` must have
/// the dims the personalizer was created with, or NULL to skip the cosine channel.
double rk_personalizer_score(
    const RKPersonalizer *personalizer,
    const double *embedding,
    uint64_t item_key,
    uint64_t artist_key,
    uint64_t genre_key,
    uint64_t album_key,
    uint64_t seed_item_key,
    double now);

/// Counts for diagnostics and the Music Memory data UI.
uint32_t rk_personalizer_affinity_count(const RKPersonalizer *personalizer);
uint32_t rk_personalizer_link_count(const RKPersonalizer *personalizer);
uint32_t rk_personalizer_observation_count(const RKPersonalizer *personalizer);

/// Flat binary snapshot. rk_personalizer_serialized_size gives the required capacity;
/// deserialize returns NULL on malformed input.
size_t rk_personalizer_serialized_size(const RKPersonalizer *personalizer);
size_t rk_personalizer_serialize(const RKPersonalizer *personalizer, uint8_t *dst, size_t capacity);
RKPersonalizer *rk_personalizer_deserialize(const uint8_t *src, size_t size);

#ifdef __cplusplus
}
#endif

#endif
