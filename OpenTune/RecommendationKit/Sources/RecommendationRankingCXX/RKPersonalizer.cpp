#include "RecommendationRankingCXX/RKPersonalizer.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <unordered_map>
#include <vector>

namespace {

constexpr uint32_t kMagic = 0x524B5053; // "RKPS"
constexpr uint32_t kVersion = 1;
constexpr size_t kMaxAffinities = 100'000;
constexpr size_t kMaxLinks = 200'000;
// ~30 day affinity half-life: older taste fades unless refreshed.
constexpr double kHalfLifeSeconds = 30.0 * 86400.0;
// How strongly one observation moves the taste embedding.
constexpr double kTasteLearnRate = 0.12;

struct AffinityEntry {
    float value;
    float updatedAt;
};

inline uint64_t mix64(uint64_t x) {
    x ^= x >> 30;
    x *= 0xBF58476D1CE4E5B9ULL;
    x ^= x >> 27;
    x *= 0x94D049BB133111EBULL;
    x ^= x >> 31;
    return x;
}

inline uint64_t affinityKey(int32_t kind, uint64_t key) {
    return mix64(key ^ (static_cast<uint64_t>(kind) * 0x9E3779B97F4A7C15ULL));
}

inline uint64_t pairKey(uint64_t a, uint64_t b) {
    const uint64_t lo = std::min(a, b);
    const uint64_t hi = std::max(a, b);
    return mix64(lo * 0x9E3779B97F4A7C15ULL + hi);
}

inline double clamp(double v, double lo, double hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

} // namespace

struct RKPersonalizer {
    size_t dims;
    std::vector<double> taste;
    std::unordered_map<uint64_t, AffinityEntry> affinities;
    std::unordered_map<uint64_t, float> links;
    uint32_t observations = 0;

    explicit RKPersonalizer(size_t dims_) : dims(dims_ == 0 ? 64 : dims_), taste(dims == 0 ? 64 : dims_, 0.0) {}

    void addAffinity(int32_t kind, uint64_t key, double weight, double now) {
        if (key == 0 || weight == 0 || !std::isfinite(weight)) return;
        const uint64_t k = affinityKey(kind, key);
        auto it = affinities.find(k);
        if (it == affinities.end()) {
            if (affinities.size() >= kMaxAffinities) return;
            affinities.emplace(k, AffinityEntry{static_cast<float>(weight), static_cast<float>(now)});
        } else {
            // Decay whatever was stored to now before blending in the new observation.
            const double aged = static_cast<double>(it->second.value) * decay(it->second.updatedAt, now);
            it->second.value = static_cast<float>(clamp(aged + weight, -4.0, 4.0));
            it->second.updatedAt = static_cast<float>(now);
        }
    }

    static double decay(double updatedAt, double now) {
        const double age = now - updatedAt;
        if (age <= 0) return 1.0;
        return std::pow(0.5, age / kHalfLifeSeconds);
    }

    double affinity(int32_t kind, uint64_t key, double now) const {
        if (key == 0) return 0;
        const auto it = affinities.find(affinityKey(kind, key));
        if (it == affinities.end()) return 0;
        return static_cast<double>(it->second.value) * decay(it->second.updatedAt, now);
    }

    void link(uint64_t a, uint64_t b, double weight) {
        if (a == 0 || b == 0 || a == b || !std::isfinite(weight)) return;
        const uint64_t k = pairKey(a, b);
        auto it = links.find(k);
        if (it == links.end()) {
            if (links.size() >= kMaxLinks) return;
            links.emplace(k, static_cast<float>(weight));
        } else {
            it->second = static_cast<float>(clamp(it->second + weight, -8.0, 8.0));
        }
    }

    double linkStrength(uint64_t a, uint64_t b) const {
        if (a == 0 || b == 0) return 0;
        const auto it = links.find(pairKey(a, b));
        return it == links.end() ? 0.0 : static_cast<double>(it->second);
    }

    void moveTaste(const double *embedding, double weight) {
        if (!embedding || !std::isfinite(weight) || weight == 0) return;
        const double step = kTasteLearnRate * weight;
        double norm = 0.0;
        for (size_t i = 0; i < dims; ++i) {
            const double component = std::isfinite(embedding[i]) ? embedding[i] : 0.0;
            taste[i] += component * step;
            norm += taste[i] * taste[i];
        }
        // Keep the taste vector unit-scale so cosine comparisons stay meaningful.
        norm = std::sqrt(norm);
        if (norm > 1.0) {
            for (double &v : taste) v /= norm;
        }
    }

    double tasteCosine(const double *embedding) const {
        if (!embedding) return 0;
        double dot = 0.0, normA = 0.0, normB = 0.0;
        for (size_t i = 0; i < dims; ++i) {
            const double b = std::isfinite(embedding[i]) ? embedding[i] : 0.0;
            dot += taste[i] * b;
            normA += taste[i] * taste[i];
            normB += b * b;
        }
        const double denom = std::sqrt(normA) * std::sqrt(normB);
        if (denom <= 1e-9) return 0;
        return dot / denom;
    }
};

RKPersonalizer *rk_personalizer_create(size_t taste_dims) {
    return new (std::nothrow) RKPersonalizer(taste_dims);
}

void rk_personalizer_destroy(RKPersonalizer *personalizer) {
    delete personalizer;
}

void rk_personalizer_reset(RKPersonalizer *personalizer) {
    if (!personalizer) return;
    std::fill(personalizer->taste.begin(), personalizer->taste.end(), 0.0);
    personalizer->affinities.clear();
    personalizer->links.clear();
    personalizer->observations = 0;
}

void rk_personalizer_observe(
    RKPersonalizer *personalizer,
    uint64_t item_key,
    uint64_t artist_key,
    uint64_t genre_key,
    uint64_t album_key,
    const double *embedding,
    double weight,
    double now) {
    if (!personalizer || !std::isfinite(now)) return;
    personalizer->addAffinity(RK_AFFINITY_TRACK, item_key, weight, now);
    personalizer->addAffinity(RK_AFFINITY_ARTIST, artist_key, weight * 0.8, now);
    personalizer->addAffinity(RK_AFFINITY_ALBUM, album_key, weight * 0.6, now);
    personalizer->addAffinity(RK_AFFINITY_GENRE, genre_key, weight * 0.4, now);
    personalizer->moveTaste(embedding, weight);
    ++personalizer->observations;
}

void rk_personalizer_link(RKPersonalizer *personalizer, uint64_t a, uint64_t b, double weight) {
    if (!personalizer) return;
    personalizer->link(a, b, weight);
}

void rk_personalizer_observe_interest(
    RKPersonalizer *personalizer,
    int32_t kind,
    uint64_t key,
    double weight,
    double now) {
    if (!personalizer || !std::isfinite(now)) return;
    personalizer->addAffinity(kind, key, weight, now);
    ++personalizer->observations;
}

double rk_personalizer_affinity(const RKPersonalizer *personalizer, int32_t kind, uint64_t key, double now) {
    if (!personalizer) return 0;
    return personalizer->affinity(kind, key, now);
}

double rk_personalizer_link_strength(const RKPersonalizer *personalizer, uint64_t a, uint64_t b) {
    if (!personalizer) return 0;
    return personalizer->linkStrength(a, b);
}

double rk_personalizer_score(
    const RKPersonalizer *personalizer,
    const double *embedding,
    uint64_t item_key,
    uint64_t artist_key,
    uint64_t genre_key,
    uint64_t album_key,
    uint64_t seed_item_key,
    double now) {
    if (!personalizer) return 0;
    const double taste = personalizer->tasteCosine(embedding);
    const double artist = personalizer->affinity(RK_AFFINITY_ARTIST, artist_key, now);
    const double genre = personalizer->affinity(RK_AFFINITY_GENRE, genre_key, now);
    const double album = personalizer->affinity(RK_AFFINITY_ALBUM, album_key, now);
    const double track = personalizer->affinity(RK_AFFINITY_TRACK, item_key, now);
    const double link = personalizer->linkStrength(seed_item_key, item_key);
    const double term = personalizer->affinity(RK_AFFINITY_TERM, artist_key, now)
        + personalizer->affinity(RK_AFFINITY_TERM, item_key, now);

    // Squash unbounded affinity magnitudes into 0..1 channels.
    const auto squash = [](double v) { return 0.5 + 0.5 * std::tanh(v * 0.6); };
    const double artistC = squash(artist);
    const double genreC = squash(genre);
    const double albumC = squash(album);
    const double trackC = squash(track);
    const double linkC = clamp(link * 0.25, 0.0, 1.0);
    const double termC = clamp(term * 0.25, 0.0, 1.0);
    const double tasteC = clamp((taste + 1.0) * 0.5, 0.0, 1.0);

    const double score =
        0.30 * tasteC +
        0.20 * artistC +
        0.08 * genreC +
        0.06 * albumC +
        0.14 * trackC +
        0.14 * linkC +
        0.08 * termC;
    return clamp(score, 0.0, 1.0);
}

uint32_t rk_personalizer_affinity_count(const RKPersonalizer *personalizer) {
    return personalizer ? static_cast<uint32_t>(personalizer->affinities.size()) : 0;
}

uint32_t rk_personalizer_link_count(const RKPersonalizer *personalizer) {
    return personalizer ? static_cast<uint32_t>(personalizer->links.size()) : 0;
}

uint32_t rk_personalizer_observation_count(const RKPersonalizer *personalizer) {
    return personalizer ? personalizer->observations : 0;
}

// MARK: - Serialization

namespace {
struct Header {
    uint32_t magic;
    uint32_t version;
    uint32_t dims;
    uint32_t affinityCount;
    uint32_t linkCount;
    uint32_t observations;
    uint32_t reserved;
};

struct AffinityRecord {
    uint64_t key;
    float value;
    float updatedAt;
};

struct LinkRecord {
    uint64_t key;
    float value;
};
} // namespace

size_t rk_personalizer_serialized_size(const RKPersonalizer *personalizer) {
    if (!personalizer) return 0;
    return sizeof(Header)
        + personalizer->dims * sizeof(double)
        + personalizer->affinities.size() * sizeof(AffinityRecord)
        + personalizer->links.size() * sizeof(LinkRecord);
}

size_t rk_personalizer_serialize(const RKPersonalizer *personalizer, uint8_t *dst, size_t capacity) {
    if (!personalizer || !dst) return 0;
    const size_t needed = rk_personalizer_serialized_size(personalizer);
    if (capacity < needed) return 0;
    uint8_t *cursor = dst;

    Header header{
        kMagic,
        kVersion,
        static_cast<uint32_t>(personalizer->dims),
        static_cast<uint32_t>(personalizer->affinities.size()),
        static_cast<uint32_t>(personalizer->links.size()),
        personalizer->observations,
        0
    };
    std::memcpy(cursor, &header, sizeof(header));
    cursor += sizeof(header);

    const size_t tasteBytes = personalizer->dims * sizeof(double);
    std::memcpy(cursor, personalizer->taste.data(), tasteBytes);
    cursor += tasteBytes;

    for (const auto &[key, entry] : personalizer->affinities) {
        AffinityRecord record{key, entry.value, entry.updatedAt};
        std::memcpy(cursor, &record, sizeof(record));
        cursor += sizeof(record);
    }
    for (const auto &[key, value] : personalizer->links) {
        LinkRecord record{key, value};
        std::memcpy(cursor, &record, sizeof(record));
        cursor += sizeof(record);
    }
    return static_cast<size_t>(cursor - dst);
}

RKPersonalizer *rk_personalizer_deserialize(const uint8_t *src, size_t size) {
    if (!src || size < sizeof(Header)) return nullptr;
    const uint8_t *cursor = src;
    const uint8_t *end = src + size;

    Header header{};
    std::memcpy(&header, cursor, sizeof(header));
    if (header.magic != kMagic || header.version != kVersion || header.dims == 0 || header.dims > 4096) {
        return nullptr;
    }
    cursor += sizeof(header);

    const size_t tasteBytes = static_cast<size_t>(header.dims) * sizeof(double);
    const size_t affinityBytes = static_cast<size_t>(header.affinityCount) * sizeof(AffinityRecord);
    const size_t linkBytes = static_cast<size_t>(header.linkCount) * sizeof(LinkRecord);
    if (static_cast<size_t>(end - cursor) != tasteBytes + affinityBytes + linkBytes) {
        return nullptr;
    }

    RKPersonalizer *personalizer = new (std::nothrow) RKPersonalizer(header.dims);
    if (!personalizer) return nullptr;

    std::memcpy(personalizer->taste.data(), cursor, tasteBytes);
    cursor += tasteBytes;
    for (double &v : personalizer->taste) {
        if (!std::isfinite(v)) v = 0;
    }

    for (uint32_t i = 0; i < header.affinityCount; ++i) {
        AffinityRecord record{};
        std::memcpy(&record, cursor, sizeof(record));
        cursor += sizeof(record);
        if (std::isfinite(record.value) && std::isfinite(record.updatedAt)) {
            personalizer->affinities.emplace(record.key, AffinityEntry{record.value, record.updatedAt});
        }
    }
    for (uint32_t i = 0; i < header.linkCount; ++i) {
        LinkRecord record{};
        std::memcpy(&record, cursor, sizeof(record));
        cursor += sizeof(record);
        if (std::isfinite(record.value)) {
            personalizer->links.emplace(record.key, record.value);
        }
    }
    personalizer->observations = header.observations;
    return personalizer;
}
